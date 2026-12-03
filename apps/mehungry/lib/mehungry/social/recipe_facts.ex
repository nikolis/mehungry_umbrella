defmodule Mehungry.Social.RecipeFacts do
  @moduledoc """
  What a social post may say about a recipe beyond its title and ingredients —
  one place, so the Facebook / Instagram caption (`RecipeCaption`) and the
  Pinterest pin say the same things.

      %{
        language: :en,                       # :en | :el — the language of the post
        claims: [:high_protein],             # earned nutrition claims
        diets: [:vegan],                     # earned diet labels, most specific first
        minutes: 20,                         # prep + cook, nil when unknown
        servings: 2,                         # nil when unknown
        per_serving: %{kcal: 250, protein_g: 12.5, fat_g: 8.0, carbs_g: 30.0, fiber_g: 6.0},
        hashtags: ["highprotein", "lentilsalad"]  # the recipe's own, claim tags first
      }

  ## Only earned claims

    * `claims` come from `Mehungry.Food.NutritionTags.for_recipe/1` — the EU
      conditions for "high protein" (≥ 20% of energy) and "high fibre" (≥ 3 g per
      100 kcal), behind the nutrient-coverage gate. `low-carb` is left out of the
      post text: it is not an authorised EU nutrition claim (it stays a hashtag).
    * `diets` are read from the recipe's **linked** diet hashtags. Those are
      earned too — `Recipes.ensure_recipe_hashtags/1` unlinks any diet tag the
      ingredients don't support (`Food.DietClassifier`) — and reading them needs
      no category preloads.
    * The vitamin/mineral badges (`recipes.badges`) are deliberately **not**
      used: they are judged per serving, and the EU condition is per 100 g.
    * `per_serving` is nil when the servings count is unknown — the only number
      available then is the whole pot.

  Pure: no database. `recipe` is the recipe as it will be posted (struct or map).
  """

  alias Mehungry.Food.{DietClassifier, NutrientClaims, NutritionTags}
  alias Mehungry.NutrientUtils

  @base_url "https://www.m3hungry.com"
  @brand_tags ~w(m3hungry mehungry recipe recipes)

  @doc "The facts map described in the module doc. `opts[:language]` sets the post language."
  def build(recipe, opts \\ []) do
    %{
      language: language(recipe, opts),
      claims: claims(recipe),
      diets: diets(recipe),
      minutes: Mehungry.Food.total_time_minutes(recipe),
      servings: servings(recipe),
      per_serving: per_serving(recipe),
      hashtags: hashtags(recipe)
    }
  end

  @doc """
  The post language: `opts[:language]`, else the recipe's own `language_name`,
  else English. Accepts the ISO code and the legacy names (`"el"`, `"Gr"`,
  `"Greek"`).
  """
  def language(recipe, opts \\ []) do
    case opts[:language] || Map.get(recipe, :language_name) do
      :el -> :el
      name when is_binary(name) -> if greek?(name), do: :el, else: :en
      _ -> :en
    end
  end

  defp greek?(name), do: String.downcase(name) in ~w(el gr greek ελ ελληνικά)

  @doc """
  The recipe's public address for a post on `network`: the locale-prefixed
  canonical page, tagged so sign-ups can be traced to the network
  (`Mehungry.Accounts.Acquisition` reads the `utm_*` labels). nil without an id.
  """
  def url(recipe, network, language, base_url \\ @base_url) do
    case Map.get(recipe, :id) do
      nil ->
        nil

      id ->
        "#{base_url}/#{language}/browse/#{id}" <>
          "?utm_source=#{network}&utm_medium=social&utm_campaign=recipe"
    end
  end

  @doc "The site as it is written in a post that cannot carry a link."
  def site, do: "m3hungry.com"

  # ── claims and diets ──────────────────────────────────────────────────────

  defp claims(recipe) do
    earned = NutritionTags.for_recipe(recipe)

    for {claim, title} <- [high_protein: "high-protein", high_fiber: "high-fiber"],
        title in earned,
        do: claim
  end

  # Most specific first; a vegan recipe is not also called vegetarian or
  # dairy-free, a vegetarian one is not also called pescatarian.
  defp diets(recipe) do
    linked = recipe |> hashtag_titles() |> Enum.map(&DietClassifier.claim/1) |> MapSet.new()
    has? = &MapSet.member?(linked, &1)

    cond do
      has?.(:vegan) -> [:vegan]
      has?.(:vegetarian) -> [:vegetarian | dairy_free(has?)]
      has?.(:pescatarian) -> [:pescatarian | dairy_free(has?)]
      true -> dairy_free(has?)
    end
  end

  defp dairy_free(has?), do: if(has?.(:dairy_free), do: [:dairy_free], else: [])

  # ── numbers ───────────────────────────────────────────────────────────────

  defp servings(recipe) do
    if NutrientClaims.servings_known?(recipe), do: Map.get(recipe, :servings), else: nil
  end

  defp per_serving(recipe) do
    nutrients = Map.get(recipe, :nutrients)

    with servings when not is_nil(servings) <- servings(recipe),
         true <- is_map(nutrients) and not is_struct(nutrients) do
      amount = fn names ->
        case Enum.find_value(names, &amount(nutrients, &1)) do
          nil -> nil
          total -> total / servings
        end
      end

      facts = %{
        kcal: amount.(["Energy"]),
        protein_g: amount.(["Protein"]),
        fat_g: amount.(["Total Fat"]),
        carbs_g: amount.(["Total Carbohydrate", "Carbohydrate"]),
        fiber_g: amount.(["Fiber", "Dietary Fiber"])
      }

      if Enum.all?(Map.values(facts), &is_nil/1), do: nil, else: facts
    else
      _ -> nil
    end
  end

  defp amount(nutrients, name) do
    case NutrientUtils.find_nutrient(nutrients, name) do
      %{"amount" => amount} when is_number(amount) -> amount
      _ -> nil
    end
  end

  # ── hashtags ──────────────────────────────────────────────────────────────

  # The recipe's own hashtags as bare words a network accepts (letters, digits
  # and underscores only — "high-protein" is cut at the hyphen otherwise), the
  # claim and diet tags first. The brand tag is the caller's to add.
  defp hashtags(recipe) do
    {claims, others} =
      recipe
      |> hashtag_titles()
      |> Enum.split_with(&(NutritionTags.claim(&1) || DietClassifier.claim(&1)))

    (claims ++ others)
    |> Enum.map(&bare_tag/1)
    |> Enum.reject(&(&1 == "" or &1 in @brand_tags))
    |> Enum.uniq()
  end

  defp bare_tag(title) do
    title |> String.downcase() |> String.replace(~r/[^\p{L}\p{N}_]/u, "")
  end

  defp hashtag_titles(recipe) do
    case Map.get(recipe, :recipe_hashtags) do
      list when is_list(list) ->
        for %{hashtag: %{title: title}} <- list,
            is_binary(title),
            title = String.trim_leading(title, "#"),
            title != "",
            do: title

      _ ->
        []
    end
  end
end
