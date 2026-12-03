defmodule Mehungry.Food.RecipeQualityTest do
  # Swaps the judge stub and the on-save switch through app config — not async.
  use Mehungry.DataCase, async: false
  use Oban.Testing, repo: Mehungry.Repo

  import Ecto.Query
  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Food
  alias Mehungry.Food.{Recipe, RecipeQuality}
  alias Mehungry.Notifications.Notification
  alias Mehungry.ObanWorkers.RecipeQualityCheckWorker
  alias Mehungry.RecipeImageWorker
  alias Mehungry.Repo

  @steps [
    %{index: 1, description: "Chop the tomatoes and the cucumber into bite-sized pieces."},
    %{index: 2, description: "Toss with olive oil, salt and oregano, then serve."}
  ]

  setup do
    Application.put_env(:mehungry, :recipe_quality_on_save, true)

    on_exit(fn ->
      Application.put_env(:mehungry, :recipe_quality_on_save, false)
      Application.delete_env(:mehungry, :recipe_quality_judge_stub)
    end)

    %{user: user_fixture(), gram: measurement_unit_fixture()}
  end

  defp stub(fun), do: Application.put_env(:mehungry, :recipe_quality_judge_stub, fun)

  defp rows(gram, quantities) do
    Enum.map(quantities, fn quantity ->
      %{ingredient_id: ingredient_fixture().id, measurement_unit_id: gram.id, quantity: quantity}
    end)
  end

  # A real recipe: two ingredients, 400 g for 2 servings, proper steps, no image.
  defp good_recipe(ctx, attrs \\ %{}) do
    recipe_fixture(
      ctx.user,
      Map.merge(
        %{
          servings: 2,
          image_url: nil,
          steps: @steps,
          recipe_ingredients: rows(ctx.gram, [300, 100])
        },
        attrs
      )
    )
  end

  # Recipe 256: one ingredient at 1 gram, one four-word step.
  defp junk_recipe(ctx, attrs \\ %{}) do
    recipe_fixture(
      ctx.user,
      Map.merge(
        %{
          servings: 4,
          image_url: nil,
          steps: [%{index: 1, description: "Chop tomatoes into slices"}],
          recipe_ingredients: rows(ctx.gram, [1])
        },
        attrs
      )
    )
  end

  defp reload(recipe), do: Repo.get!(Recipe, recipe.id)

  # With the associations `Food.update_recipe/2` needs loaded.
  defp fresh(recipe), do: Food.get_recipe!(recipe.id)

  defp judge(recipe),
    do:
      perform_job(RecipeQualityCheckWorker, %{"recipe_id" => recipe.id, "keep_private" => false})

  describe "rules" do
    test "a real recipe passes", ctx do
      assert RecipeQuality.rule_reasons(RecipeQuality.load(good_recipe(ctx).id)) == []
    end

    test "each rule fails on its own", ctx do
      one = good_recipe(ctx, %{recipe_ingredients: rows(ctx.gram, [400])})
      assert RecipeQuality.rule_reasons(RecipeQuality.load(one.id)) == ["too_few_ingredients"]

      tiny = good_recipe(ctx, %{recipe_ingredients: rows(ctx.gram, [5, 5])})
      assert RecipeQuality.rule_reasons(RecipeQuality.load(tiny.id)) == ["too_little_food"]

      terse = good_recipe(ctx, %{steps: [%{index: 1, description: "Mix."}]})
      assert RecipeQuality.rule_reasons(RecipeQuality.load(terse.id)) == ["no_real_steps"]
    end

    test "weight is not judged when a row's weight cannot be resolved" do
      # A legacy row whose unit has no portion on the ingredient: 0 g would be a
      # wrong answer, so the weight rule is skipped.
      row = fn id, unit_id ->
        %Mehungry.Food.RecipeIngredient{
          ingredient_id: id,
          measurement_unit_id: unit_id,
          quantity: 1.0,
          ingredient: %Mehungry.Food.Ingredient{id: id, ingredient_portions: []}
        }
      end

      steps = Enum.map(@steps, &struct(Mehungry.Food.Step, &1))
      recipe = %Recipe{servings: 2, steps: steps, recipe_ingredients: [row.(1, 10), row.(2, 99)]}

      assert RecipeQuality.rule_reasons(recipe, MapSet.new([10])) == []

      grams_only = %{recipe | recipe_ingredients: [row.(1, 10), row.(2, 10)]}
      assert RecipeQuality.rule_reasons(grams_only, MapSet.new([10])) == ["too_little_food"]
    end
  end

  describe "saving" do
    test "a non-recipe is saved private, marked failed, and gets no image or AI call", ctx do
      recipe = junk_recipe(ctx)

      assert recipe.private == true
      assert recipe.quality_status == "failed"

      assert Enum.sort(recipe.quality_reasons) ==
               ~w(no_real_steps too_few_ingredients too_little_food)

      assert %{private: true, quality_status: "failed", quality_checked_at: %DateTime{}} =
               reload(recipe)

      refute_enqueued(worker: RecipeImageWorker, args: %{"recipe_id" => recipe.id})
      refute_enqueued(worker: RecipeQualityCheckWorker, args: %{"recipe_id" => recipe.id})
      refute Food.can_view_recipe?(reload(recipe), nil)
    end

    test "a real recipe stays public; its image waits for the judge", ctx do
      recipe = good_recipe(ctx)

      assert recipe.private != true
      assert recipe.quality_status == nil
      assert_enqueued(worker: RecipeQualityCheckWorker, args: %{"recipe_id" => recipe.id})
      refute_enqueued(worker: RecipeImageWorker, args: %{"recipe_id" => recipe.id})

      assert :ok = judge(recipe)

      assert %{quality_status: "passed", quality_checked_at: %DateTime{}} = reload(recipe)
      assert reload(recipe).private != true
      assert_enqueued(worker: RecipeImageWorker, args: %{"recipe_id" => recipe.id})
    end

    test "the judge can fail a recipe: private, noted, owner notified, no image", ctx do
      recipe = good_recipe(ctx)
      stub(fn [%{id: id}] -> {:ok, %{id => %{real: false, reason: "This is a test entry."}}} end)

      assert :ok = judge(recipe)

      assert %{
               private: true,
               quality_status: "failed",
               quality_reasons: ["ai_not_a_recipe"],
               quality_note: "This is a test entry."
             } = reload(recipe)

      refute_enqueued(worker: RecipeImageWorker, args: %{"recipe_id" => recipe.id})

      assert [%{subject_type: "recipe", data: %{"recipe_title" => _}}] =
               Repo.all(
                 from n in Notification,
                   where: n.recipient_id == ^ctx.user.id and n.type == "recipe_filter_failed"
               )
    end

    test "when the judge cannot be reached the recipe is let through and left unchecked", ctx do
      recipe = good_recipe(ctx)
      stub(fn _ -> {:error, :boom} end)

      assert {:error, :boom} =
               perform_job(RecipeQualityCheckWorker, %{"recipe_id" => recipe.id}, attempt: 3)

      assert %{quality_status: nil, quality_checked_at: nil} = reload(recipe)
      assert reload(recipe).private != true
      assert_enqueued(worker: RecipeImageWorker, args: %{"recipe_id" => recipe.id})
      assert recipe.id in RecipeQuality.pending_ids()
    end

    test "a failed recipe stays private until an edit passes the rules and the judge", ctx do
      recipe = junk_recipe(ctx)

      # Still junk, and the author asks for it to be public: stays private.
      {:ok, still} = Food.update_recipe(fresh(recipe), %{"title" => "Salad", "private" => false})
      assert %{private: true, quality_status: "failed"} = reload(still)

      fixed = %{steps: @steps, recipe_ingredients: rows(ctx.gram, [300, 100]), servings: 2}
      {:ok, held} = Food.update_recipe(fresh(recipe), fixed)

      assert held.quality_status == "rechecking"
      assert %{private: true, quality_status: "rechecking"} = reload(recipe)
      refute_enqueued(worker: RecipeImageWorker, args: %{"recipe_id" => recipe.id})

      assert :ok = judge(recipe)
      assert %{private: false, quality_status: "passed"} = reload(recipe)
      assert_enqueued(worker: RecipeImageWorker, args: %{"recipe_id" => recipe.id})
    end

    test "a passing recipe edited into a non-recipe goes private", ctx do
      recipe = good_recipe(ctx)
      assert :ok = judge(recipe)

      {:ok, updated} =
        Food.update_recipe(fresh(recipe), %{steps: [%{index: 1, description: "x"}]})

      assert updated.quality_status == "failed"
      assert %{private: true, quality_reasons: ["no_real_steps"]} = reload(recipe)
    end

    test "imports and approved recipes are exempt", ctx do
      imported = junk_recipe(ctx, %{source: "myplate"})
      assert imported.quality_status == nil
      assert imported.private != true
      assert_enqueued(worker: RecipeImageWorker, args: %{"recipe_id" => imported.id})

      junk = junk_recipe(ctx)
      assert {:ok, approved} = Food.approve_recipe_quality(junk.id)
      assert %{private: false, quality_status: "approved", quality_reasons: []} = approved
      assert_enqueued(worker: RecipeImageWorker, args: %{"recipe_id" => junk.id})

      {:ok, edited} = Food.update_recipe(fresh(junk), %{"description" => "still short"})
      assert edited.quality_status == "approved"
      assert reload(junk).private == false
    end
  end

  describe "image worker" do
    test "generates nothing for a recipe that failed the filter", ctx do
      recipe = junk_recipe(ctx)

      assert :ok = perform_job(RecipeImageWorker, %{"recipe_id" => recipe.id, "force" => true})
      assert reload(recipe).image_url == nil
    end
  end

  describe "sweep" do
    setup ctx do
      # Recipes that predate the filter: saved with the on-save check off.
      Application.put_env(:mehungry, :recipe_quality_on_save, false)

      existing = %{
        junk: junk_recipe(ctx, %{image_url: "https://example.com/old.jpg"}),
        good: good_recipe(ctx),
        fake: good_recipe(ctx, %{title: "asdf test"}),
        imported: junk_recipe(ctx, %{source: "gutenberg"})
      }

      Application.put_env(:mehungry, :recipe_quality_on_save, true)
      existing
    end

    test "checks every unchecked recipe once and terminates", ctx do
      test_pid = self()

      stub(fn inputs ->
        send(test_pid, {:inputs, inputs})
        # The model fails the fake one and says nothing about the good one.
        {:ok, %{ctx.fake.id => %{real: false, reason: "Looks like a test entry."}}}
      end)

      assert %{unchecked: 3, failed: 0} = Food.recipe_quality_counts()
      assert {:ok, run} = Food.enqueue_recipe_quality_sweep()
      assert run.total == 3
      assert {:error, :already_running} = Food.enqueue_recipe_quality_sweep()

      Oban.drain_queue(queue: :ai_agents, with_recursion: true)

      # The rules already failed the junk one — the judge never saw it.
      assert_received {:inputs, inputs}
      assert Enum.sort(Enum.map(inputs, & &1.id)) == Enum.sort([ctx.good.id, ctx.fake.id])
      assert Enum.all?(inputs, &(length(&1.ingredients) == 2 and length(&1.steps) == 2))

      # Failed recipes go private; an image that already exists is kept.
      assert %{private: true, quality_status: "failed", image_url: "https://example.com/old.jpg"} =
               reload(ctx.junk)

      assert %{private: true, quality_status: "failed", quality_reasons: ["ai_not_a_recipe"]} =
               reload(ctx.fake)

      assert %{quality_status: "passed"} = reload(ctx.good)
      assert reload(ctx.good).private != true
      assert %{quality_status: nil, quality_checked_at: nil} = reload(ctx.imported)

      # The sweep never sends existing recipes for a new cover image.
      refute_enqueued(worker: RecipeImageWorker, args: %{"recipe_id" => ctx.good.id})

      assert %{status: "completed", processed: 3, failed_count: 2} = RecipeQuality.latest_run()
      assert %{unchecked: 0, failed: 2} = Food.recipe_quality_counts()
      assert {:error, :nothing_pending} = Food.enqueue_recipe_quality_sweep()

      assert Enum.sort(Enum.map(Food.list_recipes_failing_filter(), & &1.id)) ==
               Enum.sort([ctx.junk.id, ctx.fake.id])
    end

    test "a judge error fails the run", _ctx do
      stub(fn _ -> {:error, :boom} end)
      {:ok, run} = Food.enqueue_recipe_quality_sweep()

      assert {:error, :boom} = perform_job(RecipeQualityCheckWorker, %{"run_id" => run.id})
      assert %{status: "failed"} = RecipeQuality.get_run(run.id)
    end
  end
end
