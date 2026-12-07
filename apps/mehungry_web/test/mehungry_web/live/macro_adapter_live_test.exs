defmodule MehungryWeb.MacroAdapterLiveTest do
  @moduledoc "The recipe page's \"Adapt to my macros\" panel (`MehungryWeb.MacroAdapterComponent`)."
  use MehungryWeb.ConnCase

  import Mehungry.{AccountsFixtures, FoodFixtures}
  import Phoenix.LiveViewTest

  alias Mehungry.{Accounts, Repo}
  alias Mehungry.Food.Recipe

  defp onboarded(user) do
    profile = Accounts.get_user_profile_by_user_id(user.id)
    {:ok, _} = Accounts.update_user_profile(profile, %{onboarding_level: 1})
    user
  end

  @target %{"kcal" => "500", "protein_pct" => "45", "carbs_pct" => "30", "fat_pct" => "25"}

  setup %{conn: conn} do
    author = onboarded(user_fixture())
    viewer = onboarded(user_fixture())
    {recipe, ids} = macro_recipe_fixture(author)
    %{conn: log_in_user(conn, viewer), viewer: viewer, recipe: recipe, ids: ids}
  end

  defp panel, do: "[id$='-macro-adapter']"

  test "previews the adapted recipe and saves a private copy", %{
    conn: conn,
    viewer: viewer,
    recipe: recipe
  } do
    {:ok, view, _html} = live(conn, "/browse/#{recipe.id}")

    view |> element("#{panel()} button", "Adapt to my macros") |> render_click()
    html = view |> form("#{panel()} form", target: @target) |> render_submit()

    assert html =~ "On target" or html =~ "Close to target"
    assert has_element?(view, "[id$='-macro-adapter-result']")

    view |> element("#{panel()} button", "Save as my copy") |> render_click()
    {path, _flash} = assert_redirect(view)

    copy = Repo.get_by!(Recipe, adapted_from_recipe_id: recipe.id)
    assert copy.user_id == viewer.id
    assert copy.private
    assert path =~ "/profile/show_recipe/#{copy.id}"
  end

  test "flags a split that does not add up to 100", %{conn: conn, recipe: recipe} do
    {:ok, view, _html} = live(conn, "/browse/#{recipe.id}")
    view |> element("#{panel()} button", "Adapt to my macros") |> render_click()

    html =
      view |> form("#{panel()} form", target: %{@target | "fat_pct" => "60"}) |> render_submit()

    assert html =~ "it must add up to 100%"
    assert html =~ "a split that adds up to 100%"
  end
end
