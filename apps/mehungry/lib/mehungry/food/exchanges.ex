defmodule Mehungry.Food.Exchanges do
  @moduledoc """
  Exchange lists (ισοδύναμα), worklist Phase 4.

  **Groups** are the standard exchange definitions (grams of carbohydrate,
  protein and fat, and kcal, per exchange). Each has an *anchor* nutrient: the
  one that decides a food's portion.

  **Foods** (`ExchangeFood`) are curated per group; a food's portion is
  computed from its own USDA nutrients per 100 g — `anchor grams ÷ (nutrient
  per 100 g ÷ 100)` — so no published exchange table is copied. Admins curate
  the list at `/professional/exchange-foods`, starting from `seed_starter/0`.

  **A client's plan** is a map of group ⇒ daily exchanges on the client file
  (`ProfessionalClient.exchange_plan`); `totals/1` turns it into the day's
  kcal and macros.
  """
  import Ecto.Query

  alias Mehungry.Repo
  alias Mehungry.Food.{ExchangeFood, Ingredient}

  # key, anchor nutrient, anchor grams, and per-exchange carbs / protein / fat / kcal.
  @groups [
    %{key: "starch", anchor: :carbs, anchor_g: 15, carbs: 15, protein: 3, fat: 1, kcal: 80},
    %{key: "fruit", anchor: :carbs, anchor_g: 15, carbs: 15, protein: 0, fat: 0, kcal: 60},
    %{key: "milk", anchor: :carbs, anchor_g: 12, carbs: 12, protein: 8, fat: 5, kcal: 120},
    %{key: "vegetables", anchor: :carbs, anchor_g: 5, carbs: 5, protein: 2, fat: 0, kcal: 25},
    %{key: "meat_lean", anchor: :protein, anchor_g: 7, carbs: 0, protein: 7, fat: 2, kcal: 45},
    %{key: "meat_medium", anchor: :protein, anchor_g: 7, carbs: 0, protein: 7, fat: 5, kcal: 75},
    %{key: "meat_high", anchor: :protein, anchor_g: 7, carbs: 0, protein: 7, fat: 8, kcal: 100},
    %{key: "fat", anchor: :fat, anchor_g: 5, carbs: 0, protein: 0, fat: 5, kcal: 45}
  ]

  @nutrient_names %{
    carbs: "Carbohydrate, by difference",
    protein: "Protein",
    fat: "Total lipid (fat)"
  }

  # A starter list: {USDA name or name prefix, group, name_en, name_el, measure_en, measure_el}.
  @starter [
    {"Bread, white", "starch", "White bread", "Ψωμί λευκό", "1 slice", "1 φέτα"},
    {"Bread, pita", "starch", "Pita bread", "Πίτα", nil, nil},
    {"Crackers, rusk toast", "starch", "Rusk", "Παξιμάδι", nil, nil},
    {"Rice, white, cooked, no added fat", "starch", "Rice, cooked", "Ρύζι, μαγειρεμένο",
     "1/3 cup", "1/3 φλιτζάνι"},
    {"Pasta, cooked", "starch", "Pasta, cooked", "Ζυμαρικά, μαγειρεμένα", "1/3 cup",
     "1/3 φλιτζάνι"},
    {"Oats, raw", "starch", "Oats", "Βρώμη", "3 tbsp", "3 κ.σ."},
    {"Potatoes, boiled, cooked in skin, flesh", "starch", "Potato, boiled", "Πατάτα βραστή", nil,
     nil},
    {"Lentils, mature seeds, cooked, boiled, without salt", "starch", "Lentils, cooked",
     "Φακές, βρασμένες", "1/3 cup", "1/3 φλιτζάνι"},
    {"Chickpeas (garbanzo beans, bengal gram), mature seeds, cooked, boiled, without salt",
     "starch", "Chickpeas, cooked", "Ρεβίθια, βρασμένα", "1/3 cup", "1/3 φλιτζάνι"},
    {"Beans, white, mature seeds, cooked, boiled, without salt", "starch", "White beans, cooked",
     "Φασόλια, βρασμένα", "1/3 cup", "1/3 φλιτζάνι"},
    {"Apples, raw", "fruit", "Apple", "Μήλο", "1 small", "1 μικρό"},
    {"Bananas, raw", "fruit", "Banana", "Μπανάνα", "1/2", "1/2"},
    {"Oranges, raw", "fruit", "Orange", "Πορτοκάλι", "1 medium", "1 μέτριο"},
    {"Pears, raw", "fruit", "Pear", "Αχλάδι", "1/2 large", "1/2 μεγάλο"},
    {"Peaches, yellow, raw", "fruit", "Peach", "Ροδάκινο", "1 medium", "1 μέτριο"},
    {"Grapes, raw", "fruit", "Grapes", "Σταφύλι", "15 grapes", "15 ρώγες"},
    {"Strawberries, raw", "fruit", "Strawberries", "Φράουλες", "1 1/4 cup", "1 1/4 φλιτζάνι"},
    {"Watermelon, raw", "fruit", "Watermelon", "Καρπούζι", "1 1/4 cup", "1 1/4 φλιτζάνι"},
    {"Raisins", "fruit", "Raisins", "Σταφίδες", "2 tbsp", "2 κ.σ."},
    {"Milk, lowfat, fluid, 1% milkfat, with added vitamin A and vitamin D", "milk",
     "Milk, 1% fat", "Γάλα 1%", "1 cup", "1 φλιτζάνι"},
    {"Milk, reduced fat (2%)", "milk", "Milk, 2% fat", "Γάλα 2%", "1 cup", "1 φλιτζάνι"},
    {"Yogurt, plain, low fat", "milk", "Yogurt, low fat", "Γιαούρτι χαμηλών λιπαρών", "3/4 cup",
     "3/4 φλιτζάνι"},
    {"Spinach, raw", "vegetables", "Spinach, raw", "Σπανάκι, ωμό", "4 cups", "4 φλιτζάνια"},
    {"Tomatoes, red, ripe, raw, year round average", "vegetables", "Tomato", "Ντομάτα",
     "1 medium", "1 μέτρια"},
    {"Cucumber, peeled, raw", "vegetables", "Cucumber", "Αγγούρι", "2 cups", "2 φλιτζάνια"},
    {"Lettuce, cos or romaine, raw", "vegetables", "Romaine lettuce", "Μαρούλι", "3 cups",
     "3 φλιτζάνια"},
    {"Broccoli, cooked, boiled, drained, without salt", "vegetables", "Broccoli, cooked",
     "Μπρόκολο, βρασμένο", "1/2 cup", "1/2 φλιτζάνι"},
    {"Carrots, raw", "vegetables", "Carrot", "Καρότο", "1/2 cup", "1/2 φλιτζάνι"},
    {"Peppers, sweet, green, raw", "vegetables", "Green pepper", "Πιπεριά πράσινη", "3/4 cup",
     "3/4 φλιτζάνι"},
    {"Squash, summer, zucchini, includes skin, cooked, boiled, drained, without salt",
     "vegetables", "Zucchini, cooked", "Κολοκυθάκια, βρασμένα", "1 cup", "1 φλιτζάνι"},
    {"Chicken, broilers or fryers, breast, meat only, cooked, roasted", "meat_lean",
     "Chicken breast, cooked", "Στήθος κοτόπουλου, ψημένο", nil, nil},
    {"Fish, cod, Pacific, cooked", "meat_lean", "Cod, cooked", "Μπακαλιάρος, μαγειρεμένος", nil,
     nil},
    {"Turkey breast, sliced, prepackaged", "meat_lean", "Turkey breast, sliced",
     "Γαλοπούλα, φέτες", nil, nil},
    {"Cheese, cottage, low fat", "meat_lean", "Cottage cheese, low fat", "Κότατζ χαμηλών λιπαρών",
     "1/4 cup", "1/4 φλιτζάνι"},
    {"Egg, whole, cooked, hard-boiled", "meat_medium", "Egg, boiled", "Αυγό βραστό", "1 egg",
     "1 αυγό"},
    {"Fish, salmon, pink, cooked, dry heat", "meat_medium", "Salmon, cooked",
     "Σολομός, μαγειρεμένος", nil, nil},
    {"Beef, ground, unspecified fat content, cooked", "meat_medium", "Minced beef, cooked",
     "Κιμάς μοσχαρίσιος, μαγειρεμένος", nil, nil},
    {"Cheese, feta", "meat_high", "Feta", "Φέτα", nil, nil},
    {"Oil, olive, salad or cooking", "fat", "Olive oil", "Ελαιόλαδο", "1 tsp", "1 κ.γ."},
    {"Olives, ripe, Kalamata, canned or bottled", "fat", "Kalamata olives", "Ελιές Καλαμών",
     "8 olives", "8 ελιές"},
    {"Nuts, almonds", "fat", "Almonds", "Αμύγδαλα", "6 almonds", "6 αμύγδαλα"},
    {"Nuts, walnuts, english", "fat", "Walnuts", "Καρύδια", "2 halves", "2 μισά"},
    {"Avocado, raw", "fat", "Avocado", "Αβοκάντο", "2 tbsp", "2 κ.σ."},
    {"Tahini", "fat", "Tahini", "Ταχίνι", "2 tsp", "2 κ.γ."},
    {"Butter, salted", "fat", "Butter", "Βούτυρο", "1 tsp", "1 κ.γ."}
  ]

  @doc "The exchange groups, in display order."
  def groups, do: @groups

  @doc "The group keys, in display order."
  def group_keys, do: Enum.map(@groups, & &1.key)

  @doc "One group's definition, or nil."
  def group(key), do: Enum.find(@groups, &(&1.key == key))

  # ── Foods ───────────────────────────────────────────────────────────────────

  @doc "All curated foods with their ingredient, as `%{group_key => [food]}` in position order."
  def foods_by_group do
    ExchangeFood
    |> order_by([f], asc: f.position, asc: f.id)
    |> preload(:ingredient)
    |> Repo.all()
    |> Enum.group_by(& &1.group)
  end

  @doc """
  Adds `ingredient_id` to `group` with its computed portion. Returns
  `{:error, :no_nutrients}` when the ingredient lacks the group's anchor
  nutrient (no portion can be computed).
  """
  def add_food(ingredient_id, group, attrs \\ %{}) do
    case portion_g(ingredient_id, group) do
      nil ->
        {:error, :no_nutrients}

      grams ->
        position =
          (Repo.one(from(f in ExchangeFood, where: f.group == ^group, select: max(f.position))) ||
             0) + 1

        base = %{
          "ingredient_id" => ingredient_id,
          "group" => group,
          "portion_g" => grams,
          "position" => position
        }

        extra =
          Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
          |> Map.take(~w(name_en name_el measure_en measure_el))

        %ExchangeFood{}
        |> ExchangeFood.changeset(Map.merge(base, extra))
        |> Repo.insert()
    end
  end

  @doc "Updates a food's household measures."
  def update_food(%ExchangeFood{} = food, attrs) do
    food
    |> ExchangeFood.changeset(
      Map.take(attrs, ["measure_en", "measure_el", :measure_en, :measure_el])
    )
    |> Repo.update()
  end

  @doc "Removes a food from its group."
  def delete_food(id) do
    case Repo.get(ExchangeFood, id) do
      nil -> {:error, :not_found}
      food -> Repo.delete(food)
    end
  end

  @doc "Ingredients whose name contains `term` (shortest names first), for the curation page."
  def search_ingredients(term) when is_binary(term) do
    case String.trim(term) do
      t when byte_size(t) < 2 ->
        []

      t ->
        Repo.all(
          from(i in Ingredient,
            where: ilike(i.name, ^"%#{t}%"),
            order_by: [asc: fragment("length(?)", i.name)],
            limit: 8,
            select: %{id: i.id, name: i.name}
          )
        )
    end
  end

  @doc """
  The foods of the given groups for printing: names in `locale` where a
  translation exists. `[%{group: key, foods: [%{name, portion_g, measure_en, measure_el}]}]`.
  """
  def lists_for(group_keys, locale \\ nil) do
    by_group = foods_by_group()
    ids = for g <- group_keys, f <- Map.get(by_group, g, []), do: f.ingredient_id

    names =
      locale
      |> Mehungry.Languages.Locale.data_codes()
      |> Enum.reverse()
      |> Enum.reduce(%{}, fn code, acc ->
        Map.merge(acc, Mehungry.Food.Localization.ingredient_display_names(ids, code))
      end)

    for g <- group_keys, foods = Map.get(by_group, g, []), foods != [] do
      %{
        group: g,
        foods:
          Enum.map(foods, fn f ->
            %{
              name: display_name(f, locale, Map.get(names, f.ingredient_id)),
              portion_g: f.portion_g,
              measure_en: f.measure_en,
              measure_el: f.measure_el
            }
          end)
      }
    end
  end

  @doc """
  Loads the starter list: each name is matched exactly, else as the shortest
  ingredient name starting with it. Foods already in their group are skipped.
  Returns `{added, missing_names}`.
  """
  def seed_starter do
    Enum.reduce(@starter, {0, []}, fn {name, group, name_en, name_el, en, el}, {added, missing} ->
      case find_ingredient(name) do
        nil ->
          {added, [name | missing]}

        %Ingredient{id: id} ->
          attrs = %{name_en: name_en, name_el: name_el, measure_en: en, measure_el: el}

          case add_food(id, group, attrs) do
            {:ok, _} -> {added + 1, missing}
            {:error, :no_nutrients} -> {added, [name | missing]}
            {:error, _already_there} -> {added, missing}
          end
      end
    end)
    |> then(fn {added, missing} -> {added, Enum.reverse(missing)} end)
  end

  # The curated short name in the reader's language, else a catalogue
  # translation, else the English short name, else the ingredient's own name.
  defp display_name(food, locale, translated) do
    greek? = locale in ["el", "Gr"]

    cond do
      greek? and present?(food.name_el) -> food.name_el
      greek? and present?(translated) -> translated
      present?(food.name_en) -> food.name_en
      true -> food.ingredient.name
    end
  end

  defp present?(v), do: is_binary(v) and String.trim(v) != ""

  defp find_ingredient(name) do
    Repo.one(from(i in Ingredient, where: i.name == ^name, limit: 1)) ||
      Repo.one(
        from(i in Ingredient,
          where: ilike(i.name, ^"#{name}%"),
          order_by: [asc: fragment("length(?)", i.name)],
          limit: 1
        )
      )
  end

  @doc """
  The grams of an ingredient that make one exchange of `group`, rounded (to
  the gram under 20 g, else to 5 g); nil without the anchor nutrient.
  """
  def portion_g(ingredient_id, group_key) do
    with %{anchor: anchor, anchor_g: anchor_g} <- group(group_key),
         per_100 when is_number(per_100) and per_100 > 0 <-
           nutrient_per_100g(ingredient_id, Map.fetch!(@nutrient_names, anchor)) do
      round_portion(anchor_g / (per_100 / 100))
    else
      _ -> nil
    end
  end

  defp nutrient_per_100g(ingredient_id, name) do
    Repo.one(
      from(i in "ingredient_nutrients",
        join: n in "nutrients",
        on: n.id == i.nutrient_id,
        where: i.ingredient_id == ^ingredient_id and n.name == ^name,
        select: i.amount,
        limit: 1
      )
    )
  end

  defp round_portion(g) when g < 20, do: max(round(g), 1) * 1.0
  defp round_portion(g), do: round(g / 5) * 5.0

  # ── A client's daily exchanges ───────────────────────────────────────────────

  @doc """
  Normalizes a submitted plan (`%{"starch" => "6", …}`): known groups only,
  numbers in half steps from 0 to 30; zero/blank groups dropped.
  """
  def normalize_plan(params) when is_map(params) do
    for key <- group_keys(),
        value = parse_count(Map.get(params, key)),
        value > 0,
        into: %{},
        do: {key, value}
  end

  def normalize_plan(_), do: %{}

  defp parse_count(nil), do: 0

  defp parse_count(v) when is_number(v), do: clamp(v)

  defp parse_count(v) when is_binary(v) do
    case Float.parse(String.replace(String.trim(v), ",", ".")) do
      {n, _} -> clamp(n)
      :error -> 0
    end
  end

  defp clamp(n), do: (min(max(n, 0), 30) * 2) |> round() |> Kernel./(2)

  @doc "The day's kcal, carbs, protein and fat a plan adds up to."
  def totals(plan) when is_map(plan) do
    Enum.reduce(@groups, %{kcal: 0, carbs: 0, protein: 0, fat: 0}, fn g, acc ->
      n = Map.get(plan, g.key, 0)

      %{
        kcal: acc.kcal + n * g.kcal,
        carbs: acc.carbs + n * g.carbs,
        protein: acc.protein + n * g.protein,
        fat: acc.fat + n * g.fat
      }
    end)
  end

  def totals(_), do: totals(%{})
end
