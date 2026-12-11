defmodule Mehungry.Professionals.ClientUpdatesTest do
  @moduledoc """
  Worklist P1-11: the client hears about what their nutritionist does even with
  the app closed — an approved meal plan, a questionnaire request — and a
  booking request the nutritionist never answers lapses after 48 hours instead
  of hanging forever, and the client is told.
  """
  use Mehungry.DataCase, async: true
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures, only: [recipe_fixture: 2]
  import Swoosh.TestAssertions

  alias Mehungry.{Notifications, Professionals, Repo}
  alias Mehungry.ObanWorkers.AppointmentRequestExpiryWorker
  alias Mehungry.Professionals.{Appointment, PlanDraft, PlanDrafts, TutorClientAssignment}

  setup do
    pro = user_fixture()
    client = user_fixture()

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        display_name: "Dr. Updates",
        specialization: "Clinical"
      })

    %{pro: pro, client: client}
  end

  defp connect(%{pro: pro, client: client}),
    do: Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

  defp types(user), do: user.id |> Notifications.list() |> Enum.map(& &1.type)

  describe "an approved meal plan" do
    test "notifies the client and emails them a link to their plan on the hub", ctx do
      connect(ctx)
      recipe = recipe_fixture(ctx.pro, %{})
      monday = Date.add(Date.utc_today(), 8 - Date.day_of_week(Date.utc_today()))

      draft =
        Repo.insert!(%PlanDraft{
          professional_id: ctx.pro.id,
          client_id: ctx.client.id,
          start_date: monday,
          status: "pending",
          mode: "fill_gaps",
          entries: [
            %{
              "day_index" => 1,
              "meal_type" => "lunch",
              "items" => [%{"recipe_id" => recipe.id, "servings" => 1}]
            }
          ]
        })

      assert {:ok, _approved} = PlanDrafts.approve(draft)

      assert [n] = Notifications.list(ctx.client.id)
      assert n.type == "plan_published"
      assert n.actor_id == ctx.pro.id
      assert n.data["start_date"] == Date.to_iso8601(monday)

      assert %{failure: 0} = Oban.drain_queue(queue: :mailers)

      assert_email_sent(fn email ->
        email.subject =~ "Dr. Updates added your meal plan" and
          email.text_body =~ "/my-nutritionist"
      end)
    end
  end

  test "asking for the questionnaire notifies the client", ctx do
    connect(ctx)
    Professionals.request_questionnaire(ctx.pro.id, ctx.client.id)

    assert "questionnaire_requested" in types(ctx.client)
  end

  describe "booking requests the nutritionist doesn't answer" do
    defp request(ctx, attrs) do
      Repo.insert!(
        struct(
          %Appointment{
            professional_id: ctx.pro.id,
            client_id: ctx.client.id,
            title: "Intro",
            status: "requested",
            scheduled_at: ~N[2099-06-01 10:00:00],
            ends_at: ~N[2099-06-01 11:00:00]
          },
          attrs
        )
      )
    end

    test "lapse after 48 hours; the client is notified and emailed", ctx do
      old =
        request(ctx,
          inserted_at:
            NaiveDateTime.add(NaiveDateTime.utc_now(), -49 * 3600, :second)
            |> NaiveDateTime.truncate(:second)
        )

      fresh =
        request(ctx, scheduled_at: ~N[2099-06-02 10:00:00], ends_at: ~N[2099-06-02 11:00:00])

      assert :ok = perform_job(AppointmentRequestExpiryWorker, %{})

      assert Repo.get!(Appointment, old.id).status == "declined"
      assert Repo.get!(Appointment, fresh.id).status == "requested"

      assert [n] = Notifications.list(ctx.client.id)
      assert n.type == "appointment_request_expired"
      assert n.subject_id == old.id
      assert n.data["role"] == "client"
      refute Map.has_key?(n.data, "timezone")

      assert %{failure: 0} = Oban.drain_queue(queue: :mailers)

      assert_email_sent(fn email ->
        email.subject =~ "request lapsed" and email.text_body =~ "didn't answer"
      end)
    end

    test "a request whose time has already passed lapses at once", ctx do
      past = request(ctx, scheduled_at: ~N[2020-01-01 10:00:00], ends_at: ~N[2020-01-01 11:00:00])

      assert [%{id: id}] = Professionals.expire_unanswered_requests()
      assert id == past.id
    end

    test "accepted appointments are never touched", ctx do
      accepted =
        request(ctx,
          status: "accepted",
          inserted_at:
            NaiveDateTime.add(NaiveDateTime.utc_now(), -100 * 3600, :second)
            |> NaiveDateTime.truncate(:second)
        )

      assert Professionals.expire_unanswered_requests() == []
      assert Repo.get!(Appointment, accepted.id).status == "accepted"
    end
  end

  describe "a client cancels" do
    setup ctx do
      appt =
        Repo.insert!(%Appointment{
          professional_id: ctx.pro.id,
          client_id: ctx.client.id,
          title: "Follow-up",
          status: "accepted",
          scheduled_at: ~N[2099-07-01 10:00:00],
          ends_at: ~N[2099-07-01 11:00:00]
        })

      %{appt: appt}
    end

    test "the nutritionist is notified, and it is listed until acknowledged", ctx do
      assert {:ok, _} = Professionals.cancel_appointment(ctx.appt)

      assert [n] = Notifications.list(ctx.pro.id)
      assert n.type == "appointment_cancelled"
      assert n.actor_id == ctx.client.id
      assert n.subject_type == "appointment" and n.subject_id == ctx.appt.id
      assert n.data["scheduled_at"] == "2099-07-01T10:00:00Z"
      assert n.data["role"] == "professional"
      assert types(ctx.client) == []

      assert [%{notification_id: nid, appointment: %Appointment{id: id, status: "cancelled"}}] =
               Professionals.list_unseen_client_cancellations(ctx.pro.id)

      assert nid == n.id and id == ctx.appt.id

      Notifications.mark_read(ctx.pro.id, n.id)
      assert Professionals.list_unseen_client_cancellations(ctx.pro.id) == []
    end

    test "a nutritionist's own cancellation doesn't notify them", ctx do
      assert {:ok, _} = Professionals.cancel_appointment_by_professional(ctx.appt)
      assert types(ctx.pro) == []
    end
  end
end
