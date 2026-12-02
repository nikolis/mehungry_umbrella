defmodule Mehungry.Languages.Detection do
  @moduledoc """
  Decides which supported content locale a piece of text is written in, from
  the text itself.

  The two supported locales use different scripts, so counting letters is
  enough: Greek-script letters against Latin letters. Greek typed in Latin
  letters ("Greeklish") therefore reads as English.

  Used to set a recipe's source language (`recipes.language_name`) from what the
  author actually typed rather than from the UI language they happened to be in.
  """

  # Below this many letters there is not enough text to decide.
  @min_letters 3

  @doc """
  Returns `"el"` or `"en"`, or `nil` when the text holds too few letters to
  decide. Greek wins when at least half of the letters are Greek, so a Greek
  text with a few English words (brand names, units) still reads as Greek.
  """
  def detect_locale(text) when is_binary(text) do
    greek = count(text, ~r/\p{Greek}/u)
    latin = count(text, ~r/\p{Latin}/u)

    cond do
      greek + latin < @min_letters -> nil
      greek * 2 >= greek + latin -> "el"
      true -> "en"
    end
  end

  def detect_locale(_), do: nil

  @doc """
  True when the text contains at least one Greek-script letter.
  """
  def greek?(text) when is_binary(text), do: String.match?(text, ~r/\p{Greek}/u)
  def greek?(_), do: false

  @doc """
  The locale a recipe is written in, judged from its title, description and
  step descriptions. Accepts a `Recipe` struct or any map with those keys.
  """
  def recipe_locale(recipe) do
    steps =
      case Map.get(recipe, :steps) do
        steps when is_list(steps) -> Enum.map(steps, &Map.get(&1, :description))
        _ -> []
      end

    [Map.get(recipe, :title), Map.get(recipe, :description) | steps]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
    |> detect_locale()
  end

  defp count(text, regex), do: regex |> Regex.scan(text) |> length()
end
