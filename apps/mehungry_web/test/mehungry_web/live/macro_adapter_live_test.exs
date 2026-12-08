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

    html =
      view
      |> form("#{panel()} form[id$='-macro-adapter-form']", target: @target)
      |> render_submit()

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
      view
      |> form("#{panel()} form[id$='-macro-adapter-form']",
        target: %{@target | "fat_pct" => "60"}
      )
      |> render_submit()

    assert html =~ "it must add up to 100%"
    assert html =~ "a split that adds up to 100%"
  end

  test "an edited amount recalculates live, stays locked and is what gets saved", %{
    conn: conn,
    viewer: viewer,
    recipe: recipe,
    ids: ids
  } do
    chicken_ri =
      Repo.get_by!(Mehungry.Food.RecipeIngredient,
        recipe_id: recipe.id,
        ingredient_id: ids.chicken
      ).id

    {:ok, view, _html} = live(conn, "/browse/#{recipe.id}")
    view |> element("#{panel()} button", "Adapt to my macros") |> render_click()
    target_form = "#{panel()} form[id$='-macro-adapter-form']"
    view |> form(target_form, target: @target) |> render_submit()

    table = fn -> view |> element("[id$='-macro-adapter-result'] table") |> render() end
    before = table.()

    view
    |> form("#{panel()} form[id$='-macro-adapter-quantities']", qty: %{"#{chicken_ri}" => "90"})
    |> render_change(%{"_target" => ["qty", "#{chicken_ri}"]})

    refute table.() == before
    assert has_element?(view, "[id$='-row-#{chicken_ri}'] button[aria-pressed='true']")
    assert has_element?(view, "#{panel()}", "Locked amounts stay as they are")

    # Adapting again keeps the typed amount.
    view |> form(target_form, target: @target) |> render_submit()
    assert has_element?(view, "[id$='-qty-#{chicken_ri}'][value='90']")

    view |> element("#{panel()} button", "Save as my copy") |> render_click()
    copy = Repo.get_by!(Recipe, adapted_from_recipe_id: recipe.id, user_id: viewer.id)

    assert Repo.get_by!(Mehungry.Food.RecipeIngredient,
             recipe_id: copy.id,
             ingredient_id: ids.chicken
           ).quantity ==
             90.0
  end

  test "unlock all forgets the locks and adapts again", %{conn: conn, recipe: recipe, ids: ids} do
    chicken_ri =
      Repo.get_by!(Mehungry.Food.RecipeIngredient,
        recipe_id: recipe.id,
        ingredient_id: ids.chicken
      ).id

    {:ok, view, _html} = live(conn, "/browse/#{recipe.id}")
    view |> element("#{panel()} button", "Adapt to my macros") |> render_click()
    view |> form("#{panel()} form[id$='-macro-adapter-form']", target: @target) |> render_submit()

    view
    |> element("[id$='-row-#{chicken_ri}'] button[phx-click='toggle_lock']")
    |> render_click()

    assert has_element?(view, "[id$='-row-#{chicken_ri}'] button[aria-pressed='true']")

    view |> element("#{panel()} button", "Unlock all") |> render_click()
    refute has_element?(view, "#{panel()} button[aria-pressed='true']")
  end
end
