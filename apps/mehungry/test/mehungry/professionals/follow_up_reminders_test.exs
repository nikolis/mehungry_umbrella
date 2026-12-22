defmodule Mehungry.Professionals.FollowUpRemindersTest do
  @moduledoc """
  Outside review D-7: who is due a visit-note reminder, a logging nudge or the
  monthly quiet-clients email, and that each is claimed once.
  """
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.History.{ConsumeRecipeUserMeal, DayNote, RecipeUserMeal, UserMeal}

  alias Mehungry.Professionals.{
    Appointment,
    ConsultationNote,
    ProfessionalClient,
    ProfessionalProfile,
    TutorClientAssignment
  }

  @now ~N[2026-12-15 10:00:00]
  @long_ago ~N[2026-01-01 09:00:00]

  setup do
    pro = user_fixture()
    client = user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    {:ok, profile} = profile(pro)
    assignment = connect(pro, client)

    # The logging nudge goes only to a client who gave health-data consent.
    {:ok, _} =
      Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

    %{pro: pro, client: client, profile: profile, assignment: assignment}
  end

  defp profile(user) do
    Professionals.create_professional_profile(%{
      user_id: user.id,
      display_name: "Dr. Follow",
      specialization: "Clinical"
    })
  end

  defp connect(pro, client, inserted_at \\ @long_ago) do
    Repo.insert!(%TutorClientAssignment{
      professional_id: pro.id,
      client_id: client.id,
      inserted_at: inserted_at,
      updated_at: inserted_at
    })
  end

  defp settings(ctx, attrs) do
    {:ok, profile} = Professionals.update_professional_profile(ctx.profile, attrs)
    profile
  end

  defp hours_ago(h), do: NaiveDateTime.add(@now, -h * 3600)
  defp days_ago(d), do: NaiveDateTime.add(@now, -d * 86_400)

  defp session(ctx, ended_hours_ago, attrs \\ %{}) do
    Repo.insert!(
      struct(
        %Appointment{
          professional_id: ctx.pro.id,
          client_id: ctx.client.id,
          scheduled_at: hours_ago(ended_hours_ago + 1),
          ends_at: hours_ago(ended_hours_ago),
          title: "Follow-up",
          status: "accepted"
        },
        attrs
      )
    )
  end

  defp record(ctx) do
    Repo.insert!(%ProfessionalClient{
      professional_id: ctx.pro.id,
      user_id: ctx.client.id,
      full_name: "Rena"
    })
  end

  defp due_note_ids(now \\ @now),
    do: now |> Professionals.sessions_due_note_reminder() |> Enum.map(& &1.appointment.id)

  describe "visit-note reminder" do
    test "is off by default", ctx do
      session(ctx, 3)
      assert due_note_ids() == []
    end

    test "is due once the chosen hours have passed since the session ended", ctx do
      settings(ctx, %{note_reminder_hours: 2})
      due = session(ctx, 3)
      _not_yet = session(ctx, 1)

      assert due_note_ids() == [due.id]
    end

    test "is not due when a visit is linked, or an unlinked visit is on the same day", ctx do
      settings(ctx, %{note_reminder_hours: 2})
      linked = session(ctx, 3)
      rec = record(ctx)

      Repo.insert!(%ConsultationNote{
        professional_client_id: rec.id,
        visit_number: 1,
        visit_date: NaiveDateTime.to_date(linked.scheduled_at),
        appointment_id: linked.id
      })

      assert due_note_ids() == []

      # A second session the day before, with an unlinked visit on that day.
      day_before = session(ctx, 26)
      assert due_note_ids() == [day_before.id]

      Repo.insert!(%ConsultationNote{
        professional_client_id: rec.id,
        visit_number: 2,
        visit_date: NaiveDateTime.to_date(day_before.scheduled_at)
      })

      assert due_note_ids() == []
    end

    test "is not due for no-show, cancelled or requested sessions", ctx do
      settings(ctx, %{note_reminder_hours: 2})

      for status <- ~w(no_show cancelled requested declined),
          do: session(ctx, 3, %{status: status})

      assert due_note_ids() == []
    end

    test "is not due for an external client or a booker who is not a client", ctx do
      settings(ctx, %{note_reminder_hours: 2})
      session(ctx, 3, %{client_id: nil, external_client_name: "Walk-in"})
      booker = user_fixture()
      session(ctx, 4, %{client_id: booker.id})

      assert due_note_ids() == []
    end

    test "is not due once the reminder time is more than 48 hours old", ctx do
      settings(ctx, %{note_reminder_hours: 2})
      session(ctx, 51)
      assert due_note_ids() == []
    end

    test "is claimed once; moving the session clears the stamp", ctx do
      settings(ctx, %{note_reminder_hours: 2})
      appt = session(ctx, 3)

      assert Professionals.claim_note_reminder(appt, @now)
      refute Professionals.claim_note_reminder(appt, @now)
      assert due_note_ids() == []

      {:ok, moved} =
        Professionals.update_appointment(Repo.reload!(appt), %{
          scheduled_at: hours_ago(5),
          ends_at: hours_ago(4)
        })

      assert is_nil(moved.note_reminder_sent_at)
      assert due_note_ids() == [appt.id]
    end

    test "never pairs another professional's sessions with this one's client", ctx do
      other = user_fixture()
      {:ok, _} = Subscriptions.upsert_subscription(other.id, %{tier: "pro", status: "active"})
      {:ok, other_profile} = profile(other)

      {:ok, _} =
        Professionals.update_professional_profile(other_profile, %{note_reminder_hours: 2})

      # Other booked this professional's client, who is not their client.
      session(ctx, 3, %{professional_id: other.id})
      assert due_note_ids() == []
    end

    test "sends nothing for a lapsed subscription", ctx do
      settings(ctx, %{note_reminder_hours: 2})
      session(ctx, 3)

      {:ok, _} =
        Subscriptions.upsert_subscription(ctx.pro.id, %{tier: "free", status: "canceled"})

      assert due_note_ids() == []
    end
  end

  defp due_nudge_ids(now \\ @now),
    do: now |> Professionals.clients_due_logging_nudge() |> Enum.map(& &1.assignment.client_id)

  defp meal(ctx, attrs) do
    Repo.insert!(
      struct(
        %UserMeal{
          user_id: ctx.client.id,
          title: "Lunch",
          meal_type: "lunch",
          start_dt: days_ago(10),
          end_dt: days_ago(10),
          inserted_at: days_ago(10),
          updated_at: days_ago(10)
        },
        attrs
      )
    )
  end

  describe "logging nudge" do
    test "is off by default", ctx do
      assert due_nudge_ids() == []
    end

    test "is due after N quiet days, not for a young connection", ctx do
      settings(ctx, %{logging_nudge_days: 7})
      assert due_nudge_ids() == [ctx.client.id]

      Repo.update!(Ecto.Changeset.change(ctx.assignment, inserted_at: days_ago(3)))
      assert due_nudge_ids() == []
    end

    test "each kind of activity holds it back", ctx do
      settings(ctx, %{logging_nudge_days: 7})

      added = meal(ctx, %{inserted_at: days_ago(2)})
      assert due_nudge_ids() == []
      Repo.delete!(added)

      changed = meal(ctx, %{added_by_id: ctx.pro.id, client_changed_at: days_ago(1)})
      assert due_nudge_ids() == []
      Repo.delete!(changed)

      ticked = meal(ctx, %{added_by_id: ctx.pro.id, start_dt: days_ago(1)})
      recipe = Mehungry.FoodFixtures.recipe_fixture(ctx.client, %{title: "Soup"})

      rum =
        Repo.insert!(%RecipeUserMeal{
          user_meal_id: ticked.id,
          recipe_id: recipe.id,
          cooking_portions: 1,
          consume_portions: 1.0
        })

      consume =
        Repo.insert!(%ConsumeRecipeUserMeal{
          user_meal_id: ticked.id,
          recipe_user_meal_id: rum.id,
          consume_portions: 1.0,
          start_dt: days_ago(1)
        })

      assert due_nudge_ids() == []
      Repo.delete!(consume)
      assert due_nudge_ids() == [ctx.client.id]

      Repo.insert!(%DayNote{
        user_id: ctx.client.id,
        date: ~D[2026-12-14],
        body: "tired",
        inserted_at: days_ago(1),
        updated_at: days_ago(1)
      })

      assert due_nudge_ids() == []
    end

    test "meals the nutritionist added do not count", ctx do
      settings(ctx, %{logging_nudge_days: 7})
      meal(ctx, %{added_by_id: ctx.pro.id, inserted_at: days_ago(1)})
      assert due_nudge_ids() == [ctx.client.id]
    end

    test "one nudge per quiet spell", ctx do
      settings(ctx, %{logging_nudge_days: 7})
      [due] = Professionals.clients_due_logging_nudge(@now)

      assert Professionals.claim_logging_nudge(due.assignment, @now)
      refute Professionals.claim_logging_nudge(due.assignment, @now)

      # Still quiet a week later: no second nudge.
      assert due_nudge_ids(NaiveDateTime.add(@now, 7 * 86_400)) == []

      # The client logs two days after the nudge, then goes quiet again.
      meal(ctx, %{inserted_at: NaiveDateTime.add(@now, 2 * 86_400)})
      assert due_nudge_ids(NaiveDateTime.add(@now, 5 * 86_400)) == []
      assert due_nudge_ids(NaiveDateTime.add(@now, 10 * 86_400)) == [ctx.client.id]
    end

    test "not for a client without health-data consent", ctx do
      settings(ctx, %{logging_nudge_days: 7})
      {:ok, _} = Professionals.withdraw_clinical_consent(ctx.client.id)
      assert due_nudge_ids() == []

      {:ok, _} =
        Professionals.grant_clinical_consent(
          ctx.client.id,
          Professionals.clinical_consent_version()
        )

      assert due_nudge_ids() == [ctx.client.id]
    end

    test "sends nothing for a lapsed subscription", ctx do
      settings(ctx, %{logging_nudge_days: 7})

      {:ok, _} =
        Subscriptions.upsert_subscription(ctx.pro.id, %{tier: "free", status: "canceled"})

      assert due_nudge_ids() == []
    end

    test "History.last_logged_at/3 returns the latest activity", ctx do
      assert History.last_logged_at(ctx.client.id, days_ago(7), @now) == nil
      meal(ctx, %{inserted_at: days_ago(3)})
      meal(ctx, %{inserted_at: days_ago(2)})
      assert History.last_logged_at(ctx.client.id, days_ago(7), @now) == days_ago(2)
    end
  end

  describe "quiet-clients digest" do
    test "lists every quiet client, beyond Today's five", ctx do
      for _ <- 1..6, do: connect(ctx.pro, user_fixture())

      assert length(Professionals.list_quiet_clients(ctx.pro.id, ~D[2026-12-15])) == 7
      assert length(Professionals.today_overview(ctx.pro.id, nil).quiet) == 5
    end

    test "names come from the client file first", ctx do
      Repo.insert!(%ProfessionalClient{
        professional_id: ctx.pro.id,
        user_id: ctx.client.id,
        full_name: "Maria P."
      })

      assert [%{name: "Maria P.", last_visit: nil}] =
               Professionals.list_quiet_clients(ctx.pro.id, ~D[2026-12-15])
    end

    test "is off by default", _ctx do
      assert Professionals.professionals_due_quiet_digest(@now) == []
    end

    test "is due once per local month", ctx do
      settings(ctx, %{quiet_digest_enabled: true, timezone: "Europe/Athens"})

      assert [%{profile: %ProfessionalProfile{} = p, month_start: start}] =
               Professionals.professionals_due_quiet_digest(@now)

      # 1 December 00:00 in Athens is 30 November 22:00 UTC.
      assert start == ~U[2026-11-30 22:00:00Z]

      assert Professionals.claim_quiet_digest(p, start, @now)
      refute Professionals.claim_quiet_digest(p, start, @now)
      assert Professionals.professionals_due_quiet_digest(@now) == []

      # Due again once January starts in Athens.
      assert Professionals.professionals_due_quiet_digest(~N[2026-12-31 21:30:00]) == []
      assert [_] = Professionals.professionals_due_quiet_digest(~N[2026-12-31 22:30:00])
    end
  end

  describe "profile settings" do
    test "accept the fixed choices and treat blank as off", ctx do
      assert %{note_reminder_hours: 24, logging_nudge_days: 5, quiet_digest_enabled: true} =
               settings(ctx, %{
                 note_reminder_hours: "24",
                 logging_nudge_days: "5",
                 quiet_digest_enabled: "true"
               })

      assert %{note_reminder_hours: nil, logging_nudge_days: nil} =
               settings(
                 Map.put(ctx, :profile, Professionals.get_professional_profile(ctx.pro.id)),
                 %{
                   note_reminder_hours: "",
                   logging_nudge_days: ""
                 }
               )
    end

    test "reject other values", ctx do
      cs =
        ProfessionalProfile.changeset(ctx.profile, %{
          note_reminder_hours: 3,
          logging_nudge_days: 30
        })

      refute cs.valid?
      assert cs.errors[:note_reminder_hours]
      assert cs.errors[:logging_nudge_days]
    end

    test "never cast the digest stamp", ctx do
      cs =
        ProfessionalProfile.changeset(ctx.profile, %{
          quiet_digest_sent_at: ~U[2026-12-01 00:00:00Z]
        })

      refute Map.has_key?(cs.changes, :quiet_digest_sent_at)
    end
  end
end
