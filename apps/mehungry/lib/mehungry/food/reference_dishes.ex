defmodule Mehungry.Food.ReferenceDishes do
  @moduledoc """
  The Greek everyday-dish catalogue (worklist 6-B).

  A fixed list of dishes (`priv/reference_dishes/greek.json`), each tied to a
  **reference recipe** on a Greek recipe site (argiro.gr, gastronomos.gr). For
  each dish the AI recipe importer (`AI.RecipeUrlImport` → `RecipeAgent` import
  mode) reads the reference page and writes our own recipe: the same
  ingredients and quantities, built from our ingredient database so nutrition
  is computed, the method reworded, a fresh title and description, and a
  "Source" link to the reference. Nothing is invented: a dish without a
  reference is not on the list.

  Groups: `everyday` reproduces the reference; `low_fodmap` makes the listed
  low-FODMAP swaps (`adaptation/1`) and is checked against
  `Professionals.DietaryPhase` (retried when it still holds an excluded food);
  `sweet_potato` reproduces the reference.

  A generated recipe stays **private** (owner: a bot account chosen by the
  admin) until an admin approves it at `/professional/reference-dishes`;
  approving makes it public, which is what puts it in every meal picker and
  the AI planner. One row per dish in `reference_dish_recipes` tracks it.
  """
  import Ecto.Query

  alias Mehungry.Repo
  alias Mehungry.Food.{Ingredient, Recipe, ReferenceDishRecipe, ReferenceDishWarnings}
  alias Mehungry.Professionals.DietaryPhase

  @topic "reference_dishes"
  @recipe_source "reference_dish"

  @external_resource Path.join([__DIR__, "../../../priv/reference_dishes/greek.json"])
  @dishes @external_resource |> File.read!() |> Jason.decode!()

  @groups ~w(everyday low_fodmap sweet_potato)

  @line_preloads [:ingredient, :ingredient_portion, :measurement_unit]

  @doc "Every dish of the list: `%{\"key\", \"group\", \"name\", \"url\"}`, in list order."
  def dishes, do: @dishes

  @doc "The groups, in display order."
  def groups, do: @groups

  @doc "The dish with `key`, or nil."
  def get_dish(key), do: Enum.find(@dishes, &(&1["key"] == key))

  @doc "The `recipes.source` every generated recipe carries."
  def recipe_source, do: @recipe_source

  @doc "PubSub topic for row changes (`{:reference_dish, dish_key}`)."
  def topic, do: @topic

  @doc "dish_key => `ReferenceDishRecipe` (recipe preloaded) for every row."
  def rows_by_key do
    ReferenceDishRecipe
    |> Repo.all()
    |> Repo.preload(recipe: [recipe_ingredients: @line_preloads])
    |> Map.new(&{&1.dish_key, &1})
  end

  @doc """
  The ingredient warnings for a row (`Mehungry.Food.ReferenceDishWarnings`):
  `%{recipe: [...], lines: %{recipe_ingredient_id => [...]}}`, empty when the row
  has no recipe.
  """
  def warnings(%ReferenceDishRecipe{recipe: %Recipe{} = recipe} = row),
    do: ReferenceDishWarnings.for_recipe(recipe, row.dish_key, row.source_ingredients)

  def warnings(_row), do: %{recipe: [], lines: %{}}

  @doc "The row for `key` with its recipe and the recipe's lines preloaded, or nil."
  def get_row_with_recipe(key) do
    case get_row(key) do
      nil -> nil
      row -> Repo.preload(row, recipe: [recipe_ingredients: @line_preloads])
    end
  end

  @doc """
  Who can own the generated recipes: the bot accounts the AI recipe bot already
  writes as (monthly configs and orders), as `{label, id}`, most used first.
  """
  def owner_options do
    from(u in Mehungry.Accounts.User,
      left_join: c in Mehungry.AI.Bot.AiBotConfig,
      on: c.bot_user_id == u.id,
      left_join: o in Mehungry.AI.Bot.RecipeOrder,
      on: o.bot_user_id == u.id,
      where: not is_nil(c.id) or not is_nil(o.id),
      group_by: u.id,
      order_by: [desc: count(c.id) + count(o.id), asc: u.id],
      select: {u.email, u.id}
    )
    |> Repo.all()
  end

  @doc "The row for `key`, or nil."
  def get_row(key), do: Repo.get_by(ReferenceDishRecipe, dish_key: key)

  @doc """
  What the import must change from the reference for `group`, or nil to
  reproduce it as it is. Low-FODMAP swaps follow the usual (Monash) lists and
  avoid every food `DietaryPhase` excludes for `low_fodmap`.
  """
  def adaptation("low_fodmap") do
    """
    Make this the low-FODMAP version of the dish:
    - Leave out onion, garlic, leek, shallot and celery stalk. Use chives, fresh herbs,
      lemon and spices for flavour. Use plain olive oil (not garlic oil).
    - Spring onion / scallion: use chives instead.
    - Honey or agave: use maple syrup.
    - Wheat flour, breadcrumbs or bread: use rice flour or a gluten-free version. Leave out pasta.
    - Milk, cream, yogurt, cream cheese, ricotta: use the lactose-free version. Hard and
      aged cheeses (feta, graviera, kefalotyri, parmesan) stay.
    - Leave out peas, beans, lentils, chickpeas, mushrooms, cauliflower, apple, pear and
      dried fruit.
    - Balsamic cream: use a little balsamic vinegar.
    Do not name any left-out food (onion, garlic…) in the title.
    """
  end

  def adaptation(_group), do: nil

  @doc """
  Problems the automatic check finds in a recipe for `group`: the names of
  ingredients the low-FODMAP phase excludes, and a title the planner would
  drop. `[]` when clean (and always for the other groups).
  """
  def check_issues("low_fodmap", title, ingredient_ids) do
    excluded = MapSet.new(DietaryPhase.ingredient_ids("low_fodmap"))

    names =
      case Enum.filter(Enum.uniq(ingredient_ids), &MapSet.member?(excluded, &1)) do
        [] -> []
        ids -> Repo.all(from i in Ingredient, where: i.id in ^ids, select: i.name)
      end

    low = String.downcase(title || "")

    title_issue =
      if DietaryPhase.title_dropped?("low_fodmap", title || "") or
           Enum.any?(DietaryPhase.title_terms("low_fodmap"), &String.contains?(low, &1)),
         do: ["Title: #{title}"],
         else: []

    names ++ title_issue
  end

  def check_issues(_group, _title, _ingredient_ids), do: []

  @doc """
  Starts (or restarts) generating the recipe for dish `key`, owned by
  `owner_id`. Refused for an approved dish. `{:ok, row}` or `{:error, reason}`.
  """
  def generate(key, owner_id) when is_integer(owner_id) do
    with %{} = dish <- get_dish(key) || {:error, :unknown_dish},
         row = get_row(key) || %ReferenceDishRecipe{},
         :ok <- if(row.status == "approved", do: {:error, :approved}, else: :ok),
         {:ok, row} <-
           row
           |> ReferenceDishRecipe.changeset(%{
             dish_key: key,
             group: dish["group"],
             reference_url: dish["url"],
             status: "generating",
             error: nil
           })
           |> Repo.insert_or_update(),
         {:ok, _job} <-
           %{dish_key: key, owner_id: owner_id}
           |> Mehungry.ObanWorkers.ReferenceDishWorker.new()
           |> Oban.insert() do
      broadcast(key)
      {:ok, row}
    end
  end

  @doc "Starts every dish that has no recipe yet or whose last run failed. Returns the count."
  def generate_missing(owner_id) do
    rows = rows_by_key()

    @dishes
    |> Enum.filter(fn d -> rows[d["key"]] in [nil] or rows[d["key"]].status == "failed" end)
    |> Enum.count(fn d -> match?({:ok, _}, generate(d["key"], owner_id)) end)
  end

  @doc "Approve: the recipe goes public. Only for a dish waiting for review."
  def approve(key, reviewer_id), do: review(key, reviewer_id, "approved", false)

  @doc "Reject: the recipe stays private. It can be regenerated."
  def reject(key, reviewer_id), do: review(key, reviewer_id, "rejected", true)

  defp review(key, reviewer_id, status, private) do
    case get_row(key) do
      %ReferenceDishRecipe{status: from, recipe_id: recipe_id} = row
      when from in ["pending_review", "approved", "rejected"] and not is_nil(recipe_id) ->
        Repo.transaction(fn ->
          from(r in Recipe, where: r.id == ^recipe_id)
          |> Repo.update_all(set: [private: private])

          row
          |> ReferenceDishRecipe.changeset(%{
            status: status,
            reviewed_by_id: reviewer_id,
            reviewed_at: DateTime.utc_now(:second)
          })
          |> Repo.update!()
        end)
        |> tap(fn _ ->
          Mehungry.Food.Recipes.invalidate_recipe_cache(recipe_id)
          broadcast(key)
        end)

      _ ->
        {:error, :not_reviewable}
    end
  end

  # ── used by the worker ─────────────────────────────────────────────────

  @doc false
  def mark_generated(key, recipe_id, source, issues) do
    row = get_row(key)
    previous = row && row.recipe_id

    {:ok, row} =
      row
      |> ReferenceDishRecipe.changeset(%{
        status: "pending_review",
        error: nil,
        recipe_id: recipe_id,
        source_title: source[:title],
        source_ingredients: source[:ingredients] || [],
        check_issues: issues,
        reviewed_by_id: nil,
        reviewed_at: nil
      })
      |> Repo.update()

    # A regenerated dish replaces its earlier (never approved) recipe.
    if previous && previous != recipe_id,
      do: Mehungry.Food.Recipes.delete_recipes_by_ids([previous])

    broadcast(key)
    {:ok, row}
  end

  @doc false
  def mark_failed(key, reason) do
    case get_row(key) do
      nil ->
        :ok

      row ->
        row
        |> ReferenceDishRecipe.changeset(%{status: "failed", error: describe(reason)})
        |> Repo.update()

        broadcast(key)
    end
  end

  defp describe(reason) when is_binary(reason), do: reason
  defp describe(%Ecto.Changeset{} = cs), do: inspect(cs.errors)
  defp describe(reason), do: inspect(reason)

  defp broadcast(key),
    do: Phoenix.PubSub.broadcast(Mehungry.PubSub, @topic, {:reference_dish, key})
end
