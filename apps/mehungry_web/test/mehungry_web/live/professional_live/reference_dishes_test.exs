defmodule MehungryWeb.ProfessionalLive.ReferenceDishesTest do
  @moduledoc "Worklist 6-B: the admin page for the Greek dish catalogue."
  use MehungryWeb.ConnCase
  use Oban.Testing, repo: Mehungry.Repo

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.AI.Bot
  alias Mehungry.Food.ReferenceDishes
  alias Mehungry.ObanWorkers.ReferenceDishWorker

  @admin_email Application.compile_env(:mehungry, :admin_email)

  setup %{conn: conn} do
    admin = user_fixture(%{email: @admin_email})
    bot = user_fixture()

    {:ok, _} =
      Bot.create_bot_config(%{theme: "Greek", month: 12, year: 2026, bot_user_id: bot.id})

    %{conn: log_in_user(conn, admin), bot: bot}
  end

  test "lists every dish by group with its reference", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/professional/reference-dishes")

    assert html =~ "Greek dish catalogue"
    assert has_element?(view, "#group-low_fodmap")
    dish = hd(ReferenceDishes.dishes())
    assert has_element?(view, "#dish-#{dish["key"]} a[href='#{dish["url"]}']")
    assert has_element?(view, "#generate-missing", "(#{length(ReferenceDishes.dishes())})")
  end

  test "Generate starts one dish as the chosen bot account", %{conn: conn, bot: bot} do
    {:ok, view, _html} = live(conn, ~p"/professional/reference-dishes")
    key = hd(ReferenceDishes.dishes())["key"]

    view |> element("#dish-#{key} button", "Generate") |> render_click()

    assert_enqueued(worker: ReferenceDishWorker, args: %{dish_key: key, owner_id: bot.id})
    assert render(view) =~ "Generating…"
  end

  test "a generated dish is reviewed beside its reference and approved", %{conn: conn, bot: bot} do
    key = hd(ReferenceDishes.dishes())["key"]
    {:ok, _} = ReferenceDishes.generate(key, bot.id)
    recipe = recipe_fixture(bot, %{title: "Lentil soup", private: true})

    {:ok, _} =
      ReferenceDishes.mark_generated(
        key,
        recipe.id,
        %{title: "Φακές", ingredients: ["500 gr φακές"]},
        []
      )

    {:ok, view, _html} = live(conn, ~p"/professional/reference-dishes")
    view |> element("#dish-#{key} button", "Review") |> render_click()

    assert has_element?(view, "#review-#{key}", "500 gr φακές")
    assert has_element?(view, "#review-#{key}", "Lentil soup")

    view |> element("#review-#{key} button", "Approve") |> render_click()
    assert ReferenceDishes.get_row(key).status == "approved"
    refute Mehungry.Repo.get!(Mehungry.Food.Recipe, recipe.id).private
  end

  describe "ingredient warnings and the editor" do
    @key "sardeles-sti-schara-me-gkremolata"

    setup %{bot: bot} do
      {:ok, _} = ReferenceDishes.generate(@key, bot.id)
      sandwich = ingredient_fixture(%{name: "Sardine sandwich"})
      mu = measurement_unit_fixture()

      recipe =
        recipe_fixture(bot, %{
          title: "Grilled sardines",
          private: true,
          source: "reference_dish",
          recipe_ingredients: [
            %{ingredient_id: sandwich.id, measurement_unit_id: mu.id, quantity: 500}
          ]
        })

      {:ok, _} =
        ReferenceDishes.mark_generated(
          @key,
          recipe.id,
          %{title: "Σαρδέλες στη σχάρα", ingredients: ["500 γρ. σαρδέλες"]},
          []
        )

      %{recipe: recipe}
    end

    test "the catalogue badges the dish and the review marks the line", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/professional/reference-dishes")

      assert has_element?(view, "#dish-#{@key}", "1 ingredient warning")
      view |> element("#dish-#{@key} button", "Review") |> render_click()
      assert has_element?(view, "#review-#{@key}", "fresh sardines")
      assert has_element?(view, "#review-#{@key} a", "Edit ingredients")
    end

    test "the editor shows the reference beside our recipe and saves the fix", %{
      conn: conn,
      recipe: recipe,
      bot: bot
    } do
      {:ok, view, _html} = live(conn, ~p"/professional/reference-dishes/#{@key}/edit")

      assert has_element?(view, "#reference-panel", "500 γρ. σαρδέλες")
      assert has_element?(view, "#saved-panel", "fresh sardines")

      view
      |> form("#create-recipe-form", %{
        recipe: %{recipe_ingredients: %{"0" => %{quantity: 450}}}
      })
      |> render_submit()

      saved =
        Mehungry.Repo.preload(
          Mehungry.Repo.get!(Mehungry.Food.Recipe, recipe.id),
          :recipe_ingredients
        )

      assert [%{quantity: 450.0}] = saved.recipe_ingredients
      # The edit keeps the owner, visibility and source the form doesn't submit.
      assert saved.user_id == bot.id
      assert saved.private
      assert saved.source == "reference_dish"
      assert render(view) =~ "Saved."
    end

    test "a dish without a recipe sends the editor back to the catalogue", %{conn: conn} do
      key = Enum.find(ReferenceDishes.dishes(), &(&1["key"] != @key))["key"]

      assert {:error, {:live_redirect, %{to: "/professional/reference-dishes"}}} =
               live(conn, ~p"/professional/reference-dishes/#{key}/edit")
    end
  end
end
