defmodule MehungryWeb.NutritionistLive.ClientTimelineTest do
  @moduledoc """
  Outside review D-10: the client file's Timeline tab — everything in one
  list, read-only, each row linking to where the thing lives; opening it is not
  a read receipt, and it shows nothing of the note text, the answers or the fee.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Ecto.Query, only: [from: 2]
  import Mehungry.AccountsFixtures

  alias Mehungry.{Onboarding, Professionals, Repo, Subscriptions}
  alias Mehungry.Notifications.Notification

  alias Mehungry.Professionals.{
    Appointment,
    AppointmentPayment,
    AssignmentMessage,
    ClientPackage,
    ConsultationNote,
    SentPlan,
    TutorClientAssignment
  }

  setup %{conn: conn} do
    pro = user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = user_fixture()
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    Repo.insert!(%TutorClientAssignment{
      professional_id: pro.id,
      client_id: client.id,
      inserted_at: ago(now, 100)
    })

    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    {:ok, record} = Professionals.update_client_record(record, %{full_name: "Aoife Byrne"})

    %{conn: log_in_user(conn, pro), pro: pro, client: client, record: record, now: now}
  end

  defp ago(now, days), do: NaiveDateTime.add(now, -days * 86_400)

  defp message(ctx, sender, body, at),
    do:
      Repo.insert!(%AssignmentMessage{
        professional_id: ctx.pro.id,
        client_id: ctx.client.id,
        sender_user_id: sender.id,
        body: body,
        inserted_at: at,
        updated_at: at
      })

  defp sent_plan(ctx, at),
    do:
      Repo.insert!(%SentPlan{
        professional_id: ctx.pro.id,
        client_id: ctx.client.id,
        start_date: ~D[2026-12-14],
        sent_at: DateTime.from_naive!(at, "Etc/UTC"),
        source: "calendar",
        meals_count: 3,
        entries: []
      })

  # One of everything.
  defp history(%{pro: pro, client: client, record: record, now: now} = ctx) do
    appt =
      Repo.insert!(%Appointment{
        professional_id: pro.id,
        client_id: client.id,
        scheduled_at: ago(now, 9),
        ends_at: NaiveDateTime.add(ago(now, 9), 1800),
        title: "Follow-up",
        status: "no_show",
        client_reschedule_count: 1,
        practice_paid_at: ago(now, 9),
        practice_amount_cents: 4000,
        practice_payment_method: "cash"
      })

    Repo.insert!(%ConsultationNote{
      professional_client_id: record.id,
      visit_date: NaiveDateTime.to_date(ago(now, 9)),
      visit_number: 3,
      modality: "online",
      weight_kg: 71.5,
      waist_cm: 80.0,
      body_fat_percentage: 24.0,
      muscle_mass_kg: 30.0,
      body: "PRIVATE NOTE TEXT",
      appointment_id: appt.id
    })

    sent_plan(ctx, ago(now, 8))
    message(ctx, client, "Can I swap the lentils?", ago(now, 7))
    message(ctx, pro, "Yes, chickpeas are fine.", NaiveDateTime.add(ago(now, 7), 60))

    Repo.insert!(%AppointmentPayment{
      appointment_id: appt.id,
      professional_id: pro.id,
      client_id: client.id,
      amount_cents: 6000,
      platform_fee_cents: 317,
      refunded_amount_cents: 1000,
      currency: "eur",
      status: "partially_refunded",
      captured_at: ago(now, 6)
    })

    Repo.insert!(%ClientPackage{
      professional_id: pro.id,
      client_id: client.id,
      name: "Five sessions",
      sessions_total: 5,
      inserted_at: ago(now, 5),
      updated_at: ago(now, 5)
    })

    for {type, subject, days} <- [
          {"questionnaire_requested", "questionnaire", 4},
          {"consent_requested", "clinical_consent", 2}
        ] do
      Repo.insert!(%Notification{
        recipient_id: client.id,
        actor_id: pro.id,
        type: type,
        subject_type: subject,
        subject_id: pro.id,
        inserted_at: ago(now, days),
        updated_at: ago(now, days)
      })
    end

    {:ok, question} =
      Onboarding.create_question(%{
        scope: "client",
        professional_id: pro.id,
        prompt_en: "Breakfast?",
        question_type: "value",
        value_kind: "text",
        active: true
      })

    Repo.insert!(%Onboarding.Answer{
      question_id: question.id,
      subject_type: "professional_client",
      subject_id: record.id,
      value_text: "PRIVATE ANSWER TEXT",
      inserted_at: ago(now, 3),
      updated_at: ago(now, 3)
    })

    {:ok, _} =
      Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

    appt
  end

  defp open_timeline(ctx, conn \\ nil),
    do: live(conn || ctx.conn, "/nutritionist/clients/#{ctx.client.id}?tab=timeline")

  test "the tab lists every kind, each with its link", ctx do
    %{client: client} = ctx
    appt = history(ctx)

    {:ok, view, html} = open_timeline(ctx)

    for kind <- ~w(visit appointment plan_sent messages payment package questionnaire_sent
                   questionnaire_answers consent_requested consent_given) do
      assert has_element?(view, ~s(#client-timeline [data-kind="#{kind}"])), kind
    end

    assert html =~ "Visit 3 · Online"
    assert html =~ "Weight 71.5 kg"
    assert html =~ "+1 more"
    assert html =~ "sent · 3 meals"
    assert html =~ "2 messages"
    assert html =~ "1 from the client"
    assert html =~ "You: Yes, chickpeas are fine."
    assert html =~ "Online payment · €60.00"
    assert html =~ "refunded €10.00"
    assert html =~ "Payment recorded · €40.00"
    assert html =~ "Package opened: Five sessions · 5 sessions"
    assert html =~ "Questionnaire sent"
    assert html =~ "Questionnaire: 1 answer last saved"
    assert html =~ "Health-data consent requested"
    assert html =~ "Health-data consent given"

    # The session: its status, who moved it, and that a note was written.
    row = view |> element("#timeline-appointment-#{appt.id}") |> render()
    assert row =~ "No-show"
    assert row =~ "Moved by the client"
    refute row =~ "Moved by you"
    assert row =~ "Visit note recorded"

    day = Date.to_iso8601(MehungryWeb.LocalTime.local_date(appt.scheduled_at, nil))
    base = "/nutritionist/clients/#{client.id}"

    for {selector, href} <- [
          {~s([data-kind="visit"]), "#{base}?tab=record#visits"},
          {"#timeline-appointment-#{appt.id}", "/nutritionist/appointments?date=#{day}"},
          {~s([data-kind="plan_sent"]), "#{base}?tab=planning#plan-history"},
          {~s([data-kind="messages"]), "#{base}?tab=messages"},
          {~s([data-kind="payment"]), "/nutritionist/appointments?date=#{day}"},
          {~s([data-kind="package"]), "#{base}?tab=overview#client-packages"},
          {~s([data-kind="questionnaire_answers"]), "#{base}?tab=record"}
        ] do
      assert has_element?(view, ~s(#client-timeline #{selector} a[href="#{href}"])), href
    end

    # Consent is a line of text, not a link.
    refute has_element?(view, ~s(#client-timeline [data-kind="consent_given"] a))

    # Nothing of the note, the answers, the fee or the net.
    refute html =~ "PRIVATE"
    refute html =~ "3.17"
    refute html =~ "3,17"
    refute html =~ "46.83"
    refute has_element?(view, "#timeline-more")
    refute has_element?(view, "#timeline-empty")
  end

  test "opening the tab is not a read receipt, and a message arriving stays unread", ctx do
    %{pro: pro, client: client, now: now} = ctx
    message(ctx, client, "Unread one", ago(now, 1))

    {:ok, view, _html} = open_timeline(ctx)

    assert render(view) =~ "Unread one"
    assert Professionals.count_unread_in_thread(pro.id, client.id, pro.id) == 1
    assert view |> element(~s(nav a[href$="tab=messages"])) |> render() =~ ~r/>\s*1\s*</

    {:ok, _} = Professionals.send_message(pro.id, client.id, client.id, "Unread two")
    render(view)

    assert Professionals.count_unread_in_thread(pro.id, client.id, pro.id) == 2
    assert view |> element(~s(nav a[href$="tab=messages"])) |> render() =~ ~r/>\s*2\s*</
    assert Repo.all(from(m in AssignmentMessage, select: m.read_at)) == [nil, nil]
  end

  test "\"Load older\" appends the next page and goes away on the last", ctx do
    for n <- 1..35, do: sent_plan(ctx, ago(ctx.now, n))

    {:ok, view, _html} = open_timeline(ctx)

    assert view |> render() |> Floki.parse_document!() |> Floki.find("[data-kind]") |> length() ==
             30

    assert has_element?(view, "#timeline-more")

    # Nothing the browser sends chooses what is read.
    html =
      render_click(view, "timeline_more", %{"cursor" => "x", "client_id" => "1", "id" => "1"})

    assert html |> Floki.parse_document!() |> Floki.find("[data-kind]") |> length() == 35
    refute has_element?(view, "#timeline-more")

    # A stray event with nothing more to load changes nothing.
    html = render_click(view, "timeline_more", %{})
    assert html |> Floki.parse_document!() |> Floki.find("[data-kind]") |> length() == 35
  end

  test "the tab is read again each time it opens", ctx do
    {:ok, view, _html} = open_timeline(ctx)
    assert has_element?(view, "#timeline-empty")

    sent_plan(ctx, ago(ctx.now, 1))

    view |> element(~s(nav a[href$="tab=overview"])) |> render_click()
    refute has_element?(view, "#client-timeline")

    view |> element(~s(nav a[href$="tab=timeline"])) |> render_click()
    assert has_element?(view, ~s(#client-timeline [data-kind="plan_sent"]))
    refute has_element?(view, "#timeline-empty")
  end

  test "an empty file says so", ctx do
    {:ok, view, html} = open_timeline(ctx)

    assert has_element?(view, "#timeline-empty")
    assert html =~ "Nothing recorded yet."
    refute has_element?(view, "#timeline-entries")
  end

  test "in Greek", ctx do
    history(ctx)
    conn = Plug.Conn.put_session(ctx.conn, "locale", "el")

    {:ok, view, _html} = open_timeline(ctx, conn)

    assert view |> element(~s(nav a[href$="tab=timeline"])) |> render() =~ "Χρονικό"
    html = view |> element("#client-timeline") |> render()

    assert html =~ "Χρονικό"
    assert html =~ "2 μηνύματα"
    assert html =~ "Στάλθηκε η εβδομάδα της"
    assert html =~ "Δόθηκε συγκατάθεση για δεδομένα υγείας"
    assert html =~ "Άνοιξε πακέτο: Five sessions · 5 συνεδρίες"
    refute html =~ "Timeline"
    refute html =~ "Load older"
  end

  test "another nutritionist's client is not opened", ctx do
    history(ctx)
    other = user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(other.id, %{tier: "pro", status: "active"})
    conn = log_in_user(build_conn(), other)

    assert {:error, {kind, %{to: "/nutritionist/clients"}}} = open_timeline(ctx, conn)
    assert kind in [:redirect, :live_redirect]
  end

  test "five tabs in one phone row; the other four still open", ctx do
    history(ctx)
    {:ok, view, _html} = open_timeline(ctx)

    nav = view |> element(~s(nav[aria-label="Client sections"])) |> render()
    # One row on a phone: each tab can shrink, none is pushed off the side.
    refute nav =~ "grid-cols-4"
    assert nav =~ "flex-auto min-w-0"
    assert nav |> Floki.parse_fragment!() |> Floki.find("a") |> length() == 5

    assert view
           |> element(~s(nav[aria-label="Client sections"] a[aria-current="page"]))
           |> render() =~ "Timeline"

    for tab <- ~w(overview record messages planning) do
      {:ok, tab_view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}?tab=#{tab}")
      refute has_element?(tab_view, "#client-timeline")
      assert has_element?(tab_view, ~s(nav a[aria-current="page"][href$="tab=#{tab}"]))
    end
  end
end
