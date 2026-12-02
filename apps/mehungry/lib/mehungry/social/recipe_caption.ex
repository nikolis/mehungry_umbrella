defmodule Mehungry.Social.RecipeCaption do
  @moduledoc """
  The one recipe caption shared by the social platforms: title + description,
  the ingredient list, the key nutrients **per serving**, and a footer with the
  recipe link and hashtags.

      🍽️  Greek Salad
      A fresh summer salad

      📋  Ingredients  (2 servings)
        • 2 pieces  tomato

      📊  Nutrition per serving
        • Energy: 250 kcal

      Recipe by Maria
      🔗  https://www.m3hungry.com/browse/42
      #m3hungry #recipe

  The credit line comes from `Mehungry.Social.RecipeCredit` (the author, or the
  source + licence of an imported recipe).

  Facebook posts it as is; Instagram passes `max_length: 2200` (its caption
  limit). To fit a limit the description goes first, then the ingredient list
  is cut short — the nutrition block and the footer (credit included) are
  always kept.
  """

  @priority_nutrients [
    "Energy",
    "Protein",
    "Total Fat",
    "Total Carbohydrate",
    "Carbohydrate",
    "Dietary Fiber",
    "Fiber",
    "Sodium"
  ]

  @hashtags "#m3hungry #recipe"
  @separator "\n\n"

  @doc """
  Builds the caption. `opts[:max_length]` caps its length in characters.
  """
  def build(recipe, opts \\ []) do
    parts = %{
      title: title(recipe),
      description: description(recipe),
      ingredients: ingredients_section(recipe),
      nutrients: nutrients_section(recipe),
      footer: footer(recipe)
    }

    case opts[:max_length] do
      nil -> join(parts)
      max -> fit(parts, max)
    end
  end

  defp join(parts) do
    [header(parts), parts.ingredients, parts.nutrients, parts.footer]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(@separator)
  end

  defp header(%{title: title, description: nil}), do: title
  defp header(%{title: title, description: description}), do: title <> "\n" <> description

  # Give up the description first, then shorten the ingredient list; whatever
  # still overflows (an absurdly long title) is cut from the end of the body.
  defp fit(parts, max) do
    full = join(parts)
    without_description = %{parts | description: nil}

    cond do
      String.length(full) <= max ->
        full

      String.length(join(without_description)) <= max ->
        join(without_description)

      true ->
        fixed = join(%{without_description | ingredients: nil})
        budget = max - String.length(fixed) - String.length(@separator)

        without_description
        |> Map.put(:ingredients, truncate(parts.ingredients, budget))
        |> join()
        |> hard_limit(parts.footer, max)
    end
  end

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

  defp title(recipe), do: "🍽️  #{Map.get(recipe, :title)}"

  defp description(recipe) do
    case Map.get(recipe, :description) do
      desc when is_binary(desc) ->
        case String.trim(desc) do
          "" -> nil
          trimmed -> trimmed
        end

      _ ->
        nil
    end
  end

  defp ingredients_section(recipe) do
    lines =
      recipe
      |> loaded_list(:recipe_ingredients)
      |> Enum.reject(fn ri ->
        not_loaded?(Map.get(ri, :ingredient)) or not_loaded?(Map.get(ri, :measurement_unit))
      end)
      |> Enum.map(fn ri ->
        "  • #{format_qty(ri.quantity)} #{Mehungry.Food.RecipeIngredient.unit_label(ri)}  #{ri.ingredient.name}"
      end)

    servings = Map.get(recipe, :servings)

    label =
      if is_number(servings) and servings > 0,
        do: "📋  Ingredients  (#{servings} servings)",
        else: "📋  Ingredients"

    if lines == [], do: nil, else: label <> "\n" <> Enum.join(lines, "\n")
  end

  defp nutrients_section(recipe) do
    servings = Map.get(recipe, :servings)
    per = if is_number(servings) and servings > 0, do: servings, else: 1

    lines =
      case Map.get(recipe, :nutrients) do
        nutrients when is_map(nutrients) and not is_struct(nutrients) ->
          nutrients
          |> Map.values()
          |> Enum.filter(&(is_map(&1) and is_number(&1["amount"]) and priority_index(&1)))
          |> Enum.sort_by(&priority_index/1)
          |> Enum.map(fn n ->
            "  • #{n["name"]}: #{format_amount(n["amount"] / per)} #{n["measurement_unit"] || "g"}"
          end)

        _ ->
          []
      end

    if lines == [], do: nil, else: "📊  Nutrition per serving\n" <> Enum.join(lines, "\n")
  end

  defp priority_index(nutrient) do
    name = String.downcase(to_string(nutrient["name"]))
    Enum.find_index(@priority_nutrients, &(String.downcase(&1) == name))
  end

  # Credit first (author, or source + licence for an imported recipe), then the
  # link and hashtags. The footer is never trimmed, so the credit always travels.
  defp footer(recipe) do
    link =
      case Map.get(recipe, :id) do
        nil -> nil
        id -> "🔗  https://www.m3hungry.com/browse/#{id}"
      end

    [Mehungry.Social.RecipeCredit.text(recipe), link, @hashtags]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end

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

  defp format_amount(amount) do
    cond do
      amount >= 100 -> amount |> Float.round(0) |> trunc() |> to_string()
      amount >= 10 -> amount |> Float.round(1) |> to_string()
      amount >= 1 -> amount |> Float.round(2) |> to_string()
      true -> amount |> Float.round(3) |> to_string()
    end
  end
end
