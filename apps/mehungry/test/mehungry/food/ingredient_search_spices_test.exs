defmodule Mehungry.Food.IngredientSearchSpicesTest do
  @moduledoc """
  6-B: USDA files herbs, spices and cheeses under a category word ("Spices,
  oregano, dried", "Cheese, feta"). The relevance filter read only the first
  word, so "oregano" found nothing and "dried oregano" matched dried longans.
  """
  use ExUnit.Case, async: true

  alias Mehungry.Food.IngredientSearch

  defp ing(name), do: %{name: name}

  defp relevant(candidates, term) do
    candidates
    |> Enum.map(&ing/1)
    |> IngredientSearch.rerank_by_name(term)
    |> IngredientSearch.filter_by_name_relevance(term)
    |> IngredientSearch.reject_partial_variants(term)
    |> Enum.map(& &1.name)
  end

  test "a spice is found by its own name, dried or not" do
    candidates = ["Spices, oregano, dried", "Longans, dried", "Creamed chipped or dried beef"]

    assert relevant(candidates, "oregano") == ["Spices, oregano, dried"]
    assert hd(relevant(candidates, "dried oregano")) == "Spices, oregano, dried"
  end

  test "bay leaf and black pepper beat tea and bell peppers" do
    assert hd(relevant(["Tea, hot, leaf, black", "Spices, bay leaf"], "bay leaf")) ==
             "Spices, bay leaf"

    assert hd(relevant(["Peppers, bell, green, raw", "Spices, pepper, black"], "black pepper")) ==
             "Spices, pepper, black"
  end

  test "a cheese answers to its name and to 'cheese'" do
    candidates = ["Feijoa, raw", "Cheese, feta", "Cheese, parmesan, hard"]

    assert hd(relevant(candidates, "feta")) == "Cheese, feta"
    assert "Cheese, parmesan, hard" in relevant(candidates, "cheese")
  end

  test "other dried foods still count as a partial form" do
    assert relevant(["Grapes, raw", "Grapes, dried"], "grapes") == ["Grapes, raw"]
  end
end
