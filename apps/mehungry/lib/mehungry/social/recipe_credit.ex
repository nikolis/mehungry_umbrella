defmodule Mehungry.Social.RecipeCredit do
  @moduledoc """
  The credit that travels with a recipe whenever it leaves the site: in the
  Facebook / Instagram caption, the Pinterest description and on the insight
  card. One rule for all of them, the same one the recipe page shows.

    * an imported recipe (`author` set) is credited to its source, with the
      source link and the licence — required for the CC BY-SA imports;
    * any other recipe is credited to the person who created it.

      iex> lines(%{author: "UniTools — theunitools.com", license: "CC BY-SA 4.0",
      ...>         original_url: "https://theunitools.com/r/1"})
      ["Source: UniTools — theunitools.com · Licensed under CC BY-SA 4.0",
       "https://theunitools.com/r/1"]
  """

  alias Mehungry.Accounts

  @card_max 44

  @doc "The credit as caption lines (possibly none)."
  def lines(recipe) do
    author = present(Map.get(recipe, :author))
    url = present(Map.get(recipe, :original_url))
    license = license_clause(author, present(Map.get(recipe, :license)))

    case {author, creator_name(recipe)} do
      {nil, nil} ->
        Enum.reject([url && "Source: #{url}", license], &is_nil/1)

      {nil, name} ->
        Enum.reject(
          [join_clauses(["Recipe by #{name}", license]), url && "Source: #{url}"],
          &is_nil/1
        )

      {author, _name} ->
        Enum.reject([join_clauses(["Source: #{author}", license]), url], &is_nil/1)
    end
  end

  @doc "`lines/1` as one block of text, or nil when there is no credit."
  def text(recipe) do
    case lines(recipe) do
      [] -> nil
      lines -> Enum.join(lines, "\n")
    end
  end

  @doc """
  The credit that must stay on a post even when its author rewrites the text:
  `text/1` for a recipe that came from somewhere else (a source, a source link
  or a licence is recorded — the CC BY-SA imports require it wherever they are
  reproduced), nil for a person's own recipe, whose "Recipe by …" line is theirs
  to drop.
  """
  def required_text(recipe) do
    imported? =
      Enum.any?([:author, :original_url, :license], &present(Map.get(recipe, &1)))

    if imported?, do: text(recipe)
  end

  @doc """
  The short one-line credit drawn on a share card ("by Maria"), or nil. Long
  source credits are cut to fit the card.
  """
  def short(recipe) do
    case present(Map.get(recipe, :author)) || creator_name(recipe) do
      nil -> nil
      name -> "by " <> shorten(name)
    end
  end

  defp creator_name(recipe) do
    case Map.get(recipe, :user) do
      %{id: _} = user -> Accounts.display_name(user)
      _ -> nil
    end
  end

  # The stored author credit often already carries the licence in parens
  # ("UniTools (CC BY-SA 4.0)"); say it once.
  defp license_clause(_author, nil), do: nil

  defp license_clause(author, license) do
    if is_binary(author) and String.contains?(author, license),
      do: nil,
      else: "Licensed under #{license}"
  end

  defp join_clauses(clauses), do: clauses |> Enum.reject(&is_nil/1) |> Enum.join(" · ")

  defp shorten(name) do
    if String.length(name) <= @card_max,
      do: name,
      else: String.slice(name, 0, @card_max - 1) <> "…"
  end

  defp present(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp present(_value), do: nil
end
