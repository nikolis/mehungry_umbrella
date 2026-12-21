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
  alias Mehungry.Food.{ExchangeFood, ExchangeFoodOverride, Ingredient}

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

  # A starter list: {USDA name or name prefix (or a list of them, first found
  # wins), group, name_en, name_el, measure_en, measure_el}.
  @starter [
    {"Bread, white", "starch", "White bread", "Ψωμί λευκό", "1 slice", "1 φέτα"},
    {"Bread, whole wheat", "starch", "Whole-wheat bread", "Ψωμί ολικής άλεσης", "1 slice",
     "1 φέτα"},
    {"Bread, pita", "starch", "Pita bread", "Πίτα", nil, nil},
    {"Crackers, rusk toast", "starch", "Rusk", "Παξιμάδι", nil, nil},
    {"Rice, white, cooked, no added fat", "starch", "Rice, cooked", "Ρύζι, μαγειρεμένο",
     "1/3 cup", nil},
    {"Pasta, cooked", "starch", "Pasta, cooked", "Ζυμαρικά, μαγειρεμένα", "1/3 cup", nil},
    {"Oats, raw", "starch", "Oats", "Βρώμη", "3 tbsp", "3 κ.σ."},
    {"Potatoes, boiled, cooked in skin, flesh", "starch", "Potato, boiled", "Πατάτα βραστή", nil,
     nil},
    {"Lentils, mature seeds, cooked, boiled, without salt", "starch", "Lentils, cooked",
     "Φακές, βρασμένες", "1/3 cup", nil},
    {"Chickpeas (garbanzo beans, bengal gram), mature seeds, cooked, boiled, without salt",
     "starch", "Chickpeas, cooked", "Ρεβίθια, βρασμένα", "1/3 cup", nil},
    {"Beans, white, mature seeds, cooked, boiled, without salt", "starch", "White beans, cooked",
     "Φασόλια, βρασμένα", "1/3 cup", nil},
    {"Apples, raw", "fruit", "Apple", "Μήλο", "1 small", "1 μικρό"},
    {"Bananas, raw", "fruit", "Banana", "Μπανάνα", "1/2", "1/2"},
    {"Oranges, raw", "fruit", "Orange", "Πορτοκάλι", "1 medium", "1 μέτριο"},
    {"Pears, raw", "fruit", "Pear", "Αχλάδι", "1/2 large", "1/2 μεγάλο"},
    {"Peaches, yellow, raw", "fruit", "Peach", "Ροδάκινο", "1 medium", "1 μέτριο"},
    {"Grapes, raw", "fruit", "Grapes", "Σταφύλι", "15 grapes", "15 ρώγες"},
    {"Strawberries, raw", "fruit", "Strawberries", "Φράουλες", "1 1/4 cup", nil},
    {"Watermelon, raw", "fruit", "Watermelon", "Καρπούζι", "1 1/4 cup", nil},
    {"Raisins", "fruit", "Raisins", "Σταφίδες", "2 tbsp", "2 κ.σ."},
    # Milk group (7-C): Greek dairy at household portions — a glass (250 ml) of
    # milk or kefir, a pot (200 g) of yogurt — set by `@conventions`, not by
    # carbohydrate (strained yogurt would be ~300 g). The printout notes what
    # each portion really holds (`portion_macros/2`).
    {"Milk, reduced fat (2%)", "milk", "Milk, semi-skimmed", "Γάλα ημιαποβουτυρωμένο", nil, nil},
    {"Milk, lowfat, fluid, 1% milkfat, with added vitamin A and vitamin D", "milk",
     "Milk, 1% fat", "Γάλα 1%", nil, nil},
    {"Milk, lactose free, low fat (1%)", "milk", "Milk, lactose-free", "Γάλα χωρίς λακτόζη", nil,
     nil},
    {"Yogurt, Greek, plain, lowfat", "milk", "Strained yogurt 2%", "Γιαούρτι στραγγιστό 2%", nil,
     nil},
    {"Yogurt, Greek, plain, nonfat", "milk", "Strained yogurt 0%", "Γιαούρτι στραγγιστό 0%", nil,
     nil},
    {"Yogurt, plain, low fat", "milk", "Yogurt, low fat", "Γιαούρτι χαμηλών λιπαρών", nil, nil},
    {"Kefir", "milk", "Kefir", "Κεφίρ", nil, nil},
    {"Spinach, raw", "vegetables", "Spinach, raw", "Σπανάκι, ωμό", "1 cup", "1 φλιτζάνι"},
    {"Tomatoes, red, ripe, raw, year round average", "vegetables", "Tomato", "Ντομάτα",
     "1 medium", "1 μέτρια"},
    {"Cucumber, peeled, raw", "vegetables", "Cucumber", "Αγγούρι", "2 cups", nil},
    {"Lettuce, cos or romaine, raw", "vegetables", "Romaine lettuce", "Μαρούλι", "1 cup",
     "1 φλιτζάνι"},
    {"Broccoli, cooked, boiled, drained, without salt", "vegetables", "Broccoli, cooked",
     "Μπρόκολο, βρασμένο", "1/2 cup", nil},
    {"Carrots, raw", "vegetables", "Carrot", "Καρότο", "1/2 cup", nil},
    {"Peppers, sweet, green, raw", "vegetables", "Green pepper", "Πιπεριά πράσινη", "3/4 cup",
     nil},
    {"Squash, summer, zucchini, includes skin, cooked, boiled, drained, without salt",
     "vegetables", "Zucchini, cooked", "Κολοκυθάκια, βρασμένα", "1 cup", nil},
    {"Chicken, broilers or fryers, breast, meat only, cooked, roasted", "meat_lean",
     "Chicken breast, cooked", "Στήθος κοτόπουλου, ψημένο", nil, nil},
    {"Fish, cod, Pacific, cooked", "meat_lean", "Cod, cooked", "Μπακαλιάρος, μαγειρεμένος", nil,
     nil},
    {"Turkey breast, sliced, prepackaged", "meat_lean", "Turkey breast, sliced",
     "Γαλοπούλα, φέτες", nil, nil},
    {"Cheese, cottage, low fat", "meat_lean", "Cottage cheese, low fat", "Κότατζ χαμηλών λιπαρών",
     "1/4 cup", nil},
    # Legumes as a protein exchange too (6-B): a portion with 7 g protein also
    # carries about one starch exchange of carbohydrate, so the name says so.
    {"Lentils, mature seeds, cooked, boiled, without salt", "meat_lean",
     "Lentils, cooked (+1 starch)", "Φακές, βρασμένες (+1 άμυλο)", "1/2 cup", nil},
    {"Chickpeas (garbanzo beans, bengal gram), mature seeds, cooked, boiled, without salt",
     "meat_lean", "Chickpeas, cooked (+1 starch)", "Ρεβίθια, βρασμένα (+1 άμυλο)", "1/2 cup",
     nil},
    {"Beans, white, mature seeds, cooked, boiled, without salt", "meat_lean",
     "White beans, cooked (+1 starch)", "Φασόλια, βρασμένα (+1 άμυλο)", "1/2 cup", nil},
    {"Egg, whole, cooked, hard-boiled", "meat_medium", "Egg, boiled", "Αυγό βραστό", "1 egg",
     "1 αυγό"},
    {"Fish, salmon, pink, cooked, dry heat", "meat_medium", "Salmon, cooked",
     "Σολομός, μαγειρεμένος", nil, nil},
    {"Beef, ground, unspecified fat content, cooked", "meat_medium", "Minced beef, cooked",
     "Κιμάς μοσχαρίσιος, μαγειρεμένος", nil, nil},
    {"Cheese, feta", "meat_high", "Feta", "Φέτα", nil, nil},
    {"Cheese, gruyere", "meat_high", "Graviera", "Γραβιέρα", nil, nil},
    {"Oil, olive, salad or cooking", "fat", "Olive oil", "Ελαιόλαδο", "1 tsp", "1 κ.γ."},
    {["Olives, ripe, Kalamata, canned or bottled", "Olives, black"], "fat", "Kalamata olives",
     "Ελιές Καλαμών", "8 olives", "8 ελιές"},
    {"Nuts, almonds", "fat", "Almonds", "Αμύγδαλα", "6 almonds", "6 αμύγδαλα"},
    {"Nuts, walnuts, english", "fat", "Walnuts", "Καρύδια", "4 halves", "4 μισά"},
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

  @doc """
  All curated foods with their ingredient, as `%{group_key => [food]}` in
  position order. With a `professional_id`, that practice's own portions
  replace the standard ones (the standard kept in `food.standard`) and a food
  whose name repeats one above it in its group is left out (5-G: two "Feta").
  """
  def foods_by_group(professional_id \\ nil, opts \\ []) do
    overrides = overrides_for(professional_id)
    hidden = for {id, %{hidden: true}} <- overrides, into: MapSet.new(), do: id

    ExchangeFood
    |> where_visible(professional_id)
    |> order_by([f], asc: f.position, asc: f.id)
    |> preload(:ingredient)
    |> Repo.all()
    # A practice's removed foods (8-G) are left out, unless the caller lists
    # them to offer "Restore" (`include_hidden: true`, marked `hidden: true`).
    |> Enum.flat_map(fn f ->
      cond do
        not MapSet.member?(hidden, f.id) -> [apply_override(f, Map.get(overrides, f.id))]
        opts[:include_hidden] -> [Map.put(f, :hidden, true)]
        true -> []
      end
    end)
    |> Enum.group_by(& &1.group)
    |> then(fn by_group ->
      if professional_id,
        do: Map.new(by_group, fn {g, fs} -> {g, unique_names(fs)} end),
        else: by_group
    end)
  end

  @doc """
  Foods of a group whose name repeats one above them (same short name, or same
  catalogue name), for the curation page to point out.
  """
  def duplicate_ids(foods) do
    {_seen, dups} =
      Enum.reduce(foods, {MapSet.new(), []}, fn f, {seen, dups} ->
        keys = name_keys(f)

        if Enum.any?(keys, &MapSet.member?(seen, &1)),
          do: {Enum.into(keys, seen), [f.id | dups]},
          else: {Enum.into(keys, seen), dups}
      end)

    MapSet.new(dups)
  end

  defp unique_names(foods) do
    dups = duplicate_ids(foods)
    Enum.reject(foods, &MapSet.member?(dups, &1.id))
  end

  defp name_keys(f) do
    [f.name_en, f.name_el, f.ingredient && f.ingredient.name]
    |> Enum.filter(&present?/1)
    |> Enum.map(
      &(&1
        |> String.downcase()
        |> Mehungry.Food.Allergens.strip_accents()
        |> String.trim())
    )
  end

  # The standard list, plus a practice's own foods for that practice (8-G).
  defp where_visible(query, nil), do: where(query, [f], is_nil(f.professional_id))

  defp where_visible(query, professional_id),
    do: where(query, [f], is_nil(f.professional_id) or f.professional_id == ^professional_id)

  @doc """
  Takes a standard food off a practice's lists and printouts, or brings it back
  (8-G). The practice's own portion for it, if any, is kept.
  """
  def set_practice_hidden(professional_id, exchange_food_id, hidden?) do
    existing =
      Repo.get_by(ExchangeFoodOverride,
        professional_id: professional_id,
        exchange_food_id: exchange_food_id
      ) || %ExchangeFoodOverride{}

    existing
    |> ExchangeFoodOverride.changeset(%{
      "professional_id" => professional_id,
      "exchange_food_id" => exchange_food_id,
      "hidden" => hidden?
    })
    |> Repo.insert_or_update()
  end

  @doc """
  Adds `ingredient_id` to `group` on `professional_id`'s own lists only (8-G),
  with its computed portion — as `add_food/3` does for the standard list.
  """
  def add_practice_food(professional_id, ingredient_id, group) do
    add_food(ingredient_id, group, %{"professional_id" => professional_id})
  end

  @doc "Removes one of a practice's own foods. `{:error, :not_found}` for any other."
  def delete_practice_food(professional_id, id) do
    case Repo.get_by(ExchangeFood, id: id, professional_id: professional_id) do
      nil -> {:error, :not_found}
      food -> Repo.delete(food)
    end
  end

  defp overrides_for(nil), do: %{}

  defp overrides_for(professional_id) do
    ExchangeFoodOverride
    |> where([o], o.professional_id == ^professional_id)
    |> Repo.all()
    |> Map.new(&{&1.exchange_food_id, &1})
  end

  defp apply_override(food, nil), do: food

  defp apply_override(food, %ExchangeFoodOverride{} = o) do
    standard = %{
      portion_g: food.portion_g,
      measure_en: food.measure_en,
      measure_el: food.measure_el
    }

    %{
      food
      | portion_g: o.portion_g || food.portion_g,
        measure_en: if(present?(o.measure_en), do: o.measure_en, else: food.measure_en),
        measure_el: if(present?(o.measure_el), do: o.measure_el, else: food.measure_el),
        standard: standard
    }
  end

  @doc """
  A practice's own portion for a food (`portion_g`, `measure_en`,
  `measure_el`); blank fields keep the standard. Replaces an earlier one.
  """
  def set_practice_portion(professional_id, exchange_food_id, attrs) do
    attrs =
      attrs
      |> Map.new(fn {k, v} -> {to_string(k), v} end)
      |> Map.take(~w(portion_g measure_en measure_el))
      |> Map.new(fn {k, v} ->
        {k, if(is_binary(v), do: blank_to_nil(String.trim(v)), else: v)}
      end)
      |> Map.update("portion_g", nil, &parse_grams/1)

    existing =
      Repo.get_by(ExchangeFoodOverride,
        professional_id: professional_id,
        exchange_food_id: exchange_food_id
      ) || %ExchangeFoodOverride{}

    existing
    |> ExchangeFoodOverride.changeset(
      Map.merge(attrs, %{
        "professional_id" => professional_id,
        "exchange_food_id" => exchange_food_id
      })
    )
    |> Repo.insert_or_update()
  end

  @doc "Back to the standard portion for this practice."
  def reset_practice_portion(professional_id, exchange_food_id) do
    from(o in ExchangeFoodOverride,
      where: o.professional_id == ^professional_id and o.exchange_food_id == ^exchange_food_id
    )
    |> Repo.delete_all()

    :ok
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(v), do: v

  defp parse_grams(nil), do: nil
  defp parse_grams(n) when is_number(n), do: n * 1.0

  defp parse_grams(v) when is_binary(v) do
    case Float.parse(String.replace(v, ",", ".")) do
      {n, _} -> n
      :error -> nil
    end
  end

  @doc """
  Adds `ingredient_id` to `group` with its computed portion. Returns
  `{:error, :no_nutrients}` when the ingredient lacks the group's anchor
  nutrient (no portion can be computed).
  """
  def add_food(ingredient_id, group, attrs \\ %{}) do
    case standard_portion(ingredient_id, group) do
      nil ->
        {:error, :no_nutrients}

      {grams, measures} ->
        attrs = Map.merge(measures, attrs, fn _k, rule, given -> given || rule end)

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
          |> Map.take(~w(name_en name_el measure_en measure_el professional_id))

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
  translation exists, with the practice's own portions when `professional_id`
  is given. `[%{group: key, foods: [%{name, portion_g, measure_en, measure_el,
  match_names}]}]` — `match_names` are every name the food goes by, for the
  allergy check (6-A).
  """
  def lists_for(group_keys, locale \\ nil, professional_id \\ nil) do
    by_group = foods_by_group(professional_id)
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
              ingredient_id: f.ingredient_id,
              # A household portion off the group's anchor (7-C): the list says
              # what it really holds.
              household: household_portion?(f.ingredient && f.ingredient.name, g),
              portion_g: f.portion_g,
              measure_en: f.measure_en,
              measure_el: f.measure_el,
              match_names:
                Enum.reject(
                  [
                    f.name_en,
                    f.name_el,
                    f.ingredient && f.ingredient.name,
                    Map.get(names, f.ingredient_id)
                  ],
                  &(&1 in [nil, ""])
                )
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
          {added, [missing_name(name) | missing]}

        %Ingredient{id: id} ->
          attrs = %{name_en: name_en, name_el: name_el, measure_en: en, measure_el: el}

          case add_food(id, group, attrs) do
            {:ok, _} -> {added + 1, missing}
            {:error, :no_nutrients} -> {added, [missing_name(name) | missing]}
            {:error, _already_there} -> {added, missing}
          end
      end
    end)
    |> then(fn {added, missing} -> {added, Enum.reverse(missing)} end)
  end

  defp missing_name(names) when is_list(names), do: hd(names)
  defp missing_name(name), do: name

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

  defp find_ingredient(names) when is_list(names), do: Enum.find_value(names, &find_ingredient/1)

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

  # Where dietetic convention, not the anchor nutrient, sets the portion (5-G):
  # cheese counts as a meat exchange by its usual 30 g, and raw leafy
  # vegetables by volume (1 cup raw) — by carbohydrate alone spinach came out
  # at "4 cups". `{name pattern, group(s), grams, measures}`.
  @conventions [
    # Milk group (7-C): household portions, not the 12 g carbohydrate anchor.
    {~r/^yogurt,/i, ~w(milk), 200, %{measure_en: "1 pot", measure_el: "1 κεσεδάκι"}},
    {~r/^(milk,|kefir)/i, ~w(milk), 250, %{measure_en: "1 glass", measure_el: "1 ποτήρι"}},
    {~r/^cheese,(?!.*(cottage|ricotta))/i, ~w(meat_medium meat_high), 30, %{}},
    {~r/^spinach, raw/i, ~w(vegetables), 30, :cup},
    {~r/^(arugula|kale), raw/i, ~w(vegetables), 20, :cup},
    {~r/^lettuce,.*raw/i, ~w(vegetables), 50, :cup}
  ]

  @doc """
  The standard portion of an ingredient in `group` as `{grams, measures}`: a
  dietetic convention where one applies (see `@conventions`), else computed
  from its anchor nutrient (`portion_g/2`); nil when neither applies.
  """
  def standard_portion(ingredient_id, group_key) do
    name = Repo.one(from(i in Ingredient, where: i.id == ^ingredient_id, select: i.name)) || ""

    case Enum.find(@conventions, fn {re, groups, _, _} ->
           group_key in groups and Regex.match?(re, name)
         end) do
      {_, _, grams, :cup} -> {grams * 1.0, %{measure_en: "1 cup", measure_el: "1 φλιτζάνι"}}
      {_, _, grams, measures} -> {grams * 1.0, measures}
      nil -> with g when is_number(g) <- portion_g(ingredient_id, group_key), do: {g, %{}}
    end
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

  @doc """
  What `grams` of an ingredient really hold, `%{carbs, protein, fat}` in grams
  (rounded), from its per-100 g nutrients — shown next to a household portion
  that doesn't follow its group's anchor (7-C: strained yogurt as one milk
  exchange). Nil for a nutrient the ingredient lacks.
  """
  def portion_macros(ingredient_id, grams) when is_number(grams) do
    Map.new(@nutrient_names, fn {key, name} ->
      amount =
        case nutrient_per_100g(ingredient_id, name) do
          n when is_number(n) -> round(n * grams / 100)
          _ -> nil
        end

      {key, amount}
    end)
  end

  @doc "True when `group`'s portion for this ingredient is a household convention (7-C)."
  def household_portion?(ingredient_name, group_key) when is_binary(ingredient_name) do
    group_key == "milk" and
      Enum.any?(@conventions, fn {re, groups, _, _} ->
        group_key in groups and Regex.match?(re, ingredient_name)
      end)
  end

  def household_portion?(_name, _group), do: false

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

  @doc """
  The grams of a food with `to_portion_g` per exchange that count the same as
  `grams` of one with `from_portion_g` (D-11: a client's swap), rounded as
  portions are.
  """
  def equivalent_grams(grams, from_portion_g, to_portion_g)
      when is_number(grams) and is_number(from_portion_g) and from_portion_g > 0 and
             is_number(to_portion_g) and to_portion_g > 0,
      do: round_portion(grams / from_portion_g * to_portion_g)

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

  @doc "The meals a day's exchanges can be split over, in order."
  def meal_keys, do: Mehungry.History.MealType.ordered()

  @doc """
  A submitted plan with a per-meal split (5-G): `%{"meals" => %{meal => %{group
  => n}}, "day" => %{group => n}}` → `{plan, meals}`. A group with exchanges in
  any meal takes its daily count from their sum; a group split over no meal
  keeps the daily count typed. A flat `%{group => n}` (no split) is a plan
  alone.
  """
  def normalize_split(%{"meals" => meals} = params) when is_map(meals) do
    meals =
      for meal <- meal_keys(),
          counts = normalize_plan(Map.get(meals, meal, %{})),
          counts != %{},
          into: %{},
          do: {meal, counts}

    day = normalize_plan(Map.get(params, "day", %{}))

    plan =
      for key <- group_keys(),
          n = split_sum(meals, key) || Map.get(day, key, 0),
          n > 0,
          into: %{},
          do: {key, min(n, 30.0)}

    {plan, meals}
  end

  def normalize_split(params), do: {normalize_plan(params), %{}}

  @doc "The sum of a group over the meals, or nil when it is in none."
  def split_sum(meals, key) do
    case for({_meal, counts} <- meals, n = Map.get(counts, key), do: n) do
      [] -> nil
      ns -> Enum.sum(ns) * 1.0
    end
  end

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

  @doc """
  The groups whose daily count isn't fully given to meals (10-B), when the day
  is split into meals at all: `[group_key]`. Empty when there's no split, or
  every group's meal counts add up to its daily count.
  """
  def allocation_gaps(plan, meals) when is_map(plan) and is_map(meals) do
    if meals == %{} do
      []
    else
      for {key, n} <- plan,
          is_number(n) and n > 0,
          allocated =
            meals
            |> Map.values()
            |> Enum.map(&(Map.get(&1 || %{}, key) || 0))
            |> Enum.filter(&is_number/1)
            |> Enum.sum(),
          abs(allocated - n) > 0.01,
          do: key
    end
  end

  def allocation_gaps(_plan, _meals), do: []
end
