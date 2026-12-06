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

  @doc "The household measure in the page's language, falling back to English."
  def measure(%{measure_el: el, measure_en: en}) do
    if Gettext.get_locale(MehungryWeb.Gettext) == "el" and is_binary(el) and el != "",
      do: el,
      else: en
  end
end
