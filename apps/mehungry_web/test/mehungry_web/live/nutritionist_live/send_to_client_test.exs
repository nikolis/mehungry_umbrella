defmodule MehungryWeb.NutritionistLive.SendToClientTest do
  @moduledoc """
  Worklist 8-E: from a booking to a client, and the plan reaching the client —
  "Invite as client" on Today, the inbox's "can't read" badge, "Send to client"
  on the Plan, the client's hub leading with their week and its PDF, and the
  nutritionist's "View as client".
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{History, Notifications, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{Appointment, PlanDrafts, TutorClientAssignment}

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)
    %{conn: log_in_user(conn, pro), pro: pro}
  end

  defp assign_client(pro, client),
    do: Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

  defp plan_meal(client, pro, date) do
    {:ok, meal} =
      History.create_user_meal(
        %{
          user_id: client.id,
          title: "Lunch",
          meal_type: "lunch",
          start_dt: NaiveDateTime.new!(date, ~T[12:00:00]),
          free_food_user_meals: [%{name: "Lentil soup", grams: 300.0, nutrients_per_100g: %{}}]
        },
        added_by: pro.id
      )

    meal
  end

  defp monday, do: Date.beginning_of_week(Date.utc_today())

  describe "Today: someone who booked" do
    test "is offered as a client and can be invited", %{conn: conn, pro: pro} do
      booker = Mehungry.AccountsFixtures.user_fixture()

      Repo.insert!(%Appointment{
        professional_id: pro.id,
        client_id: booker.id,
        scheduled_at:
          NaiveDateTime.utc_now()
          |> NaiveDateTime.add(-3 * 86_400, :second)
          |> NaiveDateTime.truncate(:second),
        title: "First consult",
        status: "accepted"
      })

      assert [%{client: %{id: id}}] = Professionals.bookers_not_clients(pro.id)
      assert id == booker.id

      {:ok, view, _html} = live(conn, "/nutritionist")
      assert has_element?(view, "#booker-#{booker.id}")

      view |> element("#booker-#{booker.id} button", "Invite as client") |> render_click()

      assert render(view) =~ "Invitation sent"
      refute has_element?(view, "#booker-#{booker.id}")
      assert Professionals.bookers_not_clients(pro.id) == []
    end

    test "a client is not offered", %{pro: pro} do
      client = Mehungry.AccountsFixtures.user_fixture()
      assign_client(pro, client)

      Repo.insert!(%Appointment{
        professional_id: pro.id,
        client_id: client.id,
        scheduled_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second),
        title: "Follow-up",
        status: "accepted"
      })

      assert Professionals.bookers_not_clients(pro.id) == []
    end
  end

  test "the inbox says when a client can't read the thread", %{conn: conn, pro: pro} do
    {:ok, %{user: managed}} = Professionals.create_managed_client(pro.id, "Eleni")
    {:ok, _} = Professionals.send_message(pro.id, managed.id, pro.id, "Here is your plan")

    {:ok, view, _html} = live(conn, "/nutritionist/messages")
    assert has_element?(view, "#thread-no-login-#{managed.id}")
  end

  describe "Send to client" do
    test "notifies the client and the Plan says it was sent", %{conn: conn, pro: pro} do
      client = Mehungry.AccountsFixtures.user_fixture()
      assign_client(pro, client)
      plan_meal(client, pro, Date.add(monday(), 6))

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
      view |> element("#plan-send") |> render_click()

      # A preview first (9-D): what goes, and the client's card.
      assert has_element?(view, "#send-preview-summary", "1 day with meals")
      assert has_element?(view, "#send-preview-summary", "6 empty")
      assert has_element?(view, "#send-preview-summary", "no calorie target")
      assert has_element?(view, "#send_preview_modal #client-plan-week", "Lentil soup")
      assert Notifications.list(client.id) == []

      view |> element("#send-preview-confirm") |> render_click()

      html = render(view)
      assert html =~ "The client was told in the app"
      assert has_element?(view, "#plan-delivery")
      assert has_element?(view, "#plan-send", "Send again")

      assert [%{type: "plan_published", data: %{"start_date" => week}}] =
               Notifications.list(client.id)

      assert week == Date.to_iso8601(monday())
      assert PlanDrafts.last_sent_at(pro.id, client.id, monday())
    end

    test "a week with a food the client must avoid can't be sent until it's removed (9-D)",
         %{conn: conn, pro: pro} do
      client = Mehungry.AccountsFixtures.user_fixture()
      assign_client(pro, client)
      {:ok, record} = Professionals.ensure_client_record(pro.id, client)
      {:ok, _} = Professionals.set_client_allergies(record, %{"allergy_notes" => "lentil"})
      plan_meal(client, pro, Date.add(monday(), 6))

      {:ok, _} =
        History.create_user_meal(
          %{
            user_id: client.id,
            title: "Dinner",
            meal_type: "dinner",
            start_dt: NaiveDateTime.new!(Date.add(monday(), 6), ~T[19:00:00]),
            free_food_user_meals: [%{name: "Rice pilaf", grams: 200.0, nutrients_per_100g: %{}}]
          },
          added_by: pro.id
        )

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan")
      view |> element("#plan-send") |> render_click()

      assert has_element?(view, "#send-preview-blocked", "Lentil soup")
      refute has_element?(view, "#send-preview-confirm")

      # A forged send is refused the same way.
      render_click(view, "send_week", %{})
      assert Notifications.list(client.id) == []

      view |> element("#send-preview-remove") |> render_click()

      assert [%{type: "plan_published"}] = Notifications.list(client.id)
      # The lentil soup is gone; the rest of the week stays.
      foods =
        client.id
        |> History.list_calendar_user_meals(monday(), Date.add(monday(), 6))
        |> Enum.flat_map(& &1.free_food_user_meals)
        |> Enum.map(& &1.name)

      assert foods == ["Rice pilaf"]
    end

    test "a client with no login gets the PDF, not a send button", %{conn: conn, pro: pro} do
      {:ok, %{user: managed}} = Professionals.create_managed_client(pro.id, "Eleni")
      plan_meal(managed, pro, Date.add(monday(), 6))

      {:ok, view, _html} = live(conn, "/nutritionist/clients/#{managed.id}/plan")
      refute has_element?(view, "#plan-send")
      assert has_element?(view, "#plan-no-login", "sent as a PDF")
      assert PlanDrafts.send_week(pro.id, managed.id, monday()) == {:error, :no_login}
    end
  end

  describe "the client's hub" do
    test "shows next week once it has been sent (9-E)", %{pro: pro} do
      client = Mehungry.AccountsFixtures.user_fixture()
      assign_client(pro, client)
      next_monday = Date.add(monday(), 7)
      plan_meal(client, pro, next_monday)

      conn = log_in_user(build_conn(), client)
      {:ok, view, _html} = live(conn, "/el/my-nutritionist")
      refute has_element?(view, "#client-plan-next-week")

      {:ok, _} = PlanDrafts.send_week(pro.id, client.id, next_monday)
      {:ok, view, _html} = live(conn, "/el/my-nutritionist")
      assert has_element?(view, "#client-plan-next-week", "Lentil soup")
    end

    test "an online session says so (9-E)", %{pro: pro} do
      client = Mehungry.AccountsFixtures.user_fixture()
      assign_client(pro, client)

      {:ok, appt} =
        Professionals.create_appointment(%{
          professional_id: pro.id,
          client_id: client.id,
          scheduled_at: ~N[2099-03-01 10:00:00],
          ends_at: ~N[2099-03-01 11:00:00],
          title: "Follow-up",
          status: "accepted",
          modality: "online"
        })

      conn = log_in_user(build_conn(), client)
      {:ok, view, _html} = live(conn, "/en/my-nutritionist")
      assert has_element?(view, "#my-appt-#{appt.id}", "Online")
      assert has_element?(view, "#my-appt-#{appt.id}", "will send the video link")
    end

    test "leads with the week's plan and its PDF", %{pro: pro} do
      client = Mehungry.AccountsFixtures.user_fixture()
      assign_client(pro, client)
      plan_meal(client, pro, Date.add(monday(), 6))

      conn = log_in_user(build_conn(), client)
      {:ok, view, _html} = live(conn, "/el/my-nutritionist")

      assert has_element?(view, "#client-plan-week", "Lentil soup")
      assert has_element?(view, "#client-plan-pdf")

      {:ok, pdf, html} = live(conn, "/el/my-nutritionist/plan")
      assert html =~ "Lentil soup"
      # The client's printout has none of the workspace's controls.
      refute has_element?(pdf, "#plan-language")
      refute has_element?(pdf, "#plan-allergy-suggestions")
    end

    test "has no plan card and no PDF without a nutritionist" do
      client = Mehungry.AccountsFixtures.user_fixture()
      conn = log_in_user(build_conn(), client)

      {:ok, view, _html} = live(conn, "/el/my-nutritionist")
      refute has_element?(view, "#client-plan-week")

      assert {:error, {:live_redirect, %{to: "/my-nutritionist"}}} =
               live(conn, "/el/my-nutritionist/plan")
    end
  end

  test "View as client shows the client's card", %{conn: conn, pro: pro} do
    client = Mehungry.AccountsFixtures.user_fixture()
    assign_client(pro, client)
    plan_meal(client, pro, Date.add(monday(), 6))

    {:ok, file, _html} = live(conn, "/nutritionist/clients/#{client.id}")
    assert has_element?(file, "#view-as-client")

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/client-view")
    assert has_element?(view, "#client-plan-week", "Lentil soup")
    refute has_element?(view, "#client-view-no-login")

    # What else the client sees on their page (9-D): appointments and messages.
    assert has_element?(view, "#client-view-appointments", "No upcoming appointments")
    assert has_element?(view, "#client-view-messages", "No messages yet")

    {:ok, _} = Professionals.send_message(pro.id, client.id, client.id, "Can I swap lunch?")
    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/client-view")
    assert has_element?(view, "#client-view-messages", "Can I swap lunch?")
  end
end
