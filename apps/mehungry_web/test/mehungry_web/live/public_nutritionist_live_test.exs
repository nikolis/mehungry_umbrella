defmodule MehungryWeb.PublicNutritionistLiveTest do
  @moduledoc """
  The public, SEO-indexed nutritionist directory + profile + booking flow — the
  product's primary-audience discovery surface (`/nutritionists`,
  `/nutritionists/:slug`). Guards:

    * the directory lists public profiles, hides private ones, filters by city;
    * the profile's **synchronous dead render** carries the bio/city + the
      `LocalBusiness`/`Person` JSON-LD Googlebot indexes (the local-intent SEO
      the feature exists for — see `professional_profiles.md`);
    * the request → accept booking wizard: logged-out visitors are sent to log
      in, logged-in visitors can request an open slot, and a slot taken out from
      under them surfaces a friendly error instead of a crash.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo}

  defp public_profile(attrs) do
    user = Mehungry.AccountsFixtures.user_fixture()

    {:ok, profile} =
      %{
        user_id: user.id,
        specialization: "Clinical Dietitian",
        display_name: "Maria Papadaki",
        city: "Rethymno",
        bio: "Twenty years helping families in Crete eat well.",
        is_public: true,
        degree: "BSc Nutrition and Dietetics"
      }
      |> Map.merge(attrs)
      |> Professionals.create_professional_profile()

    {user, profile}
  end

  # A full week of 09:00–11:00 availability → future 60-min slots every day.
  defp with_availability(user) do
    rows =
      for dow <- 0..6, do: %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[11:00:00]}

    {:ok, _} = Professionals.replace_availabilities(user.id, rows)
    user
  end

  describe "/nutritionists directory" do
    test "lists public profiles and hides private ones", %{conn: conn} do
      public_profile(%{display_name: "Public Maria", city: "Rethymno"})
      public_profile(%{display_name: "Hidden Nikos", city: "Rethymno", is_public: false})

      {:ok, _view, html} = live(conn, ~p"/nutritionists")

      assert html =~ "Public Maria"
      refute html =~ "Hidden Nikos"
    end

    test "filters by topic, language and online", %{conn: conn} do
      public_profile(%{
        display_name: "Diabetes Online",
        specialties: ["blood_sugar"],
        languages: ["el"],
        consults_online: true
      })

      public_profile(%{display_name: "Sports Office", specialties: ["sports"], languages: ["en"]})

      {:ok, _view, html} = live(conn, ~p"/nutritionists?topic=blood_sugar")
      assert html =~ "Diabetes Online"
      refute html =~ "Sports Office"

      {:ok, _view, html} = live(conn, ~p"/nutritionists?language=en")
      assert html =~ "Sports Office"
      refute html =~ "Diabetes Online"

      {:ok, _view, html} = live(conn, ~p"/nutritionists?mode=online")
      assert html =~ "Diabetes Online"
      refute html =~ "Sports Office"
    end

    test "a profile with a placeholder bio is left out of the directory", %{conn: conn} do
      public_profile(%{display_name: "Real Person"})
      {_user, junk} = public_profile(%{display_name: "Junk Person", bio: "test"})

      {:ok, _view, html} = live(conn, ~p"/nutritionists")
      assert html =~ "Real Person"
      refute html =~ "Junk Person"

      # The page itself still opens by its link.
      assert conn |> get("/en/nutritionists/#{junk.slug}") |> html_response(200) =~ "Junk Person"
    end

    test "a search that finds nobody starts the waitlist from the topic searched",
         %{conn: conn} do
      public_profile(%{display_name: "Someone", specialties: ["sports"]})

      {:ok, _view, html} = live(conn, ~p"/nutritionists?topic=kidney")
      assert html =~ "find-help"
      assert html =~ ~r/value="kidney"[^>]*checked/
    end

    test "filters by city (local-intent query)", %{conn: conn} do
      public_profile(%{display_name: "Rethymno Person", city: "Rethymno"})
      public_profile(%{display_name: "Athens Person", city: "Athens"})

      {:ok, _view, html} = live(conn, ~p"/nutritionists?city=Athens")

      assert html =~ "Athens Person"
      refute html =~ "Rethymno Person"
      assert html =~ "Nutritionists in Athens"
    end

    test "the filter form patches the URL and re-queries", %{conn: conn} do
      public_profile(%{display_name: "Rethymno Person", city: "Rethymno"})
      public_profile(%{display_name: "Athens Person", city: "Athens"})

      {:ok, view, _html} = live(conn, ~p"/nutritionists")

      html =
        view
        |> element("form[phx-change=filter]")
        |> render_change(%{"city" => "Athens", "q" => ""})

      assert_patched(view, ~p"/nutritionists?city=Athens")
      assert html =~ "Athens Person"
      refute html =~ "Rethymno Person"
    end

    test "a search with no match shows the waitlist form, city prefilled", %{conn: conn} do
      public_profile(%{display_name: "Someone", city: "Rethymno"})

      {:ok, _view, html} = live(conn, ~p"/nutritionists?city=Nowhere")

      assert html =~ "No nutritionist in Nowhere yet"
      assert html =~ ~s(id="nutritionist-waitlist-form")
      assert html =~ ~s(value="Nowhere")
    end

    test "dead render carries ItemList JSON-LD for crawlers", %{conn: conn} do
      public_profile(%{display_name: "SEO Maria"})

      body = conn |> get(~p"/nutritionists") |> html_response(200)

      assert body =~ ~s("@type":"ItemList")
      assert body =~ "SEO Maria"
      assert body =~ "https://www.m3hungry.com/en/nutritionists/"
    end

    test "dead render omits the ItemList when there are no public profiles", %{conn: conn} do
      body = conn |> get(~p"/nutritionists") |> html_response(200)
      refute body =~ ~s("@type":"ItemList")
    end
  end

  describe "/nutritionists/:slug profile" do
    test "shows credentials, and the register only when one is named", %{conn: conn} do
      {_user, registered} =
        public_profile(%{
          display_name: "Sarah Murphy",
          registration_body: "HCPC",
          registration_number: "DT012345",
          degree: "BSc Nutrition and Dietetics",
          licence_number: "A-1234"
        })

      {_user, plain} =
        public_profile(%{display_name: "No Register", registration_number: "999", degree: nil})

      html = conn |> get("/en/nutritionists/#{registered.slug}") |> html_response(200)
      assert html =~ "profile-credentials"
      assert html =~ "BSc Nutrition and Dietetics"
      assert html =~ "A-1234"
      assert html =~ "HCPC · DT012345"
      # A register with a known public lookup links to it.
      assert html =~ "https://www.hcpc-uk.org/check-the-register/"
      refute html =~ "as stated by the nutritionist"

      html = conn |> get("/en/nutritionists/#{plain.slug}") |> html_response(200)
      refute html =~ "profile-credentials"
    end

    test "shows what they help with, languages, modality and services with prices",
         %{conn: conn} do
      {user, profile} =
        public_profile(%{
          specialties: ["blood_sugar", "digestion"],
          languages: ["el", "en"],
          consults_in_person: true,
          consults_online: true
        })

      {:ok, _} =
        Professionals.create_service(%{
          professional_id: user.id,
          kind: "session",
          name: "First consultation",
          price_eur: "50",
          duration_minutes: 60
        })

      body = conn |> get("/en/nutritionists/#{profile.slug}") |> html_response(200)

      assert body =~ "Blood sugar / diabetes"
      assert body =~ "Digestion / IBS"
      assert body =~ "Ελληνικά, English"
      assert body =~ "In person and online"
      assert body =~ "First consultation"
      # No online payments → the client pays at the session.
      assert body =~ "€50.00 · pay at the practice"
      assert body =~ ~s("knowsLanguage":["Ελληνικά","English"])
    end

    test "the Greek profile has a Greek <title> (5-C)", %{conn: conn} do
      {_user, profile} = public_profile(%{display_name: "Maria Papadaki", city: "Αθήνα"})

      body = conn |> get("/el/nutritionists/#{profile.slug}") |> html_response(200)
      assert body =~ "<title>Maria Papadaki — Διατροφολόγος, Αθήνα"

      body = build_conn() |> get("/en/nutritionists/#{profile.slug}") |> html_response(200)
      # The city in the page's language (6-G).
      assert body =~ "<title>Maria Papadaki — Nutritionist in Athens"
    end

    test "the JSON-LD url is the canonical www + locale address", %{conn: conn} do
      {_user, profile} = public_profile(%{})

      body = conn |> get("/el/nutritionists/#{profile.slug}") |> html_response(200)
      assert body =~ ~s("url":"https://www.m3hungry.com/el/nutritionists/#{profile.slug}")
      refute body =~ ~s("url":"http://localhost)
    end

    test "synchronous dead render carries bio/city + LocalBusiness & Person JSON-LD",
         %{conn: conn} do
      {_user, profile} =
        public_profile(%{
          display_name: "Maria Papadaki",
          specialization: "Clinical Dietitian",
          city: "Rethymno",
          bio: "Caring dietitian in Crete."
        })

      body = conn |> get(~p"/nutritionists/#{profile.slug}") |> html_response(200)

      assert body =~ "Maria Papadaki"
      assert body =~ "Caring dietitian in Crete."
      assert body =~ "Rethymno"
      assert body =~ ~s("@type":"LocalBusiness")
      assert body =~ ~s("@type":"Person")
    end

    test "an unknown slug serves a real 404 (never a soft-404 redirect)", %{conn: conn} do
      # Intentional SEO decision in Show.mount/3: a dead profile URL must 404,
      # not 302 to the directory, so crawlers don't suppress the whole
      # /nutritionists/:slug pattern.
      assert_raise Ecto.NoResultsError, fn ->
        live(conn, ~p"/nutritionists/no-such-nutritionist")
      end
    end
  end

  describe "booking wizard" do
    setup do
      {user, profile} = public_profile(%{})
      with_availability(user)
      %{profile: profile}
    end

    test "a logged-out visitor sees free times and signs in only to confirm one", %{
      conn: conn,
      profile: profile
    } do
      {:ok, view, html} = live(conn, ~p"/nutritionists/#{profile.slug}")

      assert html =~ "Book a session"
      # The wizard itself is open to visitors: days to pick from, no log-in wall.
      refute html =~ "Log in to continue"

      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(profile.user_id, today, Date.add(today, 30))

      select_date(view, slot)
      html = select_slot(view, slot)

      # Confirming needs an account: log in or sign up, then come straight back
      # to this time (the slot rides along as ?slot=…).
      assert html =~ "Log in to request this time"
      assert html =~ "Create an account"
      # The return path is itself a query value, so the slot is encoded twice.
      encoded =
        "slot%3D" <> URI.encode_www_form(URI.encode_www_form(NaiveDateTime.to_iso8601(slot)))

      assert html =~ "return_to="
      assert html =~ encoded
    end

    test "coming back after signing in reopens the booking on the chosen time", %{
      conn: conn,
      profile: profile
    } do
      client = Mehungry.AccountsFixtures.user_fixture()
      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(profile.user_id, today, Date.add(today, 30))

      {:ok, view, _html} =
        live(
          log_in_user(conn, client),
          ~p"/nutritionists/#{profile.slug}?#{[slot: NaiveDateTime.to_iso8601(slot)]}"
        )

      # The chosen time is selected and the confirm step is there.
      assert has_element?(view, ~s|form[phx-submit="confirm_booking"]|)
      html = confirm_booking(view, "")
      assert html =~ "Request sent!"
    end

    test "a logged-in visitor can request an open slot", %{conn: conn, profile: profile} do
      client = Mehungry.AccountsFixtures.user_fixture()
      conn = log_in_user(conn, client)

      {:ok, view, _html} = live(conn, ~p"/nutritionists/#{profile.slug}")

      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(profile.user_id, today, Date.add(today, 30))

      select_date(view, slot)
      select_slot(view, slot)
      html = confirm_booking(view, "Looking forward to it")

      assert html =~ "Request sent!"

      appt =
        Repo.get_by(Professionals.Appointment,
          professional_id: profile.user_id,
          client_id: client.id
        )

      assert appt.status == "requested"
      assert appt.scheduled_at == slot
      # Not titled with the nutritionist's own name (9-F).
      refute appt.title =~ (profile.display_name || "—")
      refute appt.title =~ "Consultation with"
    end

    test "a returning client is booked straight away when the practice allows it", %{
      conn: conn,
      profile: profile
    } do
      {:ok, _} =
        Professionals.update_professional_profile(profile, %{instant_booking_returning: true})

      client = Mehungry.AccountsFixtures.user_fixture()

      Repo.insert!(%Professionals.TutorClientAssignment{
        professional_id: profile.user_id,
        client_id: client.id
      })

      conn = log_in_user(conn, client)
      {:ok, view, _html} = live(conn, ~p"/nutritionists/#{profile.slug}")

      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(profile.user_id, today, Date.add(today, 30))

      select_date(view, slot)
      select_slot(view, slot)
      html = confirm_booking(view, "")

      assert html =~ "You&#39;re booked!"

      appt =
        Repo.get_by(Professionals.Appointment,
          professional_id: profile.user_id,
          client_id: client.id
        )

      assert appt.status == "accepted"

      Oban.Testing.assert_enqueued(Mehungry.Repo,
        worker: Mehungry.ObanWorkers.AppointmentMailerWorker,
        args: %{"kind" => "accepted", "appointment_id" => appt.id}
      )

      Oban.Testing.assert_enqueued(Mehungry.Repo,
        worker: Mehungry.ObanWorkers.AppointmentMailerWorker,
        args: %{"kind" => "booked", "appointment_id" => appt.id}
      )
    end

    test "the cancellation-policy notice shows at the paid-booking confirm step", %{
      conn: conn,
      profile: profile
    } do
      # Payments live + a priced service → the policy notice must appear before Confirm.
      prev = Application.get_env(:mehungry, :consultation_payments_enabled)
      Application.put_env(:mehungry, :consultation_payments_enabled, true)

      on_exit(fn ->
        if is_nil(prev),
          do: Application.delete_env(:mehungry, :consultation_payments_enabled),
          else: Application.put_env(:mehungry, :consultation_payments_enabled, prev)
      end)

      {:ok, _service} =
        Professionals.create_service(%{
          professional_id: profile.user_id,
          kind: "session",
          name: "Initial consultation",
          price_cents: 5000,
          currency: "eur",
          duration_minutes: 60
        })

      # The practice can be paid online (Stripe Connect set up).
      profile
      |> Ecto.Changeset.change(
        stripe_connect_account_id: "acct_test",
        stripe_charges_enabled: true
      )
      |> Mehungry.Repo.update!()

      client = Mehungry.AccountsFixtures.user_fixture()
      conn = log_in_user(conn, client)

      {:ok, view, _html} = live(conn, ~p"/nutritionists/#{profile.slug}")

      service = hd(Professionals.list_active_services(profile.user_id))

      view
      |> element(~s|button[phx-click="select_booking_service"][phx-value-id="#{service.id}"]|)
      |> render_click()

      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(profile.user_id, today, Date.add(today, 30))

      select_date(view, slot)
      html = select_slot(view, slot)

      assert html =~ "authorised now"
      # Thresholds interpolated from config (24h / 4h) so copy can't drift, and
      # the fee a 24h+ cancellation keeps is shown in money (5% + €0.50 of €50).
      assert html =~ "cancel 24h or more before"
      assert html =~ "except the €3.00 booking fee"
      assert html =~ "between 4 and 24h before, half"
      refute html =~ "%{"
      assert html =~ ~r/href="[^"]*\/terms"/
    end

    test "the notice shows the nutritionist's own cancellation rule; a rule changed after the page opened is not booked (D-12)",
         %{conn: conn, profile: profile} do
      prev = Application.get_env(:mehungry, :consultation_payments_enabled)
      Application.put_env(:mehungry, :consultation_payments_enabled, true)

      on_exit(fn ->
        if is_nil(prev),
          do: Application.delete_env(:mehungry, :consultation_payments_enabled),
          else: Application.put_env(:mehungry, :consultation_payments_enabled, prev)
      end)

      {:ok, service} =
        Professionals.create_service(%{
          professional_id: profile.user_id,
          kind: "session",
          name: "Initial consultation",
          price_cents: 5000,
          currency: "eur",
          duration_minutes: 60
        })

      profile =
        profile
        |> Ecto.Changeset.change(
          stripe_connect_account_id: "acct_test",
          stripe_charges_enabled: true,
          cancellation_policy: "strict"
        )
        |> Mehungry.Repo.update!()

      client = Mehungry.AccountsFixtures.user_fixture()
      conn = log_in_user(conn, client)
      {:ok, view, _html} = live(conn, ~p"/nutritionists/#{profile.slug}")

      view
      |> element(~s|button[phx-click="select_booking_service"][phx-value-id="#{service.id}"]|)
      |> render_click()

      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(profile.user_id, today, Date.add(today, 30))
      select_date(view, slot)
      html = select_slot(view, slot)

      assert html =~ "cancel 48h or more before"
      assert html =~ "between 12 and 48h before, half"

      # The nutritionist switches to the flexible rule while the page is open.
      {:ok, _} =
        Professionals.update_professional_profile(profile, %{cancellation_policy: "flexible"})

      html = confirm_booking(view, "")

      assert html =~ "The cancellation rule for this nutritionist has just changed"
      assert html =~ "cancel 12h or more before"
      assert Professionals.list_appointments_for_client(client.id) == []
    end

    test "a pay-at-the-practice service promises no card hold (9-B)", %{
      conn: conn,
      profile: profile
    } do
      # Payments are live, but this practice can't be paid online yet.
      prev = Application.get_env(:mehungry, :consultation_payments_enabled)
      Application.put_env(:mehungry, :consultation_payments_enabled, true)

      on_exit(fn ->
        if is_nil(prev),
          do: Application.delete_env(:mehungry, :consultation_payments_enabled),
          else: Application.put_env(:mehungry, :consultation_payments_enabled, prev)
      end)

      {:ok, service} =
        Professionals.create_service(%{
          professional_id: profile.user_id,
          kind: "session",
          name: "Initial consultation",
          price_cents: 5000,
          currency: "eur",
          duration_minutes: 60
        })

      conn = log_in_user(conn, Mehungry.AccountsFixtures.user_fixture())
      {:ok, view, _html} = live(conn, ~p"/nutritionists/#{profile.slug}")

      html =
        view
        |> element(~s|button[phx-click="select_booking_service"][phx-value-id="#{service.id}"]|)
        |> render_click()

      assert html =~ "pay at the practice"

      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(profile.user_id, today, Date.add(today, 30))
      select_date(view, slot)
      html = select_slot(view, slot)

      refute html =~ "authorised now"
    end

    test "a slot taken before confirm surfaces a friendly error", %{conn: conn, profile: profile} do
      client = Mehungry.AccountsFixtures.user_fixture()
      conn = log_in_user(conn, client)

      {:ok, view, _html} = live(conn, ~p"/nutritionists/#{profile.slug}")

      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(profile.user_id, today, Date.add(today, 30))

      select_date(view, slot)
      select_slot(view, slot)

      # A concurrent visitor grabs the same slot before this one confirms.
      other = Mehungry.AccountsFixtures.user_fixture()
      {:ok, _} = Professionals.request_appointment(profile.user_id, other.id, slot, title: "C")

      html = confirm_booking(view, "")

      assert html =~ "just taken"
    end

    # The booking wizard is a LiveComponent, so events must be driven through the
    # DOM (so `phx-target` routes them to the component, not the root LiveView).
    test "slots are grouped and shown on the nutritionist's local clock", %{conn: conn} do
      {user, profile} = public_profile(%{timezone: "Europe/Athens", display_name: "Eleni"})
      with_availability(user)
      conn = log_in_user(conn, Mehungry.AccountsFixtures.user_fixture())

      {:ok, view, _html} = live(conn, ~p"/nutritionists/#{profile.slug}")

      # Slots are stored/submitted as UTC; 09:00 Athens is 07:00 or 06:00 UTC.
      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(profile.user_id, today, Date.add(today, 30))
      local = Mehungry.Time.to_local_dt(slot, "Europe/Athens")
      assert local.hour in [9, 10]
      refute slot.hour == local.hour

      html =
        view
        |> element(
          ~s|button[phx-click="select_booking_date"][phx-value-date="#{Date.to_iso8601(DateTime.to_date(local))}"]|
        )
        |> render_click()

      assert html =~ Calendar.strftime(local, "%H:%M")
      assert html =~ local.zone_abbr
      refute html =~ ~r/>\s*#{Calendar.strftime(slot, "%H:%M")}\s*</

      html = select_slot(view, slot)
      assert html =~ Calendar.strftime(local, "%H:%M") <> " " <> local.zone_abbr
    end

    test "choosing a shorter service offers times at that length (P2-08)", %{
      conn: conn,
      profile: profile
    } do
      # The first service (selected by default) is an hour long.
      {:ok, _} =
        Professionals.create_service(%{
          professional_id: profile.user_id,
          kind: "session",
          name: "Consultation",
          duration_minutes: 60,
          position: 0
        })

      {:ok, short} =
        Professionals.create_service(%{
          professional_id: profile.user_id,
          kind: "session",
          name: "Quick check-in",
          duration_minutes: 30,
          position: 1
        })

      {:ok, view, _html} = live(conn, ~p"/nutritionists/#{profile.slug}")

      today = Date.utc_today()
      [first | _] = Professionals.available_slots(profile.user_id, today, Date.add(today, 30))
      half_past = NaiveDateTime.add(first, 30 * 60)

      # The hour-long default has no half-past time…
      refute select_date(view, first) =~ ~s|phx-value-at="#{NaiveDateTime.to_iso8601(half_past)}"|

      view
      |> element(~s|button[phx-click="select_booking_service"][phx-value-id="#{short.id}"]|)
      |> render_click()

      # …the 30-minute service does, and the chosen day stays open.
      html = render(view)
      assert html =~ ~s|phx-value-at="#{NaiveDateTime.to_iso8601(half_past)}"|
    end

    test "a practice that also sees clients online lets the client choose (P2-09)", %{conn: conn} do
      {user, profile} = public_profile(%{display_name: "Both Ways", consults_online: true})
      with_availability(user)
      client = Mehungry.AccountsFixtures.user_fixture()
      conn = log_in_user(conn, client)

      {:ok, view, html} = live(conn, ~p"/nutritionists/#{profile.slug}")
      assert html =~ "booking-modality"

      view
      |> element(~s|#booking-modality button[phx-value-modality="online"]|)
      |> render_click()

      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(profile.user_id, today, Date.add(today, 30))
      select_date(view, slot)
      select_slot(view, slot)
      confirm_booking(view, "")

      assert [%{modality: "online"}] =
               Professionals.list_appointments_for_professional(
                 user.id,
                 NaiveDateTime.add(slot, -60),
                 NaiveDateTime.add(slot, 60)
               )
    end

    defp select_date(view, slot) do
      date = slot |> NaiveDateTime.to_date() |> Date.to_iso8601()

      view
      |> element(~s|button[phx-click="select_booking_date"][phx-value-date="#{date}"]|)
      |> render_click()
    end

    defp select_slot(view, slot) do
      at = NaiveDateTime.to_iso8601(slot)

      view
      |> element(~s|button[phx-click="select_booking_slot"][phx-value-at="#{at}"]|)
      |> render_click()
    end

    defp confirm_booking(view, notes) do
      view
      |> element(~s|form[phx-submit="confirm_booking"]|)
      |> render_submit(%{"notes" => notes})
    end
  end

  describe "booking up front (5-I)" do
    test "the profile shows price, next free time and Book at the top, and on a phone at the bottom",
         %{conn: conn} do
      {user, profile} = public_profile(%{display_name: "Up Front", timezone: "Etc/UTC"})
      with_availability(user)

      {:ok, _} =
        Professionals.create_service(%{
          professional_id: user.id,
          kind: "session",
          name: "Session",
          duration_minutes: 60,
          price_cents: 5000
        })

      {:ok, view, _html} = live(conn, ~p"/nutritionists/#{profile.slug}")
      summary = view |> element("#profile-booking-summary") |> render()
      assert summary =~ "Book a session"
      assert summary =~ "From"
      assert summary =~ "pay at the practice"
      assert summary =~ "Next free:"
      # One press opens the booking (9-B): the hero and the phone bar open the
      # modal directly; the side card is hidden on a phone.
      assert has_element?(view, "#profile-hero-book[phx-click]")
      assert has_element?(view, "#profile-sticky-book button[phx-click]")
      refute has_element?(view, "a[href='#booking']")
      assert has_element?(view, "#booking")
    end

    test "directory cards carry Book and the next free time, without the pin emoji", %{conn: conn} do
      {user, profile} = public_profile(%{display_name: "Card Person"})
      with_availability(user)

      {:ok, _view, html} = live(conn, ~p"/nutritionists")
      assert html =~ ~s(href="/nutritionists/#{profile.slug}#booking")
      assert html =~ "Next free:"
      refute html =~ "📍"
    end
  end
end
