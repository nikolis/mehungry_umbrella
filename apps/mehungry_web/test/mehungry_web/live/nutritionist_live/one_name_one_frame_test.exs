defmodule MehungryWeb.NutritionistLive.OneNameOneFrameTest do
  @moduledoc """
  Worklist 7-G: every workspace page has one name — its nav label, its H1 and
  its `<title>` match — and one left-aligned frame (no centred `mx-auto`); the
  Templates page uses the workspace header and its empty state offers both
  actions; the client file's tab is "Plan".
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    %{conn: log_in_user(conn, pro), pro: pro}
  end

  @pages [
    {"/nutritionist", "Today"},
    {"/nutritionist/appointments", "Schedule"},
    {"/nutritionist/availability", "Availability"},
    {"/nutritionist/clients", "Clients"},
    {"/nutritionist/invitations", "Invitations"},
    {"/nutritionist/messages", "Messages"},
    {"/nutritionist/research", "Research"},
    {"/nutritionist/research/notes", "My notes"},
    {"/nutritionist/blueprints", "Templates"},
    {"/nutritionist/exchange-lists", "Exchange lists"},
    {"/nutritionist/onboarding-questions", "Questionnaire"},
    {"/nutritionist/profile", "Public page"},
    {"/nutritionist/articles", "Articles"},
    {"/nutritionist/payments", "Services &amp; payments"},
    {"/nutritionist/analytics", "Earnings"}
  ]

  test "nav label = H1 = title, in one left-aligned frame", %{conn: conn} do
    for {path, name} <- @pages do
      {:ok, view, html} = live(conn, path)

      assert html =~ "<title>#{name} | M3Hungry</title>", "title on #{path}"

      assert view |> element("main h1") |> render() =~ name, "H1 on #{path}"

      assert has_element?(view, ~s(#nav_bar_nutritionist a[aria-current="page"]), unescape(name)),
             "nav on #{path}"

      refute view |> element("main") |> render() =~ ~r/class="max-w-\w+ mx-auto/,
             "centred frame on #{path}"
    end
  end

  test "Templates: the workspace header, and both actions in the empty state", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/nutritionist/blueprints")

    # The workspace page header, not the consumer skin's "container … py-8".
    assert has_element?(view, "main h1.font-bold", "Templates")
    refute has_element?(view, "main .container")
    empty = view |> element("#templates-empty") |> render()
    assert empty =~ "+ Starter diet patterns"
    assert empty =~ "+ New template"
  end

  test "the client file's tab is Plan", %{conn: conn, pro: pro} do
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}")
    html = render(view)
    assert html =~ ~r/>\s*Plan\s*</
    refute html =~ ~r/>\s*Planning\s*</
  end

  defp unescape(name), do: String.replace(name, "&amp;", "&")
end
