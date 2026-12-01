defmodule MehungryWeb.RecipeBrowserNutrientFilterTest do
  @moduledoc """
  The crawlable nutrient-claim filter surface (`/search/nutrient/:slug`) on the
  recipe browser — see `docs/implementation/food/nutrient_badges.md`.
  """
  use MehungryWeb.ConnCase

  import Mehungry.FoodFixtures
  import Mehungry.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Mehungry.Repo

  # A public recipe carrying a persisted high-iron badge (badges are normally
  # written async by RecipePutNutrientsWorker; set directly here).
  defp high_iron_recipe(title) do
    user = user_fixture()

    recipe =
      recipe_fixture(user, %{title: title, image_url: "https://img/#{System.unique_integer()}.jpg"})

    recipe
    |> Ecto.Changeset.change(%{
      badges: [%{"nutrient" => "Iron", "level" => "high", "percent_nrv" => 47}]
    })
    |> Repo.update!()
  end

  test "GET /search/nutrient/iron lists high-iron recipes with a neutral title", %{conn: conn} do
    recipe = high_iron_recipe("Iron Skillet Lentils")

    {:ok, view, html} = live(conn, ~p"/search/nutrient/iron")

    assert html =~ recipe.title
    assert page_title(view) =~ "High-Iron Recipes"
  end

  test "the chip rail renders crawlable nutrient links", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/browse")

    assert html =~ "/search/nutrient/iron"
    assert html =~ "/search/nutrient/calcium"
    assert html =~ "/search/nutrient/vitamin-c"
  end

  test "an unknown nutrient slug falls back to the default feed", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/search/nutrient/unobtainium")

    assert page_title(view) =~ "Browse Recipes"
  end

  describe "the Greek browse page" do
    test "has a Greek title, search placeholder and grammatical claim chips", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/el/browse")

      assert page_title(view) =~ "Περιήγηση Συνταγών"
      assert html =~ "π.χ. τραγανό μπρόκολο…"
      # Accusative after "σε" — not the nominative display name "Σίδηρος".
      assert html =~ "Υψηλή σε σίδηρο"
      refute html =~ "Υψηλή σε Σίδηρος"
    end

    test "keeps the locale prefix on chip and recipe links", %{conn: conn} do
      recipe = high_iron_recipe("Φακές")

      {:ok, _view, html} = live(conn, ~p"/el/browse")

      assert html =~ ~s(href="/el/search/nutrient/iron")
      assert html =~ ~s(href="/el/browse/#{recipe.id}")
      refute html =~ ~s(href="/browse/#{recipe.id}")
    end

    test "the nutrient page title is Greek", %{conn: conn} do
      high_iron_recipe("Φακές με σπανάκι")

      {:ok, view, _html} = live(conn, ~p"/el/search/nutrient/iron")

      assert page_title(view) =~ "Συνταγές πλούσιες σε σίδηρο"
    end
  end

  describe "a recipe without a servings count" do
    test "shows no per-serving claims on its card", %{conn: conn} do
      recipe =
        "Whole Pot Stock"
        |> high_iron_recipe()
        |> Ecto.Changeset.change(%{servings: nil})
        |> Repo.update!()

      with_servings = high_iron_recipe("Iron Bowl")

      {:ok, view, _html} = live(conn, ~p"/browse")

      assert has_element?(view, "a[href$='/browse/#{with_servings.id}']", "High in Iron")
      assert has_element?(view, "a[href$='/browse/#{recipe.id}']", "Whole Pot Stock")
      refute has_element?(view, "a[href$='/browse/#{recipe.id}']", "High in Iron")
    end
  end
end
