defmodule Mehungry.Food.DietClassifier do
  @moduledoc """
  Deterministic diet classification of a recipe from its ingredients — no AI.
  It decides which diet hashtags a recipe **earns**: `#vegan`, `#vegetarian`,
  `#pescatarian`, `#dairy-free`.

  ## A diet tag is a safety statement

  The meal planner serves a vegetarian client only recipes tagged `#vegetarian`,
  so the rules are strict and fail closed: when in doubt, no tag. A diet is
  satisfied only when **every** one of these holds:

    1. every ingredient has a category;
    2. no ingredient is in a category of the excluded food (meat, fish, dairy,
       egg — `Categories.diet_category_index/0`, the same keyword lists the
       profile diet presets use);
    3. no ingredient is in an **opaque** category — a ready-made or mixed food
       that may hide the excluded food (a soup base with chicken stock, a cake
       made with egg);
    4. no ingredient **name** contains a word for the excluded food ("Soup,
       chicken broth", "anchovies", "cream cheese"), after plant lookalikes
       ("peanut butter", "coconut milk") are set aside;
    5. neither the recipe's **title** nor its **method steps** contain such a
       word. The ingredient list can be incomplete — an import whose "egg whites"
       line matched nothing leaves a cake that looks vegan — but the method still
       says "beat the egg whites".

  What each diet excludes:

    * `:pescatarian` — meat
    * `:vegetarian`  — meat, fish
    * `:dairy_free`  — dairy
    * `:vegan`       — meat, fish, dairy, egg, honey

  Opaque `:meat_fish` categories block every diet; opaque `:dairy_egg`
  categories block only vegan and dairy-free.

  `classify/1` turns the satisfied diets into the titles to link. A vegan recipe
  is also vegetarian and dairy-free, so it earns all three. `pescatarian` is
  linked only for a recipe that **contains fish** and no meat — tagging every
  plant recipe "pescatarian" would make the tag meaningless.

  ## Diet claims are earned, never taken on trust

  A diet tag written in a recipe's description (by an author or by the AI)
  counts for nothing on its own — `unearned_claims/2` names the claimed titles
  the ingredients do not support, and `Recipes.ensure_recipe_hashtags/1` refuses
  to link them, unlinks them if they are already linked, and removes them from
  the description. (This is what let a Fasolada listing anchovies and pepper
  steak stand as `#vegetarian #dairy-free`.) `claim/1` lists the guarded
  spellings.

  These are dietary-preference labels, not allergen guarantees: a category and
  name check is not a lab test.

  Expects the recipe preloaded with `recipe_ingredients: [ingredient: :category]`
  (`ingredient.category_id` and `ingredient.name` are read, plus the recipe's
  `title` and `steps`).
  """

  alias Mehungry.Food.Categories

  # Whole-word (optionally plural) matches on the downcased ingredient name.
  @meat_words ~w(chicken beef pork bacon ham turkey lamb veal mutton duck goose venison
                 rabbit sausage salami pepperoni prosciutto chorizo pancetta frankfurter
                 bologna pastrami meat meatball meatloaf steak liver gelatin gelatine
                 lard tallow suet broth stock bouillon gravy)
  @fish_words ~w(anchovy anchovies tuna salmon shrimp prawn crab lobster oyster mussel clam
                 squid calamari octopus sardine cod haddock halibut herring mackerel trout
                 tilapia bass caviar roe scallop seafood eel worcestershire caesar)
  @dairy_words ~w(milk cheese butter cream creamy yogurt yoghurt whey casein ghee kefir
                  buttermilk custard feta parmesan mozzarella cheddar ricotta mascarpone
                  halloumi gouda brie paneer quark latte cappuccino margarine ranch
                  caesar alfredo tzatziki)
  @egg_words ~w(egg eggnog mayonnaise mayo meringue aioli hollandaise)
  @honey_words ~w(honey)

  # Plant foods named after animal ones. Each phrase is blanked out of the name
  # before the word lists run, so only what is left can hit.
  @plant_phrases [
    ~r/\bvegetable (broth|stock|bouillon)\b/,
    ~r/\b(peanut|almond|cashew|hazelnut|nut|seed|sunflower|sesame|cocoa|shea|apple) butters?(, creamy)?\b/,
    ~r/\b(king )?oyster mushrooms?\b/,
    ~r/\bmushrooms?, (king )?oyster\b/,
    ~r/\bvegetable oyster\b/,
    ~r/\bsquash, summer, scallop\b/,
    ~r/\bsteak cut\b/,
    ~r/\bbutter ?(beans?|lettuce)\b/,
    ~r/\b(coconut|nut) meats?\b/,
    ~r/\bgrated meat\b/,
    ~r/\b(coconut|almond|soy|oat|rice|cashew|hemp) (milk|cream|yogurt|yoghurt)\b/,
    ~r/\bcream of tartar\b/
  ]

  # Plain staples filed in an opaque category: USDA keeps baking powder, baking
  # soda and yeast under "Baked Products". Matched as a prefix of the name.
  @staple_prefixes ["leavening agents"]

  @diets [:vegan, :vegetarian, :pescatarian, :dairy_free]

  # Hashtag title (downcased) => the diet it claims. Every spelling here is
  # guarded; anything else (#gluten-free, #healthy) can't be checked from
  # ingredients and passes through untouched.
  @claims %{
    "vegan" => :vegan,
    "plant-based" => :vegan,
    "plantbased" => :vegan,
    "βίγκαν" => :vegan,
    "βιγκαν" => :vegan,
    "vegetarian" => :vegetarian,
    "veggie" => :vegetarian,
    "meatless" => :vegetarian,
    "meat-free" => :vegetarian,
    "meatfree" => :vegetarian,
    "χορτοφαγικό" => :vegetarian,
    "χορτοφαγικο" => :vegetarian,
    "χορτοφαγική" => :vegetarian,
    "χορτοφαγικη" => :vegetarian,
    "pescatarian" => :pescatarian,
    "pescetarian" => :pescatarian,
    "dairy-free" => :dairy_free,
    "dairyfree" => :dairy_free,
    "dairy_free" => :dairy_free,
    "lactose-free" => :dairy_free,
    "lactosefree" => :dairy_free
  }

  @doc """
  The diet hashtag titles a recipe earns, e.g. `["vegan", "vegetarian",
  "dairy-free"]`, `["vegetarian"]`, `["pescatarian", "dairy-free"]`, or `[]`.
  """
  def classify(recipe) do
    facts = facts(recipe)
    satisfied = satisfied(facts)
    has? = &MapSet.member?(satisfied, &1)

    [
      {"vegan", has?.(:vegan)},
      {"vegetarian", has?.(:vegetarian)},
      {"pescatarian", has?.(:pescatarian) and not has?.(:vegetarian) and facts.has_fish},
      {"dairy-free", has?.(:dairy_free)}
    ]
    |> Enum.filter(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
  end

  @doc """
  The diets (`:vegan | :vegetarian | :pescatarian | :dairy_free`) the recipe's
  ingredients satisfy, as a `MapSet`. Empty when the recipe has no ingredients or
  any ingredient has no category.
  """
  def satisfied_diets(recipe), do: recipe |> facts() |> satisfied()

  @doc """
  The diet a hashtag title claims (`"Vegetarian"` => `:vegetarian`,
  `"dairy-free"` => `:dairy_free`), or `nil` for a title that makes no checkable
  diet claim. Case-insensitive.
  """
  def claim(title) when is_binary(title), do: Map.get(@claims, String.downcase(title))
  def claim(_), do: nil

  @doc """
  The subset of `titles` that claim a diet the recipe has not earned — e.g.
  `["vegetarian", "dairy-free"]` for a recipe with anchovies and cream cheese.
  A `pescatarian` claim is earned by any recipe without meat (a plant recipe
  claiming it is not wrong, even though `classify/1` wouldn't add it). Titles
  that make no diet claim are never returned.
  """
  def unearned_claims(recipe, titles) do
    satisfied = satisfied_diets(recipe)

    Enum.filter(titles, fn title ->
      case claim(title) do
        nil -> false
        diet -> not MapSet.member?(satisfied, diet)
      end
    end)
  end

  # ── facts about the ingredient list ───────────────────────────────────────────

  # What the ingredient list contains, or `:unknown` when it can't be read
  # (no ingredients / an ingredient without a category).
  defp facts(%{recipe_ingredients: recipe_ingredients} = recipe)
       when is_list(recipe_ingredients) do
    ingredients = Enum.map(recipe_ingredients, & &1.ingredient)

    if ingredients == [] or Enum.any?(ingredients, &missing_category?/1) do
      unknown()
    else
      index = Categories.diet_category_index()

      per_ingredient =
        [text_facts(recipe_text(recipe)) | Enum.map(ingredients, &ingredient_facts(&1, index))]

      any? = fn key -> Enum.any?(per_ingredient, & &1[key]) end

      %{
        known: true,
        meat: any?.(:meat),
        fish: any?.(:fish),
        dairy: any?.(:dairy),
        egg: any?.(:egg),
        honey: any?.(:honey),
        opaque_meat_fish: any?.(:opaque_meat_fish),
        opaque_dairy_egg: any?.(:opaque_dairy_egg),
        has_fish: any?.(:fish)
      }
    end
  end

  defp facts(_), do: unknown()

  defp unknown, do: %{known: false, has_fish: false}

  # The recipe's own words: title + method steps (not the description, which is
  # free prose — "a lighter take on chicken soup").
  defp recipe_text(recipe) do
    steps =
      case Map.get(recipe, :steps) do
        steps when is_list(steps) ->
          Enum.map(steps, fn step -> "#{Map.get(step, :title)} #{Map.get(step, :description)}" end)

        _ ->
          []
      end

    Enum.join([Map.get(recipe, :title) || "" | steps], " . ")
  end

  defp text_facts(text) do
    text = plain_name(text)

    %{
      meat: hit?(text, @meat_words),
      fish: hit?(text, @fish_words) or Regex.match?(~r/fish(es)?\b/, text),
      dairy: hit?(text, @dairy_words),
      egg: hit?(text, @egg_words),
      honey: hit?(text, @honey_words)
    }
  end

  defp ingredient_facts(ingredient, index) do
    cid = ingredient.category_id
    in? = fn key -> MapSet.member?(index[key], cid) end
    raw_name = String.downcase(Map.get(ingredient, :name) || "")
    name = plain_name(raw_name)
    staple? = Enum.any?(@staple_prefixes, &String.starts_with?(raw_name, &1))

    egg_name = hit?(name, @egg_words)
    dairy_name = hit?(name, @dairy_words)

    # "Dairy and Egg Products" holds eggs too: an egg filed there is not dairy.
    dairy_category = in?.(:dairy) and not (in?.(:egg_named) and egg_name and not dairy_name)

    %{
      meat: in?.(:meat) or hit?(name, @meat_words),
      fish: in?.(:fish) or hit?(name, @fish_words) or Regex.match?(~r/fish(es)?\b/, name),
      dairy: dairy_category or dairy_name,
      egg: in?.(:egg) or egg_name,
      honey: hit?(name, @honey_words),
      opaque_meat_fish: in?.(:opaque_meat_fish),
      opaque_dairy_egg: in?.(:opaque_dairy_egg) and not staple?
    }
  end

  defp satisfied(%{known: false}), do: MapSet.new()

  defp satisfied(f) do
    no_meat = not f.meat and not f.opaque_meat_fish
    no_fish = not f.fish
    no_dairy = not f.dairy and not f.opaque_meat_fish and not f.opaque_dairy_egg
    no_egg = not f.egg

    @diets
    |> Enum.filter(fn
      :pescatarian -> no_meat
      :vegetarian -> no_meat and no_fish
      :dairy_free -> no_dairy
      :vegan -> no_meat and no_fish and no_dairy and no_egg and not f.honey
    end)
    |> MapSet.new()
  end

  # The downcased name with plant lookalike phrases blanked out.
  defp plain_name(name) when is_binary(name) do
    Enum.reduce(@plant_phrases, String.downcase(name), &Regex.replace(&1, &2, " "))
  end

  defp plain_name(_), do: ""

  defp hit?("", _words), do: false

  defp hit?(name, words) do
    name
    |> String.split(~r/[^\p{L}]+/u, trim: true)
    |> Enum.any?(fn token -> Enum.any?(word_forms(token), &(&1 in words)) end)
  end

  # The token and its plausible singulars ("cheeses" → "cheese", "anchovies" →
  # "anchovy", "sausages" → "sausage").
  defp word_forms(token) do
    [
      token,
      String.replace_suffix(token, "s", ""),
      String.replace_suffix(token, "es", ""),
      String.replace_suffix(token, "ies", "y")
    ]
  end

  defp missing_category?(nil), do: true
  defp missing_category?(%{category_id: nil}), do: true
  defp missing_category?(_), do: false
end
