defmodule MehungryWeb.SpeciesNutritionText do
  @moduledoc """
  The two prose sentences under a food page's "Full Nutrition Breakdown"
  heading, in the page's language.

  The facts (which sugars lead, whether the fat is mostly unsaturated, the six
  notable micronutrients) come from `Mehungry.Food.SpeciesNutritionSummary`,
  which is in the core app and so has no Gettext. This module only words them.
  In English the output equals the core `composition_summary/2` and
  `micronutrient_summary/2` (which `/api/v1` still serves).
  """
  use Gettext, backend: MehungryWeb.Gettext

  alias Mehungry.Food.SpeciesNutritionSummary, as: Summary
  alias MehungryWeb.NutrientLabels

  @doc "The sugar-makeup / fat-quality sentence(s) for `name`, or nil."
  def composition_summary(name, tree) do
    facts = Summary.composition_facts(tree)

    [sugar_sentence(name, facts.sugar), fat_sentence(facts.fat)]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> nil
      sentences -> Enum.join(sentences, " ")
    end
  end

  @doc "The notable-micronutrients sentence for `name`, or nil."
  def micronutrient_summary(name, tree) do
    case Summary.micronutrient_facts(tree) do
      [] ->
        nil

      facts ->
        phrases =
          Enum.map(facts, fn %{amount: amount, unit: unit} = fact ->
            unit_suffix = if unit != "", do: " #{unit}", else: ""

            # "0.200 mg iron" — a template so a language can put the name first.
            gettext("%{amount} %{nutrient}",
              amount: Summary.format_amount(amount) <> unit_suffix,
              nutrient: micronutrient_name(fact)
            )
          end)

        gettext("Per 100 g, %{food} also provides %{nutrients}.",
          food: name,
          nutrients: join_and(phrases)
        )
    end
  end

  defp sugar_sentence(_name, nil), do: nil

  defp sugar_sentence(name, %{amount: amount, mostly_sugar: mostly_sugar, leading: leading}) do
    amount = Summary.format_amount(amount)
    sugars = leading |> Enum.map(&prose_name(NutrientLabels.translate_name(&1))) |> join_and()

    case {mostly_sugar, leading} do
      {true, []} ->
        gettext("Per 100 g, %{food}'s carbohydrate is almost entirely sugar (%{amount} g).",
          food: name,
          amount: amount
        )

      {true, _} ->
        gettext(
          "Per 100 g, %{food}'s carbohydrate is almost entirely sugar (%{amount} g, led by %{sugars}).",
          food: name,
          amount: amount,
          sugars: sugars
        )

      {false, []} ->
        gettext("Per 100 g, %{food} contains %{amount} g of total sugars.",
          food: name,
          amount: amount
        )

      {false, _} ->
        gettext("Per 100 g, %{food} contains %{amount} g of total sugars, led by %{sugars}.",
          food: name,
          amount: amount,
          sugars: sugars
        )
    end
  end

  defp fat_sentence(:unsaturated), do: gettext("Its fat is mostly unsaturated.")
  defp fat_sentence(:saturated), do: gettext("Its fat is mostly saturated.")
  defp fat_sentence(nil), do: nil

  # The translated display name, cut to its short form the same way core cuts
  # the English one ("Βιταμίνη B1 (Θειαμίνη)" → "βιταμίνη B1"). A raw USDA name
  # ("Iron, Fe") is not in the vocabulary, so its short label is tried next.
  defp micronutrient_name(%{name: name, label: label}) do
    case NutrientLabels.translate_name(name) do
      ^name ->
        prose_name(NutrientLabels.translate_name(label))

      translated ->
        translated
        |> String.split(",", parts: 2)
        |> List.first()
        |> String.replace(~r/\s*\(.*\)\s*/u, "")
        |> String.trim()
        |> prose_name()
    end
  end

  # Mid-sentence casing: only the first letter drops ("Iron" → "iron",
  # "Vitamin C" → "vitamin C").
  defp prose_name(name) do
    {first, rest} = String.split_at(name, 1)
    String.downcase(first) <> rest
  end

  defp join_and([]), do: ""
  defp join_and([only]), do: only

  defp join_and(list) do
    {init, [last]} = Enum.split(list, -1)
    Enum.join(init, ", ") <> " " <> gettext("and") <> " " <> last
  end
end
