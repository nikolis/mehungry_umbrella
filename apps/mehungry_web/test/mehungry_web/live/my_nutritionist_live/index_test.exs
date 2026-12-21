defmodule MehungryWeb.MyNutritionistLive.IndexTest do
  @moduledoc """
  Smoke + state tests for the client "My nutritionist" hub: the connected state
  shows ONLY the connected nutritionist (no directory search, no invitations from
  others), the unconnected state shows an empty-state prompt + a link to the full
  directory (no inline search/list), and a client connected to a professional
  with no published public profile still sees that nutritionist.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.Professionals
  alias Mehungry.Professionals.TutorClientAssignment
  alias Mehungry.Repo

  setup :register_and_log_in_user

  defp assign_nutritionist(client, professional) do
    %TutorClientAssignment{}
    |> TutorClientAssignment.changeset(%{professional_id: professional.id, client_id: client.id})
    |> Repo.insert!()
  end

  test "unconnected: shows an empty-state prompt + directory link, not a search/list",
       %{conn: conn} do
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "not connected to a nutritionist yet"
    assert html =~ "Browse the full directory"
    # No inline directory search/list on this screen anymore.
    refute html =~ ~s(name="q")
  end

  test "connected with a public profile: shows the nutritionist, no directory search",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _profile} =
      Professionals.create_professional_profile(%{
        user_id: professional.id,
        display_name: "Dr. Elena Papad-Test",
        specialization: "Sports nutrition",
        city: "Athens",
        bio: "Helping clients eat well, backed by USDA data.",
        is_public: true
      })

    assign_nutritionist(client, professional)

    {:ok, _view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "Your nutritionist"
    assert html =~ "Dr. Elena Papad-Test"
    assert html =~ "View full profile"
    # The directory search must NOT appear for a connected client.
    refute html =~ "Browse the full directory"
  end

  test "connected with open availability: can book an appointment from this screen",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _profile} =
      Professionals.create_professional_profile(%{
        user_id: professional.id,
        display_name: "Dr. Bookable",
        specialization: "Sports nutrition",
        city: "Athens",
        bio: "Helping clients eat well, backed by USDA data.",
        is_public: true
      })

    # A full week of 09:00–11:00 availability → future bookable slots.
    {:ok, _} =
      Professionals.replace_availabilities(
        professional.id,
        for(
          dow <- 0..6,
          do: %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[11:00:00]}
        )
      )

    assign_nutritionist(client, professional)

    {:ok, view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "Book a session"

    today = Date.utc_today()
    [slot | _] = Professionals.available_slots(professional.id, today, Date.add(today, 30))
    date = slot |> NaiveDateTime.to_date() |> Date.to_iso8601()

    view
    |> element(~s|button[phx-click="select_booking_date"][phx-value-date="#{date}"]|)
    |> render_click()

    view
    |> element(
      ~s|button[phx-click="select_booking_slot"][phx-value-at="#{NaiveDateTime.to_iso8601(slot)}"]|
    )
    |> render_click()

    html =
      view
      |> element(~s|form[phx-submit="confirm_booking"]|)
      |> render_submit(%{"notes" => ""})

    assert html =~ "Request sent!"

    appt =
      Repo.get_by(Professionals.Appointment,
        professional_id: professional.id,
        client_id: client.id
      )

    assert appt.status == "requested"
    assert appt.scheduled_at == slot
  end

  test "connected: appointments are shown on the nutritionist's clock, with the zone",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: professional.id,
        specialization: "Clinical",
        timezone: "Europe/Athens"
      })

    assign_nutritionist(client, professional)

    # 07:00 UTC on a winter day is 09:00 in Athens (EET, UTC+2).
    Repo.insert!(%Professionals.Appointment{
      professional_id: professional.id,
      client_id: client.id,
      scheduled_at: ~N[2099-01-15 07:00:00],
      title: "First consult",
      status: "accepted"
    })

    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    assert html =~ "09:00 EET"
  end

  test "connected without a published profile: still shows the nutritionist, never the directory",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    assign_nutritionist(client, professional)

    {:ok, _view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "Your nutritionist"
    # 8-A: a login email is never shown as the nutritionist's name.
    refute html =~ professional.email
    refute html =~ "Browse the full directory"
  end

  describe "8-A: the client sees their nutritionist" do
    defp pro_with_profile(attrs \\ %{}) do
      professional = Mehungry.AccountsFixtures.user_fixture()
      professional = Repo.update!(Ecto.Changeset.change(professional, name: "account-name-x"))

      {:ok, _} =
        Professionals.create_professional_profile(
          Map.merge(
            %{
              user_id: professional.id,
              display_name: "Dr. Profile Name",
              specialization: "Clinical",
              city: "Athens",
              bio: "Clinical dietitian.",
              timezone: "Europe/Athens",
              is_public: true
            },
            attrs
          )
        )

      professional
    end

    defp appointment(pro, client, at, status \\ "accepted") do
      Repo.insert!(%Professionals.Appointment{
        professional_id: pro.id,
        client_id: client.id,
        scheduled_at: at,
        title: "Session",
        status: status
      })
    end

    test "the profile's display name heads the card, the thread and every appointment",
         %{conn: conn, user: client} do
      pro = pro_with_profile()
      assign_nutritionist(client, pro)
      appointment(pro, client, ~N[2099-01-15 07:00:00])
      {:ok, _} = Professionals.send_message(pro.id, client.id, pro.id, "Hello")

      {:ok, view, html} = live(conn, "/en/my-nutritionist")

      assert html =~ "Dr. Profile Name"
      refute html =~ pro.email
      refute html =~ "account-name-x"
      assert view |> element("#upcoming-appointments") |> render() =~ "Dr. Profile Name"
    end

    test "an invitation names the nutritionist, not their email", %{conn: conn, user: client} do
      pro = pro_with_profile()

      Repo.insert!(%Professionals.TutorInvitation{
        professional_id: pro.id,
        client_id: client.id,
        status: "pending"
      })

      {:ok, _view, html} = live(conn, "/en/my-nutritionist")
      assert html =~ "Dr. Profile Name invited you to connect."
      refute html =~ pro.email
    end

    test "appointments are split by time; a cancelled session next week is upcoming",
         %{conn: conn, user: client} do
      pro = pro_with_profile()
      assign_nutritionist(client, pro)
      appointment(pro, client, ~N[2020-03-02 08:00:00])
      appointment(pro, client, ~N[2099-03-02 08:00:00], "cancelled")

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")

      upcoming = view |> element("#upcoming-appointments") |> render()
      past = view |> element("#past-appointments") |> render()
      assert upcoming =~ "2099" and upcoming =~ "Cancelled"
      assert past =~ "2020"
      refute past =~ "2099"
    end

    test "times are on the viewer's clock; the zone is named only when it differs",
         %{conn: conn, user: client} do
      pro = pro_with_profile()
      assign_nutritionist(client, pro)
      # 07:00 UTC in winter: 09:00 in Athens, 07:00 in Dublin.
      appointment(pro, client, ~N[2099-01-15 07:00:00])

      {:ok, view, _html} =
        conn
        |> put_connect_params(%{"timezone" => "Europe/Athens"})
        |> live("/en/my-nutritionist")

      line = view |> element("#upcoming-appointments") |> render()
      assert line =~ "09:00"
      refute line =~ "EET"

      {:ok, view, _html} =
        conn
        |> put_connect_params(%{"timezone" => "Europe/Dublin"})
        |> live("/en/my-nutritionist")

      assert view |> element("#upcoming-appointments") |> render() =~ "07:00 GMT"

      {:ok, view, _html} =
        conn |> put_connect_params(%{"timezone" => "Not/AZone"}) |> live("/en/my-nutritionist")

      assert view |> element("#upcoming-appointments") |> render() =~ "09:00 EET"
    end

    test "a client who booked but isn't connected sees that nutritionist, not the directory",
         %{conn: conn, user: client} do
      pro = pro_with_profile()
      appointment(pro, client, ~N[2099-03-02 08:00:00], "requested")

      {:ok, _view, html} = live(conn, "/en/my-nutritionist")

      assert html =~ "Your nutritionist"
      assert html =~ "Dr. Profile Name"
      assert html =~ "adds you as a client"
      refute html =~ "not connected to a nutritionist yet"
    end

    test "a declined booking alone doesn't make someone your nutritionist",
         %{conn: conn, user: client} do
      pro = pro_with_profile()
      appointment(pro, client, ~N[2099-03-02 08:00:00], "declined")

      {:ok, _view, html} = live(conn, "/en/my-nutritionist")
      assert html =~ "not connected to a nutritionist yet"
    end
  end

  test "connected: the message thread is embedded on the hub — opening reads the nutritionist's messages, and the client can reply",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    professional = Repo.update!(Ecto.Changeset.change(professional, name: "Dr. Nutri"))
    assign_nutritionist(client, professional)

    {:ok, _} = Professionals.send_message(professional.id, client.id, professional.id, "Welcome!")
    assert Professionals.count_unread_messages_for(client.id) == 1

    {:ok, view, html} = live(conn, "/en/my-nutritionist")

    # The thread is embedded here (no standalone /messages page); opening the hub
    # shows the nutritionist's message and marks it read.
    assert html =~ "Welcome!"
    assert Professionals.count_unread_messages_for(client.id) == 0

    html =
      view
      |> form("form[phx-submit='send_message']", %{body: "Thanks, I have a question"})
      |> render_submit()

    assert html =~ "Thanks, I have a question"
    assert [_welcome, reply] = Professionals.list_messages(professional.id, client.id)
    assert reply.sender_user_id == client.id
  end

  test "connected: offers the mobile apps beside the thread; unconnected does not",
       %{conn: conn, user: client} do
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    refute html =~ "android-app-card"

    assign_nutritionist(client, Mehungry.AccountsFixtures.user_fixture())
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "android-app-card"
    assert html =~ "play.google.com/store/apps/details?id=com.mehungry.app"
    assert html =~ "utm_medium%3Dclient_hub"
    assert html =~ "apps.apple.com/app/m3hungry/id6829215390?ct=web-client_hub"
    # The phone-only strip ships hidden in the logged-in layout (the hook shows it).
    assert html =~ ~s(id="android-app-banner")
    assert html =~ "utm_medium%3Dmobile_strip"
    assert html =~ "ct=web-mobile_strip"
  end

  test "connected: health-data consent is asked, recorded, and can be withdrawn here",
       %{conn: conn, user: client} do
    assign_nutritionist(client, Mehungry.AccountsFixtures.user_fixture())

    {:ok, view, html} = live(conn, "/en/my-nutritionist")
    assert html =~ "Your consent for health data"
    refute Professionals.clinical_consent_granted?(client.id)

    html = render_click(view, "grant_clinical_consent")
    assert html =~ "You agreed to share health data"
    refute html =~ "Your consent for health data"
    assert Professionals.clinical_consent_granted?(client.id)

    html = render_click(view, "withdraw_clinical_consent")
    assert html =~ "Your consent for health data"
    refute Professionals.clinical_consent_granted?(client.id)
  end

  test "a confirmed appointment shows its video link until it is over",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    assign_nutritionist(client, professional)
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    appt = fn attrs ->
      Repo.insert!(
        struct(
          %Professionals.Appointment{
            professional_id: professional.id,
            client_id: client.id,
            title: "Consultation",
            status: "accepted"
          },
          attrs
        )
      )
    end

    appt.(%{
      scheduled_at: NaiveDateTime.add(now, 86_400),
      ends_at: NaiveDateTime.add(now, 90_000),
      meeting_url: "https://meet.example.com/upcoming"
    })

    appt.(%{
      scheduled_at: NaiveDateTime.add(now, -172_800),
      ends_at: NaiveDateTime.add(now, -169_200),
      meeting_url: "https://meet.example.com/past"
    })

    appt.(%{
      scheduled_at: NaiveDateTime.add(now, 172_800),
      ends_at: NaiveDateTime.add(now, 176_400),
      meeting_url: "https://meet.example.com/still-requested",
      status: "requested"
    })

    {:ok, _view, html} = live(conn, "/en/my-nutritionist")

    assert html =~ "Join video call"
    assert html =~ "https://meet.example.com/upcoming"
    refute html =~ "https://meet.example.com/past"
    refute html =~ "https://meet.example.com/still-requested"
  end

  test "the nutritionist's questionnaire is offered on the hub, with progress",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    assign_nutritionist(client, professional)

    # No questions anywhere → nothing to offer.
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    refute html =~ "questionnaire-card"

    {:ok, _} =
      Mehungry.Onboarding.create_question(%{
        "scope" => "client_default",
        "prompt_en" => "Reason for visit",
        "question_type" => "value"
      })

    # Offered to a new client even though the nutritionist has no file for them yet.
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    assert html =~ "questionnaire-card"
    assert html =~ "Fill in the questionnaire"
    assert html =~ "0 of 1 answered"
    assert html =~ "/nutritionist-onboarding/#{professional.id}"

    [question] = Mehungry.Onboarding.list_active_questions("client", professional.id)
    {:ok, record} = Professionals.ensure_client_record(professional.id, client)

    Mehungry.Onboarding.upsert_answers(
      "professional_client",
      record.id,
      %{to_string(question.id) => %{"value_text" => "Weight"}},
      [question]
    )

    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    assert html =~ "Review your answers"
    assert html =~ "1 of 1 answered"
  end

  test "unconnected: consent is not asked", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    refute html =~ "health-data-consent"
  end

  test "unconnected: no message thread is shown", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/en/my-nutritionist")
    refute html =~ "send_message"
  end

  test "connected client can disconnect from their nutritionist",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    assign_nutritionist(client, professional)

    {:ok, view, html} = live(conn, "/en/my-nutritionist")
    assert html =~ "Stop working together"

    html = render_click(view, "unlink_nutritionist")

    # The assignment is gone and the hub falls back to the unconnected empty state.
    refute Professionals.get_assignment_for_client(client.id)
    assert html =~ "not connected to a nutritionist yet"
  end

  describe "C-2: the client's payment history" do
    defp paid_at_practice(pro, client, scheduled_at, amount, method \\ "cash") do
      appt = appointment(pro, client, scheduled_at)

      {:ok, appt} =
        Professionals.PracticePayments.record(pro.id, appt.id, %{
          "amount" => amount,
          "method" => method
        })

      appt
    end

    defp paid_online(pro, client, scheduled_at, attrs) do
      appt = appointment(pro, client, scheduled_at)

      {:ok, payment} =
        Professionals.create_appointment_payment(
          Map.merge(
            %{
              appointment_id: appt.id,
              professional_id: pro.id,
              client_id: client.id,
              amount_cents: 5000,
              currency: "eur",
              platform_fee_cents: 250,
              status: "paid"
            },
            attrs
          )
        )

      payment
    end

    test "no payments, no section", %{conn: conn, user: client} do
      pro = pro_with_profile()
      appointment(pro, client, ~N[2026-03-02 09:00:00])

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")
      refute has_element?(view, "#payment-history")
    end

    test "lists online and practice payments, with the amount paid and never the fee or net",
         %{conn: conn, user: client} do
      pro = pro_with_profile()

      # A session on 2 March, typed in by the nutritionist today.
      desk = paid_at_practice(pro, client, ~N[2026-03-02 09:00:00], "40", "card")

      paid_online(pro, client, ~N[2026-04-06 09:00:00], %{
        amount_cents: 6100,
        platform_fee_cents: 317,
        captured_at: ~N[2026-04-01 10:00:00]
      })

      paid_online(pro, client, ~N[2026-05-04 09:00:00], %{
        amount_cents: 7000,
        platform_fee_cents: 350,
        refunded_amount_cents: 3500,
        status: "partially_refunded",
        captured_at: ~N[2026-05-01 10:00:00]
      })

      # Someone else's payments with the same nutritionist stay theirs.
      stranger = Mehungry.AccountsFixtures.user_fixture()
      paid_at_practice(pro, stranger, ~N[2026-03-03 09:00:00], "88")
      paid_online(pro, stranger, ~N[2026-04-07 09:00:00], %{amount_cents: 9900})

      {:ok, view, _html} =
        conn
        |> put_connect_params(%{"timezone" => "Europe/Athens"})
        |> live("/en/my-nutritionist")

      section = view |> element("#payment-history") |> render()

      assert section =~ "Payments"
      assert section =~ "Dr. Profile Name"
      refute section =~ pro.email

      # The practice payment is dated by its session, not by today's record.
      assert section =~ "2 Mar 2026"
      refute section =~ MehungryWeb.DateFmt.strftime(Date.utc_today(), "%-d %b %Y")
      assert section =~ "€40.00"
      assert section =~ "Paid at the practice · card"

      assert section =~ "1 Apr 2026"
      assert section =~ "€61.00"
      assert section =~ "Paid online"

      assert section =~ "€70.00"
      assert section =~ "Partly refunded €35.00"

      # Never the platform fee or what the nutritionist kept.
      refute section =~ "€3.17"
      refute section =~ "€57.83"
      refute section =~ "Platform fee"
      refute section =~ "Net"

      refute section =~ "€88.00"
      refute section =~ "€99.00"
      refute has_element?(view, "#my-payments-more")

      # The session's own card says it was paid at the practice.
      card = view |> element("#my-appt-#{desk.id}") |> render()
      assert card =~ "€40.00 · Paid at the practice · card"
    end

    test "a no-charge session shows no payment line", %{conn: conn, user: client} do
      pro = pro_with_profile()
      appt = appointment(pro, client, ~N[2026-03-02 09:00:00])
      {:ok, _} = Professionals.PracticePayments.record(pro.id, appt.id, %{"method" => "free"})

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")

      refute has_element?(view, "#payment-history")
      refute view |> element("#my-appt-#{appt.id}") |> render() =~ "Paid at the practice"
    end

    test "\"Show more\" brings the next ten", %{conn: conn, user: client} do
      pro = pro_with_profile()

      for i <- 1..11 do
        paid_online(pro, client, NaiveDateTime.add(~N[2026-03-02 09:00:00], i * 3600), %{
          amount_cents: 2000 + i,
          captured_at: NaiveDateTime.add(~N[2026-03-01 10:00:00], i * 60)
        })
      end

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")

      rows = fn ->
        view
        |> element("#payment-history")
        |> render()
        |> String.split(~s(id="my-payment-))
        |> length()
        |> Kernel.-(1)
      end

      assert rows.() == 10
      refute view |> element("#payment-history") |> render() =~ "€20.01"

      view |> element("#my-payments-more") |> render_click()

      assert rows.() == 11
      assert view |> element("#payment-history") |> render() =~ "€20.01"
      refute has_element?(view, "#my-payments-more")
    end

    test "the section is in Greek for a Greek reader", %{conn: conn, user: client} do
      pro = pro_with_profile()
      paid_at_practice(pro, client, ~N[2026-03-02 09:00:00], "40")

      {:ok, view, _html} = live(conn, "/el/my-nutritionist")
      section = view |> element("#payment-history") |> render()

      assert section =~ "Πληρωμές"
      assert section =~ "Πληρώθηκε στο γραφείο · μετρητά"
      assert section =~ "40,00 €"
    end
  end

  describe "C-5: the client moves an upcoming appointment" do
    alias Mehungry.Professionals.{Appointment, Holidays}

    # A nutritionist open 09:00–17:00 UTC every day, and a confirmed one-hour
    # session a few days ahead; `new_at` is a free time on the next open day.
    defp movable(client, attrs \\ %{}) do
      pro = Mehungry.AccountsFixtures.user_fixture()

      {:ok, _} =
        Professionals.create_professional_profile(%{
          user_id: pro.id,
          display_name: "Dr. Movable",
          specialization: "Clinical",
          timezone: "Etc/UTC"
        })

      {:ok, _} =
        Professionals.replace_availabilities(
          pro.id,
          for(
            dow <- 0..6,
            do: %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[17:00:00]}
          )
        )

      assign_nutritionist(client, pro)

      [day, next_day] =
        Stream.iterate(Date.add(Date.utc_today(), 5), &Date.add(&1, 1))
        |> Stream.reject(&Holidays.closed?(&1, "Etc/UTC"))
        |> Enum.take(2)

      at = NaiveDateTime.new!(day, ~T[10:00:00])

      {:ok, appt} =
        Professionals.create_appointment(
          Map.merge(
            %{
              professional_id: pro.id,
              client_id: client.id,
              scheduled_at: at,
              ends_at: NaiveDateTime.add(at, 3600),
              title: "Follow-up",
              status: "accepted"
            },
            attrs
          )
        )

      %{
        pro: pro,
        appt: appt,
        next_day: next_day,
        new_at: NaiveDateTime.new!(next_day, ~T[11:00:00])
      }
    end

    defp open_move(view, appt) do
      view |> element("#move-appt-#{appt.id} [data-role=move-appointment]") |> render_click()
    end

    defp pick(view, appt, new_at) do
      target = "#move-appt-#{appt.id}"

      view
      |> element(
        ~s(#{target} button[phx-value-date="#{Date.to_iso8601(NaiveDateTime.to_date(new_at))}"])
      )
      |> render_click()

      view
      |> element(~s(#{target} button[phx-value-at="#{NaiveDateTime.to_iso8601(new_at)}"]))
      |> render_click()
    end

    test "pick a day and a time, confirm: the row shows the new time, pending again",
         %{conn: conn, user: client} do
      %{appt: appt, new_at: new_at} = movable(client)

      {:ok, view, html} = live(conn, "/en/my-nutritionist")
      assert has_element?(view, "#my-appt-#{appt.id} [data-role=move-appointment]", "Move")
      # The times are loaded when the dialog opens, not before.
      refute html =~ "Choose a new day"

      assert open_move(view, appt) =~ "Choose a new day"
      html = pick(view, appt, new_at)

      assert html =~ "Your current time is released as soon as you move."
      assert html =~ "You can move this appointment 2 more times."

      view |> element("#move-appt-#{appt.id} [data-role=confirm-move]") |> render_click()
      html = render(view)

      assert html =~ "Appointment moved. Your nutritionist has been asked to accept the new time."
      row = view |> element("#my-appt-#{appt.id}") |> render()
      assert row =~ "11:00"
      assert row =~ "Awaiting confirmation"

      moved = Repo.get!(Appointment, appt.id)
      assert moved.scheduled_at == new_at
      assert moved.status == "requested"
      assert moved.client_reschedule_count == 1
    end

    test "a pending request says the nutritionist still has to accept",
         %{conn: conn, user: client} do
      %{appt: appt, new_at: new_at} = movable(client, %{status: "requested"})

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")
      open_move(view, appt)
      html = pick(view, appt, new_at)

      assert html =~ "Your nutritionist still has to accept the new time."
      refute html =~ "Your current time is released"
    end

    test "no Move button under 24 hours, after two moves, or on a past appointment",
         %{conn: conn, user: client} do
      soon = NaiveDateTime.add(NaiveDateTime.utc_now(:second), 5 * 3600)

      %{appt: late, pro: pro} =
        movable(client, %{scheduled_at: soon, ends_at: NaiveDateTime.add(soon, 3600)})

      twice =
        Repo.insert!(%Appointment{
          professional_id: pro.id,
          client_id: client.id,
          scheduled_at: ~N[2099-03-01 10:00:00],
          ends_at: ~N[2099-03-01 11:00:00],
          title: "Moved twice",
          status: "accepted",
          client_reschedule_count: 2
        })

      past =
        Repo.insert!(%Appointment{
          professional_id: pro.id,
          client_id: client.id,
          scheduled_at: ~N[2025-03-01 10:00:00],
          ends_at: ~N[2025-03-01 11:00:00],
          title: "Old",
          status: "accepted"
        })

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")

      for appt <- [late, twice, past] do
        assert has_element?(view, "#my-appt-#{appt.id}")
        refute has_element?(view, "#my-appt-#{appt.id} [data-role=move-appointment]")
        refute has_element?(view, "#my-appt-#{appt.id} [data-role=move-ask-nutritionist]")
      end
    end

    test "an appointment paid online says to ask the nutritionist", %{conn: conn, user: client} do
      %{appt: appt} = movable(client)

      {:ok, _} =
        Professionals.create_appointment_payment(%{
          appointment_id: appt.id,
          amount_cents: 5000,
          currency: "eur",
          platform_fee_cents: 250,
          status: "paid",
          stripe_payment_intent_id: "pi_move_1"
        })

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")

      refute has_element?(view, "#my-appt-#{appt.id} [data-role=move-appointment]")

      assert has_element?(
               view,
               "#my-appt-#{appt.id} [data-role=move-ask-nutritionist]",
               "ask your nutritionist to change the time"
             )
    end

    test "a forged or non-numeric id changes nothing and does not crash",
         %{conn: conn, user: client} do
      %{appt: appt, new_at: new_at, pro: pro} = movable(client)

      stranger = Mehungry.AccountsFixtures.user_fixture()

      other =
        Repo.insert!(%Appointment{
          professional_id: pro.id,
          client_id: stranger.id,
          scheduled_at: ~N[2099-03-01 10:00:00],
          ends_at: ~N[2099-03-01 11:00:00],
          title: "Not mine",
          status: "accepted"
        })

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")
      open_move(view, appt)
      pick(view, appt, new_at)
      confirm = element(view, "#move-appt-#{appt.id} [data-role=confirm-move]")

      for id <- [to_string(other.id), "abc", ""] do
        assert render_click(confirm, %{"id" => id}) =~ "Could not move the appointment."
      end

      assert Repo.get!(Appointment, other.id).scheduled_at == ~N[2099-03-01 10:00:00]
      assert Repo.get!(Appointment, appt.id).scheduled_at == appt.scheduled_at
      assert Repo.get!(Appointment, appt.id).client_reschedule_count == 0
    end

    test "a time taken while the dialog was open is refused, and the list is refreshed",
         %{conn: conn, user: client} do
      %{appt: appt, new_at: new_at, pro: pro} = movable(client)

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")
      open_move(view, appt)
      pick(view, appt, new_at)

      Repo.insert!(%Appointment{
        professional_id: pro.id,
        client_id: Mehungry.AccountsFixtures.user_fixture().id,
        scheduled_at: new_at,
        ends_at: NaiveDateTime.add(new_at, 3600),
        title: "Quicker",
        status: "accepted"
      })

      html = view |> element("#move-appt-#{appt.id} [data-role=confirm-move]") |> render_click()
      assert html =~ "That time was just taken. Please pick another."

      refute has_element?(
               view,
               ~s(#move-appt-#{appt.id} button[phx-value-at="#{NaiveDateTime.to_iso8601(new_at)}"])
             )

      assert Repo.get!(Appointment, appt.id).scheduled_at == appt.scheduled_at
    end

    test "in Greek for a Greek reader", %{conn: conn, user: client} do
      %{appt: appt, new_at: new_at} = movable(client)

      {:ok, view, _html} = live(conn, "/el/my-nutritionist")
      assert has_element?(view, "#my-appt-#{appt.id} [data-role=move-appointment]", "Αλλαγή ώρας")

      assert open_move(view, appt) =~ "Επιλέξτε νέα ημέρα"
      html = pick(view, appt, new_at)
      assert html =~ "Η τωρινή ώρα αποδεσμεύεται μόλις κάνετε την αλλαγή."
      assert html =~ "Μπορείτε να αλλάξετε την ώρα άλλες 2 φορές."

      view |> element("#move-appt-#{appt.id} [data-role=confirm-move]") |> render_click()
      assert render(view) =~ "Η ώρα άλλαξε. Ζητήθηκε από τον/τη διατροφολόγο σας"
    end
  end

  # ── The questionnaire came with the invitation (outside review D-6) ──────────

  defp question_for(nutritionist) do
    {:ok, question} =
      Mehungry.Onboarding.create_question(%{
        scope: "client",
        professional_id: nutritionist.id,
        prompt_en: "Any food allergies?",
        question_type: "value",
        value_kind: "text",
        active: true
      })

    question
  end

  test "accepting an invitation that carries the questionnaire leads to it, consent first",
       %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    question_for(professional)

    {:ok, inv} =
      Professionals.invite_client_by_id(professional.id, client.id, nil, questionnaire: true)

    {:ok, view, html} = live(conn, "/en/my-nutritionist")
    assert html =~ "They also sent you their questionnaire"

    view
    |> element("button[phx-click=accept_invitation][phx-value-id='#{inv.id}']")
    |> render_click()

    {path, flash} = assert_redirect(view)
    assert path == "/nutritionist-onboarding/#{professional.id}"
    assert flash["info"] =~ "One more step: their questionnaire"
    assert Professionals.get_assignment(professional.id, client.id)

    # The questionnaire page asks for consent before it shows a single question.
    {:ok, page, html} = live(conn, path)
    assert has_element?(page, "#clinical-consent-card")
    refute has_element?(page, "form[phx-submit=save]")
    refute html =~ "Any food allergies?"

    html = render_click(page, "grant_clinical_consent")
    assert html =~ "Any food allergies?"
    assert has_element?(page, "form[phx-submit=save]")
  end

  test "accepting a plain invitation stays on the hub", %{conn: conn, user: client} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    question_for(professional)
    {:ok, inv} = Professionals.invite_client_by_id(professional.id, client.id)

    {:ok, view, html} = live(conn, "/en/my-nutritionist")
    refute html =~ "They also sent you their questionnaire"

    html =
      view
      |> element("button[phx-click=accept_invitation][phx-value-id='#{inv.id}']")
      |> render_click()

    assert html =~ "You now have a nutritionist!"
    refute html =~ "One more step"
  end

  test "someone else's invitation cannot be accepted, and connects nobody",
       %{conn: conn, user: intruder} do
    professional = Mehungry.AccountsFixtures.user_fixture()
    invited = Mehungry.AccountsFixtures.user_fixture()
    question_for(professional)

    {:ok, inv} =
      Professionals.invite_client_by_id(professional.id, invited.id, nil, questionnaire: true)

    {:ok, view, _html} = live(conn, "/en/my-nutritionist")
    html = render_click(view, "accept_invitation", %{"id" => to_string(inv.id)})

    assert html =~ "Could not accept invitation."
    refute Professionals.get_assignment(professional.id, intruder.id)
    refute Professionals.get_assignment(professional.id, invited.id)

    # And the questionnaire is not theirs to open.
    assert {:error, {:redirect, %{to: "/home"}}} =
             live(conn, "/en/nutritionist-onboarding/#{professional.id}")
  end

  describe "D-12: the cancellation rule on an upcoming paid appointment" do
    defp card(appt, status) do
      {:ok, _} =
        Professionals.create_appointment_payment(%{
          appointment_id: appt.id,
          amount_cents: 5000,
          currency: "eur",
          platform_fee_cents: 300,
          status: status,
          stripe_payment_intent_id: "pi_rule_#{appt.id}"
        })
    end

    test "a paid one states the rule it was booked under, not the current setting",
         %{conn: conn, user: client} do
      %{pro: pro, appt: appt} = movable(client)

      # Snapshot fields are not cast: set them as a booking would.
      appt
      |> Ecto.Changeset.change(cancel_full_refund_hours: 48, cancel_half_refund_hours: 12)
      |> Mehungry.Repo.update!()

      card(appt, "paid")

      {:ok, _} =
        pro.id
        |> Professionals.get_professional_profile()
        |> Professionals.update_professional_profile(%{cancellation_policy: "flexible"})

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")

      assert has_element?(
               view,
               "#my-appt-#{appt.id} [data-role=cancellation-rule]",
               "Cancelling: 48h or more before"
             )

      assert has_element?(
               view,
               "#my-appt-#{appt.id} [data-role=cancellation-rule]",
               "between 12 and 48h before, half"
             )
    end

    test "a card hold says nothing is charged until the nutritionist accepts",
         %{conn: conn, user: client} do
      %{appt: appt} = movable(client, %{status: "requested"})
      card(appt, "authorized")

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")

      assert has_element?(
               view,
               "#my-appt-#{appt.id} [data-role=cancellation-rule]",
               "Nothing is charged until your nutritionist accepts"
             )

      # No snapshot → the platform rule.
      assert has_element?(
               view,
               "#my-appt-#{appt.id} [data-role=cancellation-rule]",
               "24h or more before"
             )
    end

    test "an appointment with no card payment has no rule line", %{conn: conn, user: client} do
      %{appt: appt} = movable(client)

      {:ok, view, _html} = live(conn, "/en/my-nutritionist")

      assert has_element?(view, "#my-appt-#{appt.id}")
      refute has_element?(view, "#my-appt-#{appt.id} [data-role=cancellation-rule]")
    end
  end
end
