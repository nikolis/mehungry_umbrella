defmodule Mehungry.Professionals.ClientTimelineTest do
  @moduledoc """
  Outside review D-10: one merged, read-only list of what happened with a
  client — scoped to the nutritionist and the client, paged without gaps, and
  carrying nothing clinical beyond the visit's measurements.
  """
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.Notifications.Notification
  alias Mehungry.Onboarding
  alias Mehungry.Onboarding.Answer
  alias Mehungry.Professionals
  alias Mehungry.Professionals.ClientTimeline

  alias Mehungry.Professionals.{
    Appointment,
    AppointmentPayment,
    AssignmentMessage,
    ClientPackage,
    ClinicalConsent,
    ConsultationNote,
    ProfessionalClient,
    SentPlan,
    TutorClientAssignment,
    TutorInvitation
  }

  alias Mehungry.Repo

  setup do
    pro = user_fixture()
    client = user_fixture()
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    Repo.insert!(%TutorClientAssignment{
      professional_id: pro.id,
      client_id: client.id,
      inserted_at: ago(now, 100)
    })

    %{pro: pro, client: client, now: now, record: record(pro, client)}
  end

  defp ago(now, days, seconds \\ 0),
    do: NaiveDateTime.add(now, -(days * 86_400) - seconds)

  defp record(pro, client),
    do:
      Repo.insert!(%ProfessionalClient{
        professional_id: pro.id,
        user_id: client.id,
        full_name: "Aoife Byrne"
      })

  defp visit(record, date, attrs \\ %{}),
    do:
      Repo.insert!(
        struct(
          %ConsultationNote{
            professional_client_id: record.id,
            visit_date: date,
            visit_number: 1,
            body: "PRIVATE NOTE TEXT",
            todo: "PRIVATE TODO"
          },
          attrs
        )
      )

  defp appointment(pro, client, at, attrs \\ %{}),
    do:
      Repo.insert!(
        struct(
          %Appointment{
            professional_id: pro.id,
            client_id: client.id,
            scheduled_at: at,
            ends_at: NaiveDateTime.add(at, 1800),
            title: "Follow-up",
            status: "accepted"
          },
          attrs
        )
      )

  defp message(pro, client, sender, body, at),
    do:
      Repo.insert!(%AssignmentMessage{
        professional_id: pro.id,
        client_id: client.id,
        sender_user_id: sender.id,
        body: body,
        inserted_at: at,
        updated_at: at
      })

  defp sent_plan(pro, client, at),
    do:
      Repo.insert!(%SentPlan{
        professional_id: pro.id,
        client_id: client.id,
        start_date: ~D[2026-12-14],
        sent_at: DateTime.from_naive!(at, "Etc/UTC"),
        source: "calendar",
        meals_count: 3,
        entries: []
      })

  defp package(pro, client, at),
    do:
      Repo.insert!(%ClientPackage{
        professional_id: pro.id,
        client_id: client.id,
        name: "Five sessions",
        sessions_total: 5,
        inserted_at: at,
        updated_at: at
      })

  # A payment belongs to a session; one that is given none gets a cancelled one.
  defp online_payment(pro, client, at, attrs \\ %{}),
    do:
      Repo.insert!(
        struct(
          %AppointmentPayment{
            appointment_id:
              attrs[:appointment_id] ||
                appointment(pro, client, NaiveDateTime.add(at, 86_400 * 3650), %{
                  status: "cancelled"
                }).id,
            professional_id: pro.id,
            client_id: client.id,
            amount_cents: 5000,
            platform_fee_cents: 250,
            refunded_amount_cents: 0,
            currency: "eur",
            status: "paid",
            captured_at: at
          },
          attrs
        )
      )

  defp notification(recipient, actor, type, subject_type, subject_id, at),
    do:
      Repo.insert!(%Notification{
        recipient_id: recipient.id,
        actor_id: actor.id,
        type: type,
        subject_type: subject_type,
        subject_id: subject_id,
        inserted_at: at,
        updated_at: at
      })

  defp question(pro, prompt) do
    {:ok, question} =
      Onboarding.create_question(%{
        scope: "client",
        professional_id: pro.id,
        prompt_en: prompt,
        question_type: "value",
        value_kind: "text",
        active: true
      })

    question
  end

  defp answer(record, question, at),
    do:
      Repo.insert!(%Answer{
        question_id: question.id,
        subject_type: "professional_client",
        subject_id: record.id,
        value_text: "PRIVATE ANSWER",
        inserted_at: at,
        updated_at: at
      })

  defp kinds(page), do: Enum.map(page.entries, & &1.kind)

  # Every page until the end, with a small page size.
  defp all_pages(pro, client, limit) do
    Stream.unfold({nil, true}, fn
      {_cursor, false} ->
        nil

      {cursor, true} ->
        page = ClientTimeline.list(pro.id, client.id, cursor: cursor, limit: limit)
        {page, {page.next_cursor, page.more?}}
    end)
    |> Enum.to_list()
  end

  # One of everything, at known times.
  defp full_history(%{pro: pro, client: client, now: now, record: record}) do
    appt = appointment(pro, client, ago(now, 9))
    visit(record, NaiveDateTime.to_date(ago(now, 9)), %{weight_kg: 71.5, appointment_id: appt.id})
    sent_plan(pro, client, ago(now, 8))
    message(pro, client, client, "Hello", ago(now, 7))
    online_payment(pro, client, ago(now, 6), %{appointment_id: appt.id})
    package(pro, client, ago(now, 5))
    notification(client, pro, "questionnaire_requested", "questionnaire", pro.id, ago(now, 4))
    answer(record, question(pro, "Breakfast?"), ago(now, 3))
    notification(client, pro, "consent_requested", "clinical_consent", pro.id, ago(now, 2))

    Repo.insert!(%ClinicalConsent{
      user_id: client.id,
      version: "2026-11",
      inserted_at: ago(now, 1, 3600),
      updated_at: ago(now, 1, 3600),
      withdrawn_at: ago(now, 1)
    })

    appt
  end

  describe "list/3" do
    test "merges every kind, newest first", ctx do
      full_history(ctx)

      page = ClientTimeline.list(ctx.pro.id, ctx.client.id)

      assert kinds(page) == [
               :consent_withdrawn,
               :consent_given,
               :consent_requested,
               :questionnaire_answers,
               :questionnaire_sent,
               :package,
               :payment,
               :messages,
               :plan_sent,
               :visit,
               :appointment
             ]

      refute page.more?
      assert Enum.all?(page.entries, &match?(%NaiveDateTime{}, &1.at))
      assert page.entries == Enum.sort_by(page.entries, & &1.at, {:desc, NaiveDateTime})
    end

    test "a visit carries its measurements and no note text; it is date-only", ctx do
      today = NaiveDateTime.to_date(ctx.now)
      visit(ctx.record, today, %{weight_kg: 70.0, visit_number: 4, modality: "online"})

      assert %{entries: [entry]} = ClientTimeline.list(ctx.pro.id, ctx.client.id)
      assert entry.kind == :visit
      assert entry.date_only?
      assert NaiveDateTime.to_date(entry.at) == today
      assert entry.data.visit_number == 4
      assert entry.data.modality == "online"
      assert entry.data.measurements.weight_kg == 70.0
      refute inspect(entry) =~ "PRIVATE"
    end

    test "a visit with no date sits where it was written", ctx do
      note = visit(ctx.record, nil)

      assert %{entries: [entry]} = ClientTimeline.list(ctx.pro.id, ctx.client.id)
      refute entry.date_only?
      assert entry.at == note.inserted_at
    end

    test "upcoming appointments are left out; past ones keep their status", ctx do
      %{pro: pro, client: client, now: now} = ctx
      appointment(pro, client, NaiveDateTime.add(now, 86_400))
      no_show = appointment(pro, client, ago(now, 1), %{status: "no_show"})
      cancelled = appointment(pro, client, ago(now, 2), %{status: "cancelled"})

      page = ClientTimeline.list(pro.id, client.id)

      assert Enum.map(page.entries, &{&1.id, &1.data.status}) == [
               {no_show.id, "no_show"},
               {cancelled.id, "cancelled"}
             ]
    end

    test "who moved a session: the nutritionist's move and the client's are told apart", ctx do
      %{pro: pro, client: client, now: now} = ctx
      by_pro = appointment(pro, client, ago(now, 1))
      by_client = appointment(pro, client, ago(now, 2), %{client_reschedule_count: 1})
      visit(ctx.record, nil, %{appointment_id: by_pro.id})

      notification(client, pro, "appointment_rescheduled", "appointment", by_pro.id, ago(now, 3))
      # The client's own move tells the nutritionist, with the same type and subject.
      notification(
        pro,
        client,
        "appointment_rescheduled",
        "appointment",
        by_client.id,
        ago(now, 3)
      )

      entries =
        ClientTimeline.list(pro.id, client.id).entries
        |> Enum.filter(&(&1.kind == :appointment))
        |> Map.new(&{&1.id, &1.data})

      assert entries[by_pro.id].moved_by_professional?
      refute entries[by_pro.id].moved_by_client?
      assert entries[by_pro.id].noted?

      refute entries[by_client.id].moved_by_professional?
      assert entries[by_client.id].moved_by_client?
      refute entries[by_client.id].noted?
    end

    test "messages are one entry a day: count, the client's share and a short excerpt", ctx do
      %{pro: pro, client: client, now: now} = ctx
      day = NaiveDateTime.new!(NaiveDateTime.to_date(ago(now, 2)), ~T[10:00:00])
      message(pro, client, client, "First", day)
      message(pro, client, pro, "Second", NaiveDateTime.add(day, 60))
      long = String.duplicate("é", 400)
      last = message(pro, client, client, long, NaiveDateTime.add(day, 120))
      message(pro, client, pro, "Earlier day", NaiveDateTime.add(day, -86_400))

      assert %{entries: [entry, older]} = ClientTimeline.list(pro.id, client.id)

      assert entry.kind == :messages
      assert entry.id == last.id
      assert entry.at == last.inserted_at
      assert entry.data.count == 3
      assert entry.data.from_client == 2
      assert entry.data.last_sender_id == client.id
      assert entry.data.excerpt == String.duplicate("é", 160)

      assert older.data.count == 1
      assert older.data.from_client == 0
      assert older.data.last_sender_id == pro.id
    end

    test "reading the timeline marks no message read", ctx do
      %{pro: pro, client: client, now: now} = ctx
      message(pro, client, client, "Unread", ago(now, 1))

      ClientTimeline.list(pro.id, client.id)

      assert Professionals.count_unread_in_thread(pro.id, client.id, pro.id) == 1
      assert Repo.all(from(m in AssignmentMessage, select: m.read_at)) == [nil]
    end

    test "a payment carries the amount, never the fee, net or email", ctx do
      %{pro: pro, client: client, now: now} = ctx
      appt = appointment(pro, client, ago(now, 3))

      online_payment(pro, client, ago(now, 2), %{
        appointment_id: appt.id,
        refunded_amount_cents: 2000,
        status: "partially_refunded"
      })

      appointment(pro, client, ago(now, 5), %{
        practice_paid_at: ago(now, 4),
        practice_amount_cents: 4000,
        practice_payment_method: "cash"
      })

      [online, practice] =
        ClientTimeline.list(pro.id, client.id).entries |> Enum.filter(&(&1.kind == :payment))

      assert Map.keys(online.data) |> Enum.sort() ==
               ~w(appointment_id currency gross_cents method refunded_cents service_name
                  session_at source status)a

      assert online.data.gross_cents == 5000
      assert online.data.refunded_cents == 2000
      assert online.data.status == "partially_refunded"
      assert online.data.source == "online"
      assert online.data.session_at == appt.scheduled_at
      assert online.id =~ "online-"

      assert practice.data.gross_cents == 4000
      assert practice.data.method == "cash"
      assert practice.data.source == "practice"
      refute inspect([online, practice]) =~ client.email
    end

    test "questionnaire answers: a count per day of the last save; saving again moves it", ctx do
      %{pro: pro, client: client, now: now, record: record} = ctx
      first = answer(record, question(pro, "Breakfast?"), ago(now, 5))
      answer(record, question(pro, "Lunch?"), ago(now, 5, 60))

      assert %{entries: [entry]} = ClientTimeline.list(pro.id, client.id)
      assert entry.kind == :questionnaire_answers
      assert entry.data == %{count: 2}
      assert NaiveDateTime.to_date(entry.at) == NaiveDateTime.to_date(ago(now, 5))
      refute inspect(entry) =~ "PRIVATE"

      first |> Ecto.Changeset.change(updated_at: ago(now, 1)) |> Repo.update!()

      assert %{entries: [newer, older]} = ClientTimeline.list(pro.id, client.id)
      assert NaiveDateTime.to_date(newer.at) == NaiveDateTime.to_date(ago(now, 1))
      assert newer.data.count == 1
      assert older.data.count == 1
    end

    test "the questionnaire sent with an invitation is listed", ctx do
      %{pro: pro, client: client, now: now} = ctx

      Repo.insert!(%TutorInvitation{
        professional_id: pro.id,
        client_id: client.id,
        status: "accepted",
        questionnaire_requested_at: DateTime.from_naive!(ago(now, 50), "Etc/UTC")
      })

      assert %{entries: [entry]} = ClientTimeline.list(pro.id, client.id)
      assert entry.kind == :questionnaire_sent
      assert entry.at == ago(now, 50)
    end

    test "consent from before the client joined this practice is not listed", ctx do
      %{pro: pro, client: client, now: now} = ctx

      # Given and withdrawn before; given again after.
      Repo.insert!(%ClinicalConsent{
        user_id: client.id,
        version: "2026-11",
        inserted_at: ago(now, 300),
        updated_at: ago(now, 300),
        withdrawn_at: ago(now, 200)
      })

      later =
        Repo.insert!(%ClinicalConsent{
          user_id: client.id,
          version: "2026-11",
          inserted_at: ago(now, 10),
          updated_at: ago(now, 10)
        })

      assert %{entries: [entry]} = ClientTimeline.list(pro.id, client.id)
      assert entry.kind == :consent_given
      assert entry.id == later.id
    end

    test "nothing without a connection", ctx do
      stranger = user_fixture()
      full_history(ctx)

      assert ClientTimeline.list(stranger.id, ctx.client.id) ==
               %{entries: [], more?: false, next_cursor: %{}}

      Repo.delete_all(TutorClientAssignment)

      assert ClientTimeline.list(ctx.pro.id, ctx.client.id) ==
               %{entries: [], more?: false, next_cursor: %{}}
    end

    test "a client who moved to another nutritionist: the new one sees none of the old rows",
         ctx do
      %{client: client, now: now} = ctx
      other = user_fixture()

      # Everything belongs to the first nutritionist.
      appt = full_history(ctx)

      notification(
        client,
        ctx.pro,
        "appointment_rescheduled",
        "appointment",
        appt.id,
        ago(now, 1)
      )

      # A client has one nutritionist at a time: they leave the first for the second.
      Repo.delete_all(TutorClientAssignment)

      Repo.insert!(%TutorClientAssignment{
        professional_id: other.id,
        client_id: client.id,
        inserted_at: ago(now, 100)
      })

      # The client's consent is their own: it is the one thing the new one sees.
      assert kinds(ClientTimeline.list(other.id, client.id)) ==
               [:consent_withdrawn, :consent_given]

      # A notification whose subject id only happens to equal the new
      # nutritionist's user id is not a questionnaire or consent request.
      notification(
        client,
        ctx.pro,
        "appointment_rescheduled",
        "appointment",
        other.id,
        ago(now, 1)
      )

      assert kinds(ClientTimeline.list(other.id, client.id)) ==
               [:consent_withdrawn, :consent_given]

      assert ClientTimeline.list(ctx.pro.id, client.id).entries == []
    end

    test "another client's rows never appear", ctx do
      %{pro: pro, now: now} = ctx
      other_client = user_fixture()

      Repo.insert!(%TutorClientAssignment{
        professional_id: pro.id,
        client_id: other_client.id,
        inserted_at: ago(now, 100)
      })

      full_history(ctx)

      assert ClientTimeline.list(pro.id, other_client.id).entries == []
    end

    test "the facade delegates", ctx do
      message(ctx.pro, ctx.client, ctx.client, "Hi", ago(ctx.now, 1))

      assert Professionals.client_timeline(ctx.pro.id, ctx.client.id) ==
               ClientTimeline.list(ctx.pro.id, ctx.client.id)

      assert %{entries: [_]} = Professionals.client_timeline(ctx.pro.id, ctx.client.id, limit: 1)
    end
  end

  describe "paging" do
    test "three pages and more with a small limit: nothing twice, nothing skipped", ctx do
      %{pro: pro, client: client, now: now, record: record} = ctx
      full_history(ctx)

      # More visits on one date than a page holds.
      same_day = NaiveDateTime.to_date(ago(now, 20))
      for n <- 1..6, do: visit(record, same_day, %{visit_number: n})

      # Sessions at the very same minute.
      for _ <- 1..4, do: appointment(pro, client, ago(now, 30), %{status: "cancelled"})

      # Message days, several messages each, around page boundaries.
      for day <- 40..45, n <- 1..3 do
        message(pro, client, client, "m#{day}-#{n}", ago(now, day, n * 60))
      end

      whole = ClientTimeline.list(pro.id, client.id, limit: 100)
      refute whole.more?
      assert length(whole.entries) == 11 + 6 + 4 + 6

      for limit <- [1, 4, 7] do
        pages = all_pages(pro, client, limit)
        entries = Enum.flat_map(pages, & &1.entries)

        assert length(pages) >= 3
        assert Enum.all?(Enum.drop(pages, -1), &(length(&1.entries) == limit))
        assert entries == whole.entries
        assert Enum.uniq_by(entries, &{&1.kind, &1.id}) == entries
      end
    end

    test "a message day is never split across pages", ctx do
      %{pro: pro, client: client, now: now} = ctx
      for n <- 1..5, do: message(pro, client, client, "same day #{n}", ago(now, 3, n))
      message(pro, client, pro, "older", ago(now, 6))

      assert [first, second] = all_pages(pro, client, 1)
      assert [%{kind: :messages, data: %{count: 5}}] = first.entries
      assert [%{kind: :messages, data: %{count: 1}}] = second.entries
    end

    test "the limit is kept between 1 and 100", ctx do
      for n <- 1..3, do: sent_plan(ctx.pro, ctx.client, ago(ctx.now, n))

      assert %{entries: [_], more?: true} =
               ClientTimeline.list(ctx.pro.id, ctx.client.id, limit: 0)

      assert %{entries: [_, _, _], more?: false} =
               ClientTimeline.list(ctx.pro.id, ctx.client.id, limit: 5000)
    end
  end

  describe "documents on the file (D-1)" do
    defp document(pro, record, title, at) do
      Repo.insert!(%Mehungry.Professionals.ClientAttachment{
        professional_client_id: record.id,
        professional_id: pro.id,
        title: title,
        kind: "referral",
        document_date: ~D[2026-02-01],
        storage_key:
          "client_files/#{pro.id}/#{record.user_id}/#{System.unique_integer([:positive])}.pdf",
        content_type: "application/pdf",
        byte_size: 1000,
        inserted_at: DateTime.from_naive!(at, "Etc/UTC"),
        updated_at: DateTime.from_naive!(at, "Etc/UTC")
      })
    end

    test "a document added is listed with its title, kind and date", ctx do
      %{pro: pro, client: client, now: now, record: record} = ctx
      doc = document(pro, record, "GP referral", ago(now, 2))

      assert [%{kind: :attachment, id: id, data: data}] =
               ClientTimeline.list(pro.id, client.id).entries

      assert id == doc.id
      assert data == %{title: "GP referral", kind: "referral", document_date: ~D[2026-02-01]}
    end

    test "another nutritionist's file about the same client is not listed", ctx do
      %{client: client, now: now} = ctx
      other = user_fixture()
      other_record = record(other, client)
      document(other, other_record, "Not yours", ago(now, 2))

      assert ClientTimeline.list(ctx.pro.id, client.id).entries == []
    end

    test "documents page with the cursor, nothing twice", ctx do
      %{pro: pro, client: client, now: now, record: record} = ctx
      # Two at the very same second, one older.
      for title <- ["A", "B"], do: document(pro, record, title, ago(now, 1))
      document(pro, record, "C", ago(now, 5))

      pages = all_pages(pro, client, 1)
      entries = Enum.flat_map(pages, & &1.entries)

      assert length(pages) == 3
      assert Enum.map(entries, & &1.data.title) |> Enum.sort() == ["A", "B", "C"]
      assert List.last(entries).data.title == "C"
      assert Enum.uniq_by(entries, & &1.id) == entries
    end
  end

  describe "lab values (D-2)" do
    defp lab(pro, record, marker, value, on) do
      Repo.insert!(%Mehungry.Professionals.ClientLabValue{
        professional_client_id: record.id,
        professional_id: pro.id,
        marker: marker,
        value: value,
        unit: Mehungry.Professionals.LabMarkers.get(marker).unit,
        measured_on: on
      })
    end

    test "one entry per date measured, with that date's readings", ctx do
      %{pro: pro, client: client, record: record} = ctx
      lab(pro, record, "hba1c", 6.1, ~D[2026-03-02])
      last = lab(pro, record, "ldl", 130.0, ~D[2026-03-02])
      lab(pro, record, "ldl", 150.0, ~D[2026-01-10])

      assert [newer, older] = ClientTimeline.list(pro.id, client.id).entries
      assert newer.kind == :lab and newer.date_only?
      assert newer.id == last.id
      assert newer.at == ~N[2026-03-02 23:59:59]

      assert newer.data == %{
               measured_on: ~D[2026-03-02],
               count: 2,
               values: [
                 %{marker: "hba1c", value: 6.1, unit: "%"},
                 %{marker: "ldl", value: 130.0, unit: "mg/dL"}
               ]
             }

      assert older.data.count == 1
    end

    test "another nutritionist's values about the same client are not listed", ctx do
      other = user_fixture()
      lab(other, record(other, ctx.client), "ldl", 130.0, ~D[2026-03-02])

      assert ClientTimeline.list(ctx.pro.id, ctx.client.id).entries == []
    end

    test "a date is never split across pages", ctx do
      %{pro: pro, client: client, record: record} = ctx
      for v <- [100.0, 110.0, 120.0], do: lab(pro, record, "ldl", v, ~D[2026-03-02])
      lab(pro, record, "hdl", 50.0, ~D[2026-03-01])
      lab(pro, record, "hdl", 52.0, ~D[2026-02-01])

      pages = all_pages(pro, client, 1)
      assert Enum.map(pages, fn %{entries: [e]} -> e.data.count end) == [3, 1, 1]
    end
  end

  describe "list_payments/3 for one client" do
    test ":client_id keeps one client's rows; :before continues after a row", ctx do
      %{pro: pro, client: client, now: now} = ctx
      other_client = user_fixture()
      online_payment(pro, other_client, ago(now, 1))
      newest = online_payment(pro, client, ago(now, 2))
      middle = online_payment(pro, client, ago(now, 3))

      # A practice payment at the very same moment as an online one.
      practice =
        appointment(pro, client, ago(now, 9), %{
          practice_paid_at: ago(now, 3),
          practice_amount_cents: 3000,
          practice_payment_method: "card"
        })

      everything = Professionals.list_payments(pro.id)
      assert length(everything) == 4
      assert everything == Professionals.list_payments(pro.id, :all, client_id: nil, before: nil)

      mine = Professionals.list_payments(pro.id, :all, client_id: client.id)

      assert Enum.map(mine, & &1.id) |> Enum.sort() ==
               Enum.sort([
                 "online-#{newest.id}",
                 "online-#{middle.id}",
                 "practice-#{practice.id}"
               ])

      assert hd(mine).id == "online-#{newest.id}"

      # Walking with `:before`, one row at a time, gives the same list.
      walked =
        Enum.reduce(1..3, {nil, []}, fn _, {before, acc} ->
          [row] =
            Professionals.list_payments(pro.id, :all,
              client_id: client.id,
              before: before,
              limit: 1
            )

          {last_key(row), acc ++ [row]}
        end)
        |> elem(1)

      assert walked == mine

      assert Professionals.list_payments(pro.id, :all,
               client_id: client.id,
               before: last_key(List.last(mine))
             ) == []
    end
  end

  defp last_key(row) do
    [source, id] = String.split(row.id, "-")
    {row.ts, String.to_integer(id), source}
  end
end
