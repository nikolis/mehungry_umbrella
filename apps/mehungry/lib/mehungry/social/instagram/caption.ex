defmodule Mehungry.Social.Instagram.Caption do
  @moduledoc """
  Instagram captions for recipes: `Mehungry.Social.RecipeCaption` in its
  Instagram form (the whole recipe — ingredients, method, nutrition per serving —
  with a save prompt and at most 5 hashtags), kept within Instagram's
  2200-character caption limit.
  """

  @max_length 2200

  @doc "Instagram's caption limit, in characters."
  def max_length, do: @max_length

  @doc "The caption. `opts[:language]` sets the post language (default: the recipe's own)."
  def build(recipe, opts \\ []) do
    Mehungry.Social.RecipeCaption.build(
      recipe,
      Keyword.merge(opts, network: :instagram, max_length: @max_length)
    )
  end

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
