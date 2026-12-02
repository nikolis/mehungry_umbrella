defmodule Mehungry.Social.Instagram.Caption do
  @moduledoc """
  Instagram captions for recipes: the shared `Mehungry.Social.RecipeCaption`
  (same text as the Facebook post — ingredients + nutrition per serving), kept
  within Instagram's 2200-character caption limit.
  """

  @max_length 2200

  @doc "Instagram's caption limit, in characters."
  def max_length, do: @max_length

  def build(recipe), do: Mehungry.Social.RecipeCaption.build(recipe, max_length: @max_length)

  @doc """
  Formats a quantity/amount for display. Instagram captions historically used
  `Float.to_string`, which crashes on integers coming out of jsonb.
  """
  def format_number(nil), do: ""
  def format_number(n) when is_integer(n), do: Integer.to_string(n)

  def format_number(n) when is_float(n) do
    rounded = Float.round(n, 2)

    if rounded == trunc(rounded) do
      Integer.to_string(trunc(rounded))
    else
      Float.to_string(rounded)
    end
  end
end
