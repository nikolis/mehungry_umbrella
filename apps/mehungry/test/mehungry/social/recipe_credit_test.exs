defmodule Mehungry.Social.RecipeCreditTest do
  use ExUnit.Case, async: true

  alias Mehungry.Social.RecipeCredit

  describe "lines/1" do
    test "a person's recipe is credited to its creator" do
      recipe = %{user: %{id: 1, name: "Maria", email: "maria@example.com"}}

      assert RecipeCredit.lines(recipe) == ["Recipe by Maria"]
    end

    test "a creator without a name is credited by their email handle" do
      recipe = %{author: " ", user: %{id: 1, name: nil, email: "kostas@example.com"}}

      assert RecipeCredit.lines(recipe) == ["Recipe by kostas"]
    end

    test "an imported recipe is credited to its source, with link and licence" do
      recipe = %{
        author: "UniTools — theunitools.com",
        original_url: "https://theunitools.com/r/1",
        license: "CC BY-SA 4.0",
        user: %{id: 1, name: "Admin"}
      }

      assert RecipeCredit.lines(recipe) == [
               "Source: UniTools — theunitools.com · Licensed under CC BY-SA 4.0",
               "https://theunitools.com/r/1"
             ]
    end

    test "the licence is said once when the source credit already carries it" do
      recipe = %{author: "UniTools (CC BY-SA 4.0)", license: "CC BY-SA 4.0"}

      assert RecipeCredit.lines(recipe) == ["Source: UniTools (CC BY-SA 4.0)"]
    end

    test "a recipe a person imported from a page keeps both credits" do
      recipe = %{original_url: "https://example.com/soup", user: %{id: 1, name: "Maria"}}

      assert RecipeCredit.lines(recipe) == [
               "Recipe by Maria",
               "Source: https://example.com/soup"
             ]
    end

    test "nothing to credit gives no lines" do
      assert RecipeCredit.lines(%{title: "Soup"}) == []
      assert RecipeCredit.text(%{title: "Soup"}) == nil
    end
  end

  describe "short/1" do
    test "names the creator" do
      assert RecipeCredit.short(%{user: %{id: 1, name: "Maria"}}) == "by Maria"
    end

    test "cuts a long source credit to fit the card" do
      author = "The Italian Cook Book by Maria Gentile — Project Gutenberg (public domain)"
      short = RecipeCredit.short(%{author: author})

      assert String.starts_with?(short, "by The Italian Cook Book")
      assert String.ends_with?(short, "…")
      assert String.length(short) <= 47
    end

    test "is nil when there is nobody to credit" do
      assert RecipeCredit.short(%{}) == nil
    end
  end
end
