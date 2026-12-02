defmodule Mehungry.Food.RecipeSourceLanguageTest do
  @moduledoc """
  A recipe's source language comes from the text the author typed, not from the
  tag the caller sent (which is only the UI / profile language). Covers create,
  update, the admin repair, and the either-language ingredient search that
  removes the reason people switched UI language in the first place.
  """
  use Mehungry.DataCase
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.{AccountsFixtures, FoodFixtures}

  alias Mehungry.AI.Bot
  alias Mehungry.AI.Bot.RecipeTranslation
  alias Mehungry.Food
  alias Mehungry.Food.{IngredientSearch, IngredientTranslation, Recipe, RecipeLanguageRepair}
  alias Mehungry.Languages
  alias Mehungry.ObanWorkers.RecipeTranslationWorker
  alias Mehungry.Repo

  @greek_title "Φακές σούπα"
  @greek_steps [%{index: 1, description: "Βράζουμε τις φακές με δάφνη και σκόρδο."}]

  setup do
    for name <- ["En", "Gr", "el", "en"], do: Languages.ensure_language(name)

    user = user_fixture()
    ingredient = ingredient_fixture()
    unit = measurement_unit_fixture()

    base = %{
      recipe_ingredients: [
        %{ingredient_id: ingredient.id, measurement_unit_id: unit.id, quantity: 33}
      ],
      user_id: user.id,
      cooking_time_lower_limit: 15,
      preperation_time_lower_limit: 15,
      difficulty: 1,
      servings: 3
    }

    %{base: base}
  end

  defp translation_langs(recipe_id) do
    from(t in RecipeTranslation, where: t.recipe_id == ^recipe_id, select: t.language_name)
    |> Repo.all()
  end

  describe "create_recipe/1" do
    test "Greek text sent with an English tag is stored as Greek and translated to English",
         %{base: base} do
      {:ok, recipe} =
        base
        |> Map.merge(%{title: @greek_title, steps: @greek_steps, language_name: "En"})
        |> Food.create_recipe()

      assert recipe.language_name == "el"

      assert_enqueued(
        worker: RecipeTranslationWorker,
        args: %{recipe_id: recipe.id, language_name: "en"}
      )

      refute_enqueued(
        worker: RecipeTranslationWorker,
        args: %{recipe_id: recipe.id, language_name: "el"}
      )
    end

    test "English text sent with a Greek tag is stored as English and translated to Greek",
         %{base: base} do
      {:ok, recipe} =
        base
        |> Map.merge(%{title: "Lentil soup", language_name: "el"})
        |> Food.create_recipe()

      assert recipe.language_name == "En"

      assert_enqueued(
        worker: RecipeTranslationWorker,
        args: %{recipe_id: recipe.id, language_name: "el"}
      )
    end

    test "a legacy Gr tag that already matches the text is kept", %{base: base} do
      {:ok, recipe} =
        base
        |> Map.merge(%{title: @greek_title, language_name: "Gr"})
        |> Food.create_recipe()

      assert recipe.language_name == "Gr"
    end

    test "text too short to judge keeps the submitted tag", %{base: base} do
      {:ok, recipe} =
        base
        |> Map.merge(%{title: "12", language_name: "el"})
        |> Food.create_recipe()

      assert recipe.language_name == "el"
    end
  end

  describe "update_recipe/2" do
    test "rewriting an English recipe in Greek flips the source language and retranslates",
         %{base: base} do
      {:ok, recipe} =
        base |> Map.merge(%{title: "Lentil soup", language_name: "En"}) |> Food.create_recipe()

      # The Greek translation made while the recipe was English.
      {:ok, _} =
        Bot.upsert_recipe_translation(%{
          recipe_id: recipe.id,
          language_name: "el",
          title: "Φακές",
          description: "",
          steps: [],
          status: "ai_draft"
        })

      {:ok, updated} =
        Food.update_recipe(Food.get_recipe_no_caching!(recipe.id), %{
          "title" => @greek_title,
          "language_name" => "En"
        })

      assert updated.language_name == "el"
      assert translation_langs(recipe.id) == []

      assert_enqueued(
        worker: RecipeTranslationWorker,
        args: %{recipe_id: recipe.id, language_name: "en"}
      )
    end

    test "an edit that keeps the language leaves tag and translations alone", %{base: base} do
      {:ok, recipe} =
        base |> Map.merge(%{title: "Lentil soup", language_name: "En"}) |> Food.create_recipe()

      {:ok, _} =
        Bot.upsert_recipe_translation(%{
          recipe_id: recipe.id,
          language_name: "el",
          title: "Φακές",
          description: "",
          steps: [],
          status: "verified"
        })

      {:ok, updated} =
        Food.update_recipe(Food.get_recipe_no_caching!(recipe.id), %{"title" => "Red lentil soup"})

      assert updated.language_name == "En"
      assert translation_langs(recipe.id) == ["el"]
    end
  end

  describe "RecipeLanguageRepair" do
    test "finds and fixes a recipe saved with the wrong tag, leaving correct ones alone",
         %{base: base} do
      {:ok, wrong} =
        base
        |> Map.merge(%{title: @greek_title, steps: @greek_steps})
        |> Map.put(:language_name, "En")
        |> Food.create_recipe()

      {:ok, fine} =
        base |> Map.merge(%{title: "Lentil soup", language_name: "En"}) |> Food.create_recipe()

      # Put the first recipe back into the state the old save path left it in:
      # Greek text, English tag, a Greek-into-Greek draft and no English one.
      from(r in Recipe, where: r.id == ^wrong.id) |> Repo.update_all(set: [language_name: "En"])

      {:ok, _} =
        Bot.upsert_recipe_translation(%{
          recipe_id: wrong.id,
          language_name: "el",
          title: @greek_title,
          description: "",
          steps: [],
          status: "ai_draft"
        })

      assert [%{id: id, language_name: "En", detected: "el"}] = RecipeLanguageRepair.mismatches()
      assert id == wrong.id

      assert %{repaired: 1, translations_deleted: 1, translations_queued: 1} =
               RecipeLanguageRepair.repair_all()

      assert Repo.get!(Recipe, wrong.id).language_name == "el"
      assert Repo.get!(Recipe, fine.id).language_name == "En"
      assert translation_langs(wrong.id) == []
      assert RecipeLanguageRepair.mismatches() == []

      assert_enqueued(
        worker: RecipeTranslationWorker,
        args: %{recipe_id: wrong.id, language_name: "en"}
      )
    end
  end

  describe "IngredientSearch.search_any_language/3" do
    setup do
      tomato = ingredient_fixture(%{name: "Zzqtomato, red, raw"})

      Repo.insert!(%IngredientTranslation{
        ingredient_id: tomato.id,
        language_name: "el",
        name: "Ζζκντομάτα κόκκινη",
        status: "verified"
      })

      %{tomato: tomato}
    end

    test "an English term from the Greek UI finds the ingredient under its Greek name",
         %{tomato: tomato} do
      hit =
        "zzqtomato"
        |> IngredientSearch.search_any_language("el")
        |> Enum.find(&(&1.id == tomato.id))

      assert hit.name == "Ζζκντομάτα κόκκινη"
    end

    test "a Greek term from the English UI finds the ingredient under its English name",
         %{tomato: tomato} do
      hit =
        "ζζκντομάτα"
        |> IngredientSearch.search_any_language("en")
        |> Enum.find(&(&1.id == tomato.id))

      assert hit.name == "Zzqtomato, red, raw"
    end

    test "each language still finds its own names", %{tomato: tomato} do
      en =
        "zzqtomato"
        |> IngredientSearch.search_any_language("en")
        |> Enum.find(&(&1.id == tomato.id))

      el =
        "ζζκντομάτα"
        |> IngredientSearch.search_any_language("el")
        |> Enum.find(&(&1.id == tomato.id))

      assert en.name == "Zzqtomato, red, raw"
      assert el.name == "Ζζκντομάτα κόκκινη"
    end

    test "an English hit with no verified translation keeps its English name in the Greek UI" do
      plain = ingredient_fixture(%{name: "Zzqparsnip, raw"})

      hit =
        "zzqparsnip"
        |> IngredientSearch.search_any_language("el")
        |> Enum.find(&(&1.id == plain.id))

      assert hit.name == "Zzqparsnip, raw"
    end
  end
end
