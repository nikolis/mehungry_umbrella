defmodule MehungryWeb.ExchangeLabels do
  @moduledoc "Translated names of the exchange groups (`Mehungry.Food.Exchanges`)."
  use Gettext, backend: MehungryWeb.Gettext

  def group_label("starch"), do: gettext("Starch")
  def group_label("fruit"), do: gettext("Fruit")
  def group_label("milk"), do: gettext("Milk & yogurt")
  def group_label("vegetables"), do: gettext("Vegetables")
  def group_label("meat_lean"), do: gettext("Lean meat & alternatives")
  def group_label("meat_medium"), do: gettext("Medium-fat meat")
  def group_label("meat_high"), do: gettext("High-fat meat & cheese")
  def group_label("fat"), do: gettext("Fat")
  def group_label(other), do: other

  @doc "A food's short name in the page's language, else English, else the catalogue name."
  def food_name(%{name_el: el, name_en: en, ingredient: ingredient}) do
    greek? = Gettext.get_locale(MehungryWeb.Gettext) == "el"

    cond do
      greek? and is_binary(el) and el != "" -> el
      is_binary(en) and en != "" -> en
      true -> ingredient.name
    end
  end

  @doc """
  The household measure in the page's language. A Greek page shows only a Greek
  measure — never "1/3 cup" — and nil (grams only) when there is none (7-C).
  """
  def measure(%{measure_el: el, measure_en: en}) do
    if Gettext.get_locale(MehungryWeb.Gettext) == "el", do: blank_nil(el), else: blank_nil(en)
  end

  defp blank_nil(v) when is_binary(v) and v != "", do: v
  defp blank_nil(_), do: nil

  @doc """
  The milk group's household portions in words (7-C): one exchange is a glass
  (250 ml) of milk or kefir or a pot (200 g) of yogurt, whatever its carbohydrate,
  so the list says what each portion really holds — strained yogurt has more
  protein and less carbohydrate than milk. `foods` are `{name, ingredient_id,
  grams}` of the group's household-portion foods; `[]` when there are none.
  """
  def household_lines(foods) do
    for {name, ingredient_id, grams} <- foods, is_number(grams) do
      m = Mehungry.Food.Exchanges.portion_macros(ingredient_id, grams)

      gettext("%{food} (%{grams} g): carbs %{c} g · protein %{p} g · fat %{f} g",
        food: name,
        grams: trunc(grams),
        c: m.carbs || "–",
        p: m.protein || "–",
        f: m.fat || "–"
      )
    end
  end

  @doc "The sentence above `household_lines/1`."
  def household_intro,
    do:
      gettext(
        "One milk exchange is a household portion — a glass (250 ml) of milk or kefir, or a pot (200 g) of yogurt — not a fixed amount of carbohydrate. What each portion holds:"
      )
end
