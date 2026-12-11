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

      html = render(view)
      assert html =~ "The client was told in the app"
      assert has_element?(view, "#plan-delivery")
      assert has_element?(view, "#plan-send", "Send again")

      assert [%{type: "plan_published", data: %{"start_date" => week}}] =
               Notifications.list(client.id)

      assert week == Date.to_iso8601(monday())
      assert PlanDrafts.last_sent_at(pro.id, client.id, monday())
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
  end
end
