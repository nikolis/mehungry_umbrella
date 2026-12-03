defmodule Mehungry.Food.Categories do
  @moduledoc """
  Ingredient categories and food restriction types.
  """

  import Ecto.Query, warn: false

  alias Mehungry.Repo
  alias Mehungry.ReferenceCache
  alias Mehungry.Food.{Category, FoodRestrictionType}

  # Cache keys for the user-independent reference reads below.
  @categories_cache_key :categories
  @restrictions_cache_key :food_restriction_types

  def create_category(attrs) do
    %Category{}
    |> Category.changeset(attrs)
    |> Repo.insert()
    |> tap_invalidate_categories()
  end

  def update_category(%Category{} = category, attrs \\ %{}) do
    category
    |> Category.changeset(attrs)
    |> Repo.update()
    |> tap_invalidate_categories()
  end

  def delete_category(%Category{} = category) do
    category
    |> Repo.delete()
    |> tap_invalidate_categories()
  end

  defp tap_invalidate_categories({:ok, _} = result) do
    ReferenceCache.invalidate(@categories_cache_key)
    result
  end

  defp tap_invalidate_categories(other), do: other

  def get_category!(id) do
    Repo.get(Category, id)
  end

  def change_category(%Category{} = category, attrs \\ %{}) do
    Category.changeset(category, attrs)
  end

  def get_category_by_name(nil) do
    nil
  end

  def get_category_by_name(name) do
    from(cate in Category,
      where: cate.name == ^name
    )
    |> Repo.one()
  end

  def list_categories() do
    ReferenceCache.fetch(@categories_cache_key, fn -> Repo.all(Category) end)
  end

  def search_category(term) do
    term = "%" <> term <> "%"

    query =
      from mu in Category,
        where: ilike(mu.name, ^term)

    Repo.all(query)
  end

  def list_food_restriction_types() do
    ReferenceCache.fetch(@restrictions_cache_key, fn ->
      Repo.all(from(a in FoodRestrictionType))
    end)
  end

  # Animal-product categories excluded by each base diet, plus flag add-ons.
  #
  # Keywords are matched as case-insensitive substrings of the category name, and
  # have to cover BOTH category vocabularies in the table: USDA SR/Foundation
  # ("Beef Products", "Dairy and Egg Products") and the FNDDS survey set ("Meat
  # mixed dishes", "Chicken, whole pieces", "Cheese", "Eggs and omelets"). The
  # original list only knew the first, so "Pepper steak" (Meat mixed dishes) and
  # "Cream cheese" passed as plant foods and a recipe holding them could be
  # tagged #vegan.
  @meat_keywords ~w(Poultry Chicken Turkey Pork Bacon Sausages Frankfurter Hotdogs
                    Pepperoni Lamb Beef Burgers Meat) ++ ["Cold cuts"]
  @fish_keywords ~w(fish Seafood Sushi Tuna)
  @dairy_keywords ~w(Dairy Cheese Milk Yogurt Cream Butter)
  @egg_keywords ~w(Egg Mayonnaise)

  @diet_category_names %{
    vegan: @fish_keywords ++ @meat_keywords ++ @dairy_keywords ++ @egg_keywords,
    vegetarian: @fish_keywords ++ @meat_keywords,
    pescatarian: @meat_keywords,
    dairy_free: @dairy_keywords,
    omnivore: []
  }

  # Plant foods whose category name contains an animal keyword ("Plant-based
  # milk", "Soy and meat-alternative products", "Peanut butter and jelly
  # sandwiches"). A category whose name contains any of these is never excluded.
  @plant_lookalikes [
    "Plant-based",
    "Plant Based",
    "meat-alternative",
    "Vegetarian",
    "Vegetable sandwiches",
    "Peanut butter",
    "Nut & Seed Butters"
  ]

  # Categories of ready-made or mixed foods, whose members may hide an animal
  # product the category name doesn't state. They never exclude a food from a
  # user's diet — they only stop `Food.DietClassifier` from *asserting* a diet
  # tag on a recipe that uses one.
  #
  #   * `:meat_fish`  — may hide meat, fish, stock or gelatin (and dairy/egg):
  #     soups, sauces, mixed dishes, sandwiches, pizza, fast food…
  #   * `:dairy_egg`  — may hide milk, butter or egg only: baked goods, candy,
  #     puddings, mashed potatoes, margarine, bars, formula…
  @opaque_keywords %{
    meat_fish: [
      "mixed dishes",
      "mixtures",
      "dishes",
      "sandwich",
      "wraps",
      "pizza",
      "burrito",
      "nachos",
      "soup",
      "sauces",
      "gravy",
      "gravies",
      "stew",
      "fried rice",
      "ramen",
      "egg rolls",
      "macaroni",
      "fast foods",
      "restaurant foods",
      "meals",
      "entrees",
      "dinner",
      "appetizers",
      "deli",
      "baby",
      "gelatin",
      "american indian",
      "not included in a food category"
    ],
    dairy_egg: [
      "baked products",
      "bread",
      "buns",
      "rolls",
      "bagels",
      "biscuits",
      "muffins",
      "cake",
      "pies",
      "cookies",
      "crackers",
      "pastr",
      "doughnuts",
      "waffles",
      "toast",
      "croissants",
      "dough",
      "turnovers",
      "candy",
      "chocolate",
      "pudding",
      "custard",
      "mashed potatoes",
      "coleslaw",
      "margarine",
      "bars",
      "formula",
      "nutritional",
      "smoothies"
    ]
  }

  @doc """
  One-query index of the category ids `Food.DietClassifier` reasons over:

      %{meat: ids, fish: ids, dairy: ids, egg: ids,
        opaque_meat_fish: ids, opaque_dairy_egg: ids, egg_named: ids}

  each a `MapSet`. `meat`/`fish`/`dairy`/`egg` are the certain animal categories
  (the same keyword lists `diet_category_ids/2` uses, plant lookalikes exempted);
  the `opaque_*` sets are the mixed/ready-made categories (`@opaque_keywords`);
  `egg_named` are the dairy categories whose name also says "egg" ("Dairy and Egg
  Products"), so an egg filed there isn't mistaken for dairy.
  """
  def diet_category_index do
    categories = Enum.map(Repo.all(Category), &{&1.id, String.downcase(&1.name || "")})
    animal = Enum.reject(categories, fn {_id, name} -> plant_lookalike?(name) end)

    ids = fn list, keywords ->
      keywords = Enum.map(keywords, &String.downcase/1)

      for {id, name} <- list,
          Enum.any?(keywords, &String.contains?(name, &1)),
          into: MapSet.new() do
        id
      end
    end

    dairy = ids.(animal, @dairy_keywords)

    %{
      meat: ids.(animal, @meat_keywords),
      fish: ids.(animal, @fish_keywords),
      dairy: dairy,
      egg: ids.(animal, @egg_keywords),
      opaque_meat_fish: ids.(categories, @opaque_keywords.meat_fish),
      opaque_dairy_egg: ids.(categories, @opaque_keywords.dairy_egg),
      egg_named: MapSet.intersection(dairy, ids.(animal, ["egg"]))
    }
  end

  @doc """
  Resolves a base diet (`:omnivore | :vegetarian | :vegan | :pescatarian`, or
  `:dairy_free` — the dairy categories alone, used to check a "dairy-free" claim) plus
  combinable flags (currently `:lactose_intolerant`) into the **union** of the
  ingredient-category ids a user of that diet avoids. Additive and deduped, so
  e.g. `diet_category_ids(:vegetarian, [:lactose_intolerant])` includes Dairy.

  Each keyword expands to **every** matching category, not just the first — a
  single keyword like "Lamb" matches several seeded meat categories ("Lamb,
  Veal, and Game Products", "Lamb, goat, game"), and all of them must be
  excluded.
  """
  def diet_category_ids(base_diet, flags \\ []) do
    base_diet
    |> diet_category_id_groups(flags)
    |> List.flatten()
    |> Enum.uniq()
  end

  # The excluded categories for a diet, grouped by the keyword that matched them.
  # A keyword's group holds *every* category whose name contains it (ilike
  # substring), because one keyword can name several seeded categories that are
  # all off-limits. Grouping (rather than a flat set) lets `diet_mode` detection
  # treat "excludes any category in the group" as satisfying that keyword, so a
  # user whose saved rules predate a newly-seeded matching category still counts.
  defp diet_category_id_groups(base_diet, flags) do
    base = Map.get(@diet_category_names, base_diet, [])
    flag_names = if :lactose_intolerant in flags, do: @dairy_keywords, else: []

    # One query for the whole vocabulary, matched in memory (was one `ilike`
    # query per keyword — and this runs per recipe in the hashtag sweep).
    categories =
      Category
      |> Repo.all()
      |> Enum.map(&{&1.id, String.downcase(&1.name || "")})
      |> Enum.reject(fn {_id, name} -> plant_lookalike?(name) end)

    (base ++ flag_names)
    |> Enum.uniq()
    |> Enum.map(fn keyword ->
      keyword = String.downcase(keyword)
      for {id, name} <- categories, String.contains?(name, keyword), do: id
    end)
    |> Enum.reject(&(&1 == []))
  end

  defp plant_lookalike?(downcased_name) do
    Enum.any?(@plant_lookalikes, &String.contains?(downcased_name, String.downcase(&1)))
  end

  @doc """
  The reverse of `diet_category_ids/2`: infers a user's diet "mode"
  (`:vegan | :vegetarian | nil`) from the set of category ids they exclude
  (their persisted `UserCategoryRule`s). Returns `:vegan` when the excluded set
  covers every vegan-excluded category, else `:vegetarian` when it covers the
  vegetarian set. Guards against an empty excluded vocabulary (unseeded
  categories) so it never misclassifies everyone as vegan.

  Accepts the rules (any structs/maps exposing `category_id`) or a list of ids.
  """
  def diet_mode_for_category_rules(rules) do
    excluded =
      rules
      |> Enum.map(fn
        %{category_id: id} -> id
        id when is_integer(id) -> id
      end)
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    cond do
      covers_diet?(:vegan, excluded) -> :vegan
      covers_diet?(:vegetarian, excluded) -> :vegetarian
      true -> nil
    end
  end

  # A rule set covers a diet when it excludes at least one category from *every*
  # keyword group of that diet (see `diet_category_id_groups/2`). Using per-group
  # intersection rather than a subset over the flat union means a user counts as
  # e.g. vegan even if their saved rules only carry one of several categories a
  # keyword now matches. Empty vocabulary (unseeded categories) → no group → false,
  # so a diet is never inferred from nothing.
  defp covers_diet?(base_diet, excluded) do
    groups = diet_category_id_groups(base_diet, [])

    groups != [] and
      Enum.all?(groups, fn ids -> not MapSet.disjoint?(MapSet.new(ids), excluded) end)
  end
end
