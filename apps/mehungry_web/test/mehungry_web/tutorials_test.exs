defmodule MehungryWeb.TutorialsTest do
  @moduledoc """
  The video tutorials and where they are linked from: a workspace page's
  "Watch how" link, the sidebar's "Tutorials" link, the public feature list and
  the `tutorials` product fact.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.Subscriptions
  alias MehungryWeb.{ProductFacts, Tutorials}

  describe "for_path/2" do
    test "a page gets its own tutorials; a page without one gets none" do
      assert [%{key: :today}] = Tutorials.for_path("/nutritionist")
      assert [%{key: :availability}] = Tutorials.for_path("/nutritionist/availability")
      assert [%{key: :print_plan}] = Tutorials.for_path("/nutritionist/clients/7/plan/print")

      assert [:history | _] = keys("/nutritionist/clients/7")
      assert :ai_draft in keys("/nutritionist/clients/7/plan/2026-12-21")
      assert :ai_draft in keys("/nutritionist/clients/7/calendar")
      assert keys("/nutritionist/research/12") == [:evidence, :saved_papers, :notes]
      assert keys("/nutritionist/research/papers/3") == [:saved_papers]

      assert Tutorials.for_path("/nutritionist/blueprints") == []
      assert Tutorials.for_path("/nutritionist/research/extension") == []
      assert Tutorials.for_path(nil) == []
    end

    test "titles follow the language; every link plays inside the playlist" do
      assert [%{title: "Start your day on Today"}] = Tutorials.for_path("/nutritionist", "en")
      assert [%{title: el}] = Tutorials.for_path("/nutritionist", "el")
      assert el =~ "Σήμερα"

      for t <- Tutorials.all() do
        assert t.url =~ "https://www.youtube.com/watch?v="
        assert t.url =~ "&list="
      end
    end

    test "the Google Calendar tutorial follows its switch" do
      before = Application.get_env(:mehungry, :google_calendar_sync)
      on_exit(fn -> Application.put_env(:mehungry, :google_calendar_sync, before) end)

      Application.put_env(:mehungry, :google_calendar_sync, true)
      assert :google_calendar in keys("/nutritionist/appointments")
      assert Tutorials.count() == 29

      Application.put_env(:mehungry, :google_calendar_sync, :owner_only)
      refute :google_calendar in keys("/nutritionist/appointments")
      assert Tutorials.count() == 28
    end
  end

  describe "in the workspace" do
    setup %{conn: conn} do
      nutritionist = user_fixture()

      {:ok, _} =
        Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

      %{conn: log_in_user(conn, nutritionist)}
    end

    test "a page with one tutorial links straight to it; the sidebar links the series",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/availability")

      [%{url: url}] = Tutorials.for_path("/nutritionist/availability")
      assert has_element?(view, ~s(#watch-how a[href="#{url}"][target="_blank"]), "Watch how")

      assert has_element?(
               view,
               ~s(#nav-tutorials[href="#{Tutorials.playlist_url()}"]),
               "Tutorials"
             )
    end

    test "a page with several lists them; a page with none shows no link", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients")
      assert has_element?(view, "#watch-how details summary", "Watch how")
      assert has_element?(view, "#watch-how details a", "Invite a client")

      {:ok, view, _html} = live(conn, ~p"/nutritionist/blueprints")
      refute has_element?(view, "#watch-how")
    end
  end

  describe "on the public pages" do
    test "feature groups link their tutorial, and the list links the series", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/en/for-nutritionists")

      %{url: url} = Tutorials.for_feature_group("records")
      assert has_element?(view, ~s(#features-records a[href="#{url}"]), "See it in action")
      assert has_element?(view, ~s(#features-tutorials[href="#{Tutorials.playlist_url()}"]))
      refute has_element?(view, "#features iframe")

      assert Tutorials.for_feature_group("privacy") == nil
    end

    test "the Greek page says the video is in English", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/el/for-nutritionists")
      assert has_element?(view, "#features-records a", "(βίντεο στα Αγγλικά)")
    end

    test "the product facts state the tutorials, in English, with the playlist" do
      fact = Enum.find(ProductFacts.facts("en"), &(&1.id == "tutorials"))

      assert fact.answer =~ Tutorials.playlist_url()
      assert fact.answer =~ "in English"
      assert ProductFacts.llms_txt() =~ "Are there video tutorials for M3Hungry?"
    end
  end

  defp keys(path), do: path |> Tutorials.for_path() |> Enum.map(& &1.key)
end
