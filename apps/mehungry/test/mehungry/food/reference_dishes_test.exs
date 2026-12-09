defmodule Mehungry.Food.ReferenceDishesTest do
  @moduledoc "Worklist 6-B: the Greek dish catalogue built from reference recipes."
  use Mehungry.DataCase
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Food.{Recipe, ReferenceDishes, ReferenceDishRecipe}
  alias Mehungry.ObanWorkers.ReferenceDishWorker

  @page """
  <html><head><script type="application/ld+json">
  {"@context":"https://schema.org","@type":"Recipe","name":"Κοτόπουλο λεμονάτο",
   "recipeIngredient":["1 κοτόπουλο","1 κρεμμύδι","2 λεμόνια"],
   "recipeInstructions":["Ψήνουμε."]}
  </script></head><body></body></html>
  """

  setup do
    Application.put_env(:mehungry, :recipe_url_http_adapter, fn _url, _headers, _opts ->
      {:ok, %HTTPoison.Response{status_code: 200, body: @page}}
    end)

    on_exit(fn ->
      Application.delete_env(:mehungry, :recipe_url_http_adapter)
      Application.delete_env(:mehungry, :reference_dish_writer)
    end)

    owner = user_fixture()
    mu = measurement_unit_fixture()
    chicken = ingredient_fixture(%{name: "Chicken, whole, raw"})
    onion = ingredient_fixture(%{name: "Onions, raw"})
    %{owner: owner, mu: mu, chicken: chicken, onion: onion}
  end

  # What RecipeAgent's import mode hands back, for these ingredients.
  defp attrs(title, ingredients, mu) do
    %{
      "title" => title,
      "description" => "Lemon chicken.",
      "servings" => 4,
      "difficulty" => 1,
      "cooking_time_lower_limit" => 60,
      "preperation_time_lower_limit" => 10,
      "steps" => [%{"description" => "Roast until golden.", "index" => 1}],
      "recipe_ingredients" =>
        Enum.map(
          ingredients,
          &%{"ingredient_id" => &1.id, "measurement_unit_id" => mu.id, "quantity" => 100}
        )
    }
  end

  defp key_in(group), do: Enum.find(ReferenceDishes.dishes(), &(&1["group"] == group))["key"]

  describe "the list" do
    test "every dish has a unique key, a known group and a reference on argiro or gastronomos" do
      dishes = ReferenceDishes.dishes()
      keys = Enum.map(dishes, & &1["key"])

      assert length(keys) == length(Enum.uniq(keys))
      assert Enum.all?(dishes, &(&1["group"] in ReferenceDishes.groups()))
      assert Enum.all?(dishes, &(&1["url"] =~ ~r{^https://www\.(argiro|gastronomos)\.gr/}))
      assert Enum.all?(dishes, &(is_binary(&1["name"]) and &1["name"] != ""))

      by_group = Enum.frequencies_by(dishes, & &1["group"])
      assert by_group["low_fodmap"] in 20..30
      assert by_group["sweet_potato"] == 5
    end
  end

  describe "check_issues/3" do
    test "a low-FODMAP dish is flagged for an excluded ingredient and for its title", ctx do
      assert ReferenceDishes.check_issues("low_fodmap", "Lemon chicken", [ctx.chicken.id]) == []

      assert ReferenceDishes.check_issues("low_fodmap", "Lemon chicken", [
               ctx.chicken.id,
               ctx.onion.id
             ]) ==
               ["Onions, raw"]

      assert ["Title: Garlic chicken"] =
               ReferenceDishes.check_issues("low_fodmap", "Garlic chicken", [ctx.chicken.id])
    end

    test "other groups are not checked", ctx do
      assert ReferenceDishes.check_issues("everyday", "Garlic chicken", [ctx.onion.id]) == []
    end
  end

  describe "generating" do
    test "generate/2 tracks the dish and queues one job", ctx do
      key = key_in("everyday")

      assert {:ok, %ReferenceDishRecipe{status: "generating"}} =
               ReferenceDishes.generate(key, ctx.owner.id)

      assert_enqueued(worker: ReferenceDishWorker, args: %{dish_key: key, owner_id: ctx.owner.id})
      assert {:error, :unknown_dish} = ReferenceDishes.generate("no-such-dish", ctx.owner.id)
    end

    test "the worker saves a private recipe linked to its reference", ctx do
      key = key_in("everyday")
      dish = ReferenceDishes.get_dish(key)
      {:ok, _} = ReferenceDishes.generate(key, ctx.owner.id)

      Application.put_env(:mehungry, :reference_dish_writer, fn _title, opts ->
        source = opts[:import_source]
        assert source.mode == :structured
        assert source.adaptation == nil
        {:ok, attrs("Lemony chicken with onion", [ctx.chicken, ctx.onion], ctx.mu), []}
      end)

      assert :ok = perform_job(ReferenceDishWorker, %{dish_key: key, owner_id: ctx.owner.id})

      row = ReferenceDishes.get_row(key)
      assert row.status == "pending_review"
      assert row.source_title == "Κοτόπουλο λεμονάτο"
      assert row.source_ingredients == ["1 κοτόπουλο", "1 κρεμμύδι", "2 λεμόνια"]
      assert row.check_issues == []

      recipe = Repo.get!(Recipe, row.recipe_id)
      assert recipe.private
      assert recipe.user_id == ctx.owner.id
      assert recipe.source == "reference_dish"
      assert recipe.original_url == dish["url"]
      assert recipe.cousine == "Greek"
    end

    test "a low-FODMAP dish gets the swaps and is retried while it holds an excluded food", ctx do
      key = key_in("low_fodmap")
      {:ok, _} = ReferenceDishes.generate(key, ctx.owner.id)
      test_pid = self()

      Application.put_env(:mehungry, :reference_dish_writer, fn _title, opts ->
        adaptation = opts[:import_source].adaptation
        send(test_pid, {:adaptation, adaptation})

        if adaptation =~ "The last attempt still used",
          do: {:ok, attrs("Lemon chicken", [ctx.chicken], ctx.mu), []},
          else: {:ok, attrs("Lemon chicken", [ctx.chicken, ctx.onion], ctx.mu), []}
      end)

      assert :ok = perform_job(ReferenceDishWorker, %{dish_key: key, owner_id: ctx.owner.id})

      assert_received {:adaptation, first}
      assert first =~ "Leave out onion, garlic"
      assert_received {:adaptation, second}
      assert second =~ "The last attempt still used: Onions, raw"

      assert %{status: "pending_review", check_issues: []} = ReferenceDishes.get_row(key)
    end

    test "what is still wrong after the last run is kept for the review", ctx do
      key = key_in("low_fodmap")
      {:ok, _} = ReferenceDishes.generate(key, ctx.owner.id)

      Application.put_env(:mehungry, :reference_dish_writer, fn _title, _opts ->
        {:ok, attrs("Lemon chicken #{System.unique_integer([:positive])}", [ctx.onion], ctx.mu),
         []}
      end)

      assert :ok = perform_job(ReferenceDishWorker, %{dish_key: key, owner_id: ctx.owner.id})

      assert %{status: "pending_review", check_issues: ["Onions, raw"]} =
               ReferenceDishes.get_row(key)
    end

    test "a page without a structured recipe fails the dish", ctx do
      Application.put_env(:mehungry, :recipe_url_http_adapter, fn _url, _headers, _opts ->
        {:ok, %HTTPoison.Response{status_code: 200, body: "<html><body>Just text</body></html>"}}
      end)

      key = key_in("everyday")
      {:ok, _} = ReferenceDishes.generate(key, ctx.owner.id)

      assert {:error, _} =
               perform_job(ReferenceDishWorker, %{dish_key: key, owner_id: ctx.owner.id})

      assert %{status: "failed", error: "The reference page has no structured recipe"} =
               ReferenceDishes.get_row(key)
    end
  end

  describe "review" do
    setup ctx do
      key = key_in("sweet_potato")
      {:ok, _} = ReferenceDishes.generate(key, ctx.owner.id)

      Application.put_env(:mehungry, :reference_dish_writer, fn _title, _opts ->
        {:ok,
         attrs("Sweet potatoes #{System.unique_integer([:positive])}", [ctx.chicken], ctx.mu), []}
      end)

      :ok = perform_job(ReferenceDishWorker, %{dish_key: key, owner_id: ctx.owner.id})
      %{key: key, reviewer: user_fixture()}
    end

    test "approving makes the recipe public, rejecting hides it again", ctx do
      assert {:ok, %{status: "approved"}} = ReferenceDishes.approve(ctx.key, ctx.reviewer.id)
      row = ReferenceDishes.get_row(ctx.key)
      refute Repo.get!(Recipe, row.recipe_id).private
      assert row.reviewed_by_id == ctx.reviewer.id

      assert {:ok, %{status: "rejected"}} = ReferenceDishes.reject(ctx.key, ctx.reviewer.id)
      assert Repo.get!(Recipe, row.recipe_id).private
    end

    test "an approved dish can't be regenerated", ctx do
      {:ok, _} = ReferenceDishes.approve(ctx.key, ctx.reviewer.id)
      assert {:error, :approved} = ReferenceDishes.generate(ctx.key, ctx.owner.id)
    end

    test "regenerating replaces the recipe waiting for review", ctx do
      old_id = ReferenceDishes.get_row(ctx.key).recipe_id
      {:ok, _} = ReferenceDishes.generate(ctx.key, ctx.owner.id)
      :ok = perform_job(ReferenceDishWorker, %{dish_key: ctx.key, owner_id: ctx.owner.id})

      new_id = ReferenceDishes.get_row(ctx.key).recipe_id
      assert new_id != old_id
      refute Repo.get(Recipe, old_id)
    end
  end
end
