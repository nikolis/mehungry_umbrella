defmodule MehungryWeb.NutritionistLive.NavigationTest do
  @moduledoc """
  The workspace navigation (worklist P2-02, 5-K, 7-G): the sidebar entries with
  the current page marked, the phone tab bar, the phone top bar, breadcrumbs on deep pages, and the retired
  `/nutritionist/conditions` URLs landing on Research.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment
  alias MehungryWeb.NutritionistNav

  describe "active_href/1" do
    test "the longest matching entry wins; the dashboard matches only itself" do
      assert NutritionistNav.active_href("/nutritionist") == "/nutritionist"
      assert NutritionistNav.active_href("/nutritionist/clients/12") == "/nutritionist/clients"
      assert NutritionistNav.active_href("/nutritionist/records/12") == "/nutritionist/clients"
      assert NutritionistNav.active_href("/nutritionist/research/7") == "/nutritionist/research"

      assert NutritionistNav.active_href("/nutritionist/research/notes") ==
               "/nutritionist/research/notes"

      assert NutritionistNav.active_href("/nutritionist/researcher") == nil
      assert NutritionistNav.active_href(nil) == nil
    end
  end

  setup %{conn: conn} do
    nutritionist = user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist}
  end

  test "the sidebar: pages with their sub-pages, two headings, nothing folded (7-G)",
       %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/nutritionist/clients")

    for label <- [
          "Today",
          "Schedule",
          "Clients",
          "Messages",
          "Research",
          "Plans &amp; tools",
          "Practice"
        ] do
      assert html =~ label
    end

    assert html =~ "Questionnaire"
    assert html =~ "Public page"
    assert html =~ "Earnings"
    refute html =~ "Back to app"
    assert has_element?(view, "#nav-consumer-site", "Consumer site")
    assert has_element?(view, "#nav-account", "Account")

    assert has_element?(view, ~s(#nav_bar_nutritionist a[aria-current="page"]), "Clients")
    refute has_element?(view, ~s(#nav_bar_nutritionist a[aria-current="page"]), "Today")
    assert has_element?(view, ~s(#nav_bar_nutritionist a[href="/nutritionist/research/notes"]))
    # Nothing folds away.
    refute has_element?(view, "#nav_bar_nutritionist details")

    # Sub-pages sit under their page: Invitations under Clients, Availability under Schedule.
    assert Enum.map(NutritionistNav.items(), & &1.href) |> Enum.take(5) == [
             "/nutritionist",
             "/nutritionist/appointments",
             "/nutritionist/availability",
             "/nutritionist/clients",
             "/nutritionist/invitations"
           ]
  end

  test "a sub-page is marked current under its page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/research/notes")
    assert has_element?(view, ~s(#nav_bar_nutritionist a[aria-current="page"]), "My notes")
    assert has_element?(view, "nav[aria-label=Breadcrumb]", "Research")
  end

  test "the phone has a bottom tab bar with More", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist")

    for label <- ["Today", "Schedule", "Clients", "Messages", "More"] do
      assert has_element?(view, "#nutritionist_tabbar", label)
    end

    assert has_element?(view, ~s(#nutritionist_tabbar a[aria-current="page"]), "Today")
  end

  test "the phone top bar names the section and has an accessible menu button", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/appointments")

    assert has_element?(
             view,
             ~s(#nutritionist_menu_button[aria-label="Open menu"][aria-expanded="false"][aria-controls="nav_bar_nutritionist"])
           )

    assert has_element?(view, "header", "Schedule")
  end

  test "the active entry follows live navigation", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist")
    assert has_element?(view, ~s(#nav_bar_nutritionist a[aria-current="page"]), "Today")

    {:ok, view, _html} =
      view
      |> element(~s(#nav_bar_nutritionist a[href="/nutritionist/analytics"]))
      |> render_click()
      |> follow_redirect(conn)

    assert has_element?(view, ~s(#nav_bar_nutritionist a[aria-current="page"]), "Earnings")
  end

  test "the client file shows Clients › name", %{conn: conn, nutritionist: nutritionist} do
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    {:ok, _} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client.id,
        full_name: "Maria K"
      })

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")

    assert has_element?(view, ~s(nav[aria-label="Breadcrumb"] a[href="/nutritionist/clients"]))
    assert has_element?(view, ~s(nav[aria-label="Breadcrumb"] [aria-current="page"]))
  end

  test "the old condition pages redirect to Research", %{conn: conn} do
    assert conn |> get("/nutritionist/conditions") |> redirected_to(301) ==
             "/nutritionist/research"

    assert conn |> get("/nutritionist/conditions/42") |> redirected_to(301) ==
             "/nutritionist/research/42"

    assert conn |> get("/nutritionist/conditions/42/food/3") |> redirected_to(301) ==
             "/nutritionist/research/42"
  end
end
