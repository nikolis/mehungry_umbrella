defmodule Mehungry.Social.RecipeCaption do
  @moduledoc """
  The text of a recipe post on Facebook and Instagram, and the pieces the
  Pinterest pin shares with them.

  Instagram (`network: :instagram`) — the whole recipe, because a caption link
  cannot be clicked and a complete recipe is what people save:

      Greek Salad · Vegan · 20 min
      High in fibre · 250 kcal per serving

      A fresh summer salad

      🛒 Ingredients (2 servings)
      • 2 pieces tomato

      👩‍🍳 Method
      1. Chop everything.

      📊 Per serving: 250 kcal · 5 g protein · 12 g fat · 30 g carbs · 6 g fibre

      Save this for later 📌
      Got your own recipe? Add it at m3hungry.com and get its nutrition calculated.
      Recipe by Maria
      #vegan #greeksalad #m3hungry

  Facebook (`network: :facebook`, the default) — the same without the method;
  the link to the method goes in the first comment (`link_comment/2`), where
  Facebook shows it as a full preview card, and the post points there:

      Full method in the first comment 👇

  ## Rules

    * The first two lines are what shows before "more" and what search reads:
      title, the strongest earned attribute and the time, then up to two more
      attributes and the calories. Attributes come from
      `Mehungry.Social.RecipeFacts` — earned claims only.
    * Labels and fixed sentences follow the post language (`opts[:language]`,
      else the recipe's own; English or Greek).
    * At most 5 hashtags on Instagram (its cap) and 2 on Facebook, taken from the
      recipe's own hashtags, the brand tag last.
    * The two closing sentences rotate by recipe id, so the same recipe always
      gets the same text (the share dialog's preview must equal the post).
    * `opts[:max_length]` caps the length. To fit, the description goes first,
      then the method (replaced by a pointer to the site), then the ingredient
      list is cut short. The first two lines, the nutrition line and the closing
      block (credit included) are always kept.

  The credit line comes from `Mehungry.Social.RecipeCredit`.
  """

  alias Mehungry.Social.{RecipeCredit, RecipeFacts}

  @separator "\n\n"
  @brand_tag "#m3hungry"
  @hashtag_cap %{instagram: 5, tiktok: 5, facebook: 2}
  # A caption link cannot be clicked there, so the post carries the method.
  @no_link_networks [:instagram, :tiktok]

  @text %{
    en: %{
      min: "min",
      kcal_per_serving: "kcal per serving",
      ingredients: "Ingredients",
      servings: "servings",
      method: "Method",
      per_serving: "Per serving",
      protein: "protein",
      fat: "fat",
      carbs: "carbs",
      fiber: "fibre",
      full_method: "Full method",
      first_comment: "Full method in the first comment 👇",
      link_comment: "Full recipe and nutrition 👉",
      method_pointer: "Full method at m3hungry.com",
      high_protein: "High in protein",
      high_fiber: "High in fibre",
      vegan: "Vegan",
      vegetarian: "Vegetarian",
      pescatarian: "Pescatarian",
      dairy_free: "Dairy-free",
      save: ["Save this for later 📌", "Send it to someone who would cook this with you."],
      onboarding: [
        "Got your own recipe? Add it at m3hungry.com and get its nutrition calculated.",
        "Want a week of meals like this? Plan it at m3hungry.com."
      ],
      pin_onboarding:
        "Full recipe and nutrition on m3hungry.com, where you can also build your own recipes and meal plans."
    },
    el: %{
      min: "λεπτά",
      kcal_per_serving: "kcal ανά μερίδα",
      ingredients: "Υλικά",
      servings: "μερίδες",
      method: "Εκτέλεση",
      per_serving: "Ανά μερίδα",
      protein: "πρωτεΐνη",
      fat: "λιπαρά",
      carbs: "υδατάνθρακες",
      fiber: "φυτικές ίνες",
      full_method: "Όλη η συνταγή",
      first_comment: "Όλη η συνταγή στο πρώτο σχόλιο 👇",
      link_comment: "Όλη η συνταγή και η διατροφική της αξία 👉",
      method_pointer: "Όλη η εκτέλεση στο m3hungry.com",
      high_protein: "Πλούσιο σε πρωτεΐνη",
      high_fiber: "Πλούσιο σε φυτικές ίνες",
      vegan: "Vegan",
      vegetarian: "Χορτοφαγικό",
      pescatarian: "Pescatarian",
      dairy_free: "Χωρίς γαλακτοκομικά",
      save: ["Αποθήκευσέ το για αργότερα 📌", "Στείλ' το σε κάποιον που θα του αρέσει."],
      onboarding: [
        "Έχεις δική σου συνταγή; Πρόσθεσέ τη στο m3hungry.com και δες τη διατροφική της αξία.",
        "Θες μια εβδομάδα με τέτοια γεύματα; Φτιάξε το πρόγραμμά σου στο m3hungry.com."
      ],
      pin_onboarding:
        "Όλη η συνταγή και η διατροφική της αξία στο m3hungry.com, όπου φτιάχνεις και δικές σου συνταγές και προγράμματα διατροφής."
    }
  }

  @doc """
  The first comment under a Facebook post of the recipe: a short line and the
  recipe's link, which Facebook shows as a full preview card. `nil` when the
  recipe has no public address. `opts[:language]` as in `build/2`.
  """
  def link_comment(recipe, opts \\ []) do
    facts = %{language: RecipeFacts.language(recipe, opts)}

    case RecipeFacts.url(recipe, :facebook, facts.language) do
      nil -> nil
      url -> "#{t(facts, :link_comment)} #{url}"
    end
  end

  @doc """
  Builds the caption.

    * `:network` — `:facebook` (default), `:instagram` or `:tiktok` (the
      Instagram form: no clickable link there either)
    * `:language` — the post language (see `RecipeFacts.language/2`)
    * `:max_length` — caps the length in characters
    * `:brand` — `false` leaves out everything that promotes m3hungry: the
      invitation to the site, the brand hashtag, and the pointer to the site
      that stands in for a method too long to fit (the method is then dropped).
      For networks that do not allow it (TikTok). The recipe's own credit stays.
  """
  def build(recipe, opts \\ []) do
    network = opts[:network] || :facebook
    brand? = opts[:brand] != false
    facts = RecipeFacts.build(recipe, opts)

    parts = %{
      hook: hook(recipe, facts),
      description: description(recipe),
      ingredients: ingredients_section(recipe, facts),
      method: if(network in @no_link_networks, do: method_section(recipe, facts)),
      nutrients: nutrition_line(facts),
      footer: footer(recipe, facts, network, brand?)
    }

    case opts[:max_length] do
      nil -> join(parts)
      max -> fit(parts, if(brand?, do: t(facts, :method_pointer)), max)
    end
  end

  defp join(parts) do
    [
      parts.hook,
      parts.description,
      parts.ingredients,
      parts.method,
      parts.nutrients,
      parts.footer
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(@separator)
  end

  # Give up the description, then the method, then shorten the ingredient list;
  # whatever still overflows (an absurdly long title) is cut from the end of the
  # body.
  defp fit(parts, method_pointer, max) do
    without_description = %{parts | description: nil}

    without_method = %{
      without_description
      | method: if(parts.method, do: method_pointer)
    }

    cond do
      fits?(parts, max) ->
        join(parts)

      fits?(without_description, max) ->
        join(without_description)

      fits?(without_method, max) ->
        join(without_method)

      true ->
        fixed = join(%{without_method | ingredients: nil})
        budget = max - String.length(fixed) - String.length(@separator)

        without_method
        |> Map.put(:ingredients, truncate(parts.ingredients, budget))
        |> join()
        |> hard_limit(parts.footer, max)
    end
  end

  defp fits?(parts, max), do: String.length(join(parts)) <= max

  defp truncate(nil, _budget), do: nil
  defp truncate(_text, budget) when budget < 20, do: nil

  defp truncate(text, budget) do
    if String.length(text) <= budget, do: text, else: String.slice(text, 0, budget - 1) <> "…"
  end

  defp hard_limit(caption, footer, max) do
    if String.length(caption) <= max do
      caption
    else
      tail = "…" <> @separator <> footer
      String.slice(caption, 0, max - String.length(tail)) <> tail
    end
  end

  # ── shared pieces (also used by the Pinterest pin) ────────────────────────

  @doc """
  The earned attributes as words in the post language, strongest first:
  `["High in protein", "Vegan"]`. Nutrition claims lead, then the diet.
  """
  def attributes(facts), do: Enum.map(facts.claims ++ facts.diets, &t(facts, &1))

  @doc "\"20 min\" in the post language, or nil when the time is unknown."
  def time_label(%{minutes: nil}), do: nil
  def time_label(facts), do: "#{facts.minutes} #{t(facts, :min)}"

  @doc "\"250 kcal per serving\" in the post language, or nil when unknown."
  def kcal_label(%{per_serving: %{kcal: kcal}} = facts) when is_number(kcal),
    do: "#{round(kcal)} #{t(facts, :kcal_per_serving)}"

  def kcal_label(_facts), do: nil

  @doc """
  The first two lines of a post: title, strongest attribute and time, then up
  to two more attributes and the calories.
  """
  def hook(recipe, facts) do
    {lead, rest} = Enum.split(attributes(facts), 1)

    line1 = dotted([present(Map.get(recipe, :title))] ++ lead ++ [time_label(facts)])
    line2 = dotted(Enum.take(rest, 2) ++ [kcal_label(facts)])

    [line1, line2] |> Enum.reject(&(&1 == "")) |> Enum.join("\n")
  end

  @doc """
  The recipe's description as post text: hashtags written in it are taken out
  (a trailing run is dropped, one inside a sentence keeps its word), so they
  don't count against a network's hashtag cap. nil when there is nothing left.
  """
  def description(recipe) do
    case Map.get(recipe, :description) do
      desc when is_binary(desc) ->
        desc
        |> String.replace(~r/(\s*#[\p{L}\p{N}_-]+)+\s*$/u, "")
        |> String.replace(~r/#(?=[\p{L}\p{N}])/u, "")
        |> String.trim()
        |> present()

      _ ->
        nil
    end
  end

  @doc "One line per ingredient (\"2 pieces tomato\"), skipping rows that are not loaded."
  def ingredient_lines(recipe) do
    recipe
    |> loaded_list(:recipe_ingredients)
    |> Enum.reject(fn ri ->
      not_loaded?(Map.get(ri, :ingredient)) or not_loaded?(Map.get(ri, :measurement_unit))
    end)
    |> Enum.map(fn ri ->
      [format_qty(ri.quantity), Mehungry.Food.RecipeIngredient.unit_label(ri), ri.ingredient.name]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join(" ")
    end)
  end

  @doc "One line per step, each collapsed to a single line."
  def step_lines(recipe) do
    recipe
    |> loaded_list(:steps)
    |> Enum.map(fn step ->
      (present(Map.get(step, :description)) || present(Map.get(step, :title)) || "")
      |> String.replace(~r/\s+/u, " ")
      |> String.trim()
    end)
    |> Enum.reject(&(&1 == ""))
  end

  @doc """
  "Per serving: 250 kcal · 5 g protein · …" in the post language, or nil when
  the per-serving numbers are unknown.
  """
  def nutrition_line(%{per_serving: nil}), do: nil

  def nutrition_line(%{per_serving: per} = facts) do
    values =
      [per.kcal && "#{round(per.kcal)} kcal"] ++
        for {key, label} <- [protein_g: :protein, fat_g: :fat, carbs_g: :carbs, fiber_g: :fiber],
            amount = per[key],
            do: "#{format_amount(amount)} g #{t(facts, label)}"

    "📊 #{t(facts, :per_serving)}: " <> dotted(values)
  end

  @doc "The sentence a pin closes its opening with: where the recipe lives and what else is there."
  def pin_onboarding(facts), do: t(facts, :pin_onboarding)

  @doc "\"Ingredients\" / \"Method\" in the post language."
  def label(facts, key) when key in [:ingredients, :method], do: t(facts, key)

  # ── sections ──────────────────────────────────────────────────────────────

  defp ingredients_section(recipe, facts) do
    label =
      case facts.servings do
        nil -> "🛒 #{t(facts, :ingredients)}"
        n -> "🛒 #{t(facts, :ingredients)} (#{n} #{t(facts, :servings)})"
      end

    case ingredient_lines(recipe) do
      [] -> nil
      lines -> label <> "\n" <> Enum.map_join(lines, "\n", &("• " <> &1))
    end
  end

  defp method_section(recipe, facts) do
    case step_lines(recipe) do
      [] ->
        nil

      lines ->
        numbered =
          lines |> Enum.with_index(1) |> Enum.map_join("\n", fn {line, i} -> "#{i}. #{line}" end)

        "👩‍🍳 #{t(facts, :method)}\n" <> numbered
    end
  end

  # The call to action, the onboarding sentence, the credit (author, or source +
  # licence for an imported recipe) and the hashtags. Never trimmed, so the
  # credit always travels.
  defp footer(recipe, facts, network, brand?) do
    [
      call_to_action(recipe, facts, network),
      if(brand?, do: rotate(t(facts, :onboarding), div(seed(recipe), 2))),
      RecipeCredit.text(recipe),
      hashtags_line(facts, network, brand?)
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n")
  end

  defp call_to_action(recipe, facts, network) when network in @no_link_networks,
    do: rotate(t(facts, :save), seed(recipe))

  # On Facebook the link goes in the first comment (see `link_comment/2`), where
  # it shows as a full preview card; the post itself points there.
  defp call_to_action(recipe, facts, :facebook) do
    if RecipeFacts.url(recipe, :facebook, facts.language), do: t(facts, :first_comment)
  end

  defp call_to_action(recipe, facts, network) do
    case RecipeFacts.url(recipe, network, facts.language) do
      nil -> nil
      url -> "#{t(facts, :full_method)}: #{url}"
    end
  end

  defp hashtags_line(facts, network, brand?) do
    cap = Map.get(@hashtag_cap, network, 2)
    brand_tag = if brand?, do: [@brand_tag], else: []

    facts.hashtags
    |> Enum.reject(&(not brand? and "#" <> String.downcase(&1) == @brand_tag))
    |> Enum.take(cap - length(brand_tag))
    |> Enum.map(&("#" <> &1))
    |> Kernel.++(brand_tag)
    |> Enum.join(" ")
  end

  defp seed(recipe) do
    case Map.get(recipe, :id) do
      id when is_integer(id) -> id
      _ -> 0
    end
  end

  defp rotate(variants, n), do: Enum.at(variants, rem(n, length(variants)))

  # ── helpers ───────────────────────────────────────────────────────────────

  defp t(%{language: language}, key), do: @text |> Map.fetch!(language) |> Map.fetch!(key)

  defp dotted(items), do: items |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" · ")

  defp present(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp present(_value), do: nil

  defp loaded_list(recipe, key) do
    case Map.get(recipe, key) do
      list when is_list(list) -> list
      _ -> []
    end
  end

  defp not_loaded?(value), do: is_struct(value, Ecto.Association.NotLoaded)

  defp format_qty(nil), do: ""

  defp format_qty(qty) when is_float(qty) do
    if qty == Float.round(qty, 0),
      do: qty |> trunc() |> to_string(),
      else: qty |> Float.round(1) |> to_string()
  end

  defp format_qty(qty), do: to_string(qty)

  # Whole grams from 10 up; one decimal below, without a trailing ".0".
  defp format_amount(amount) when amount >= 10, do: amount |> round() |> to_string()

  defp format_amount(amount) do
    rounded = Float.round(amount * 1.0, 1)
    if rounded == trunc(rounded), do: to_string(trunc(rounded)), else: to_string(rounded)
  end
end
