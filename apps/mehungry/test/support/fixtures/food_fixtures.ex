defmodule Mehungry.FoodFixtures do
  @moduledoc false

  alias Mehungry.Languages

  alias Mehungry.{
    Accounts,
    Food
  }

  def unique_ingredient, do: "ingredient#{System.unique_integer()}"

  def ingredient_fixture(attrs \\ %{}) do
    name =
      case Map.get(attrs, :name) do
        nil ->
          unique_ingredient()

        name ->
          name
      end

    lang = Languages.get_language_by_name("En")

    lang =
      case lang do
        nil ->
          {:ok, lang} = Languages.create_language(%{name: "En"})
          lang

        value ->
          value
      end

    attrs =
      Enum.into(attrs, %{
        name: name,
        url: "http://example.com",
        description: "a description",
        ingredient_translation: [
          %{
            name: name,
            language_name: lang.name
          }
        ]
      })

    category = category_fixture(attrs)
    mu = measurement_unit_fixture()
    valid_attrs = Map.put(attrs, :category_id, category.id)
    valid_attrs = Map.put(valid_attrs, :measurement_unit_id, mu.id)

    {:ok, ingredient} = Food.create_ingredient(valid_attrs)

    ingredient
  end

  def category_fixture(attrs \\ %{}) do
    case Food.get_category_by_name(Map.get(attrs, :catgeory_name, "category")) do
      nil ->
        category_name =
          case Map.get(attrs, :category_name) do
            nil ->
              "category"

            name ->
              name
          end

        lang = Languages.get_language_by_name("En")

        lang =
          case lang do
            nil ->
              {:ok, lang} = Languages.create_language(%{name: "En"})
              lang

            value ->
              value
          end

        _lang2 = Languages.get_language_by_name("Gr")

        lang2 =
          case lang do
            nil ->
              {:ok, lang2} = Languages.create_language(%{name: "Gr"})
              lang2

            value ->
              value
          end

        {:ok, category} =
          Food.create_category(%{
            name: category_name,
            description: "basic descr",
            category_translation: [
              %{
                language_name: lang.name,
                name: "category",
                description: "asome sdfa"
              },
              %{
                language_name: lang2.name,
                name: category_name,
                description: "asdfdfsaf"
              }
            ]
          })

        category

      category ->
        category
    end
  end

  def measurement_unit_fixture(attrs \\ %{}) do
    lang = Languages.get_language_by_name("En")

    lang =
      case lang do
        nil ->
          {:ok, lang} = Languages.create_language(%{name: "En"})
          lang

        value ->
          value
      end

    lang2 = Languages.get_language_by_name("Gr")

    lang2 =
      case lang2 do
        nil ->
          {:ok, lang2} = Languages.create_language(%{name: "Gr"})
          lang2

        value ->
          value
      end

    unit_name = Map.get(attrs, :name, "gram")

    attrs =
      Map.merge(
        %{
          name: unit_name,
          translation: [
            %{language_name: lang.name, name: unit_name},
            %{language_name: lang2.name, name: unit_name <> "_" <> lang2.name}
          ]
        },
        attrs
      )

    mu =
      case Food.get_measurement_unit_by_name(attrs.name) do
        [] ->
          {:ok, mu} = Food.create_measurement_unit(attrs)
          mu

        [mu | _] ->
          mu
      end

    mu
  end

  @doc """
  A 2-serving chicken / rice / olive oil / onion / salt recipe whose ingredients
  carry real-looking macro data per 100 g (energy, protein, carbs, fat and the
  saturated fat that makes the hierarchy emit "Total Fat") — for the macro
  adapter (`Food.MacroAdapter`). Salt has no data. Returns
  `{recipe, %{chicken:, rice:, oil:, onion:, salt:}}` (ingredient ids).
  """
  def macro_recipe_fixture(%Accounts.User{} = user, attrs \\ %{}) do
    alias Mehungry.Food.{IngredientNutrient, Nutrient}
    alias Mehungry.Repo

    gram = measurement_unit_fixture(%{name: "g"})
    kcal_unit = measurement_unit_fixture(%{name: "kcal"})

    # The test database may already hold these rows (unique on name + unit).
    nutrient = fn name, number, unit ->
      Repo.get_by(Nutrient, name: name, measurement_unit_id: unit.id) ||
        Repo.insert!(%Nutrient{name: name, number: number, measurement_unit_id: unit.id})
    end

    nutrients = %{
      kcal: nutrient.("Energy", "208", kcal_unit),
      protein: nutrient.("Protein", "203", gram),
      carbs: nutrient.("Carbohydrate, by difference", "205", gram),
      fat: nutrient.("Total lipid (fat)", "204", gram),
      sat: nutrient.("Fatty acids, total saturated", "606", gram)
    }

    # {kcal, protein, carbs, fat, saturated fat} per 100 g
    with_macros = fn {kcal, p, c, f, sat} ->
      ingredient = ingredient_fixture()

      for {key, amount} <- [kcal: kcal, protein: p, carbs: c, fat: f, sat: sat] do
        Repo.insert!(%IngredientNutrient{
          ingredient_id: ingredient.id,
          nutrient_id: nutrients[key].id,
          amount: amount * 1.0
        })
      end

      ingredient
    end

    ids = %{
      chicken: with_macros.({165, 31.0, 0.0, 3.6, 1.0}).id,
      rice: with_macros.({130, 2.7, 28.0, 0.3, 0.08}).id,
      oil: with_macros.({884, 0.0, 0.0, 100.0, 14.0}).id,
      onion: with_macros.({40, 1.1, 9.3, 0.1, 0.04}).id,
      salt: ingredient_fixture().id
    }

    {:ok, recipe} =
      Enum.into(attrs, %{
        title: "Chicken rice #{System.unique_integer([:positive])}",
        user_id: user.id,
        language_name: "En",
        servings: 2,
        cooking_time_lower_limit: 20,
        preperation_time_lower_limit: 10,
        steps: [
          %{index: 1, description: "Cook the rice, grill the chicken, toss with oil and onion."}
        ],
        recipe_ingredients:
          for {key, grams} <- [chicken: 200, rice: 300, oil: 20, onion: 80, salt: 3] do
            %{ingredient_id: ids[key], measurement_unit_id: gram.id, quantity: grams}
          end
      })
      |> Food.create_recipe()

    # create_recipe leaves the nutrient totals to a background job; run it now
    # so pages that read recipe.nutrients see the macros.
    {:ok, _} =
      Mehungry.RecipePutNutrientsWorker.perform(%Oban.Job{args: %{"recipe_id" => recipe.id}})

    recipe = Mehungry.Repo.get!(Mehungry.Food.Recipe, recipe.id)

    {recipe, ids}
  end

  def recipe_fixture(%Accounts.User{} = user, attrs \\ %{}) do
    ingredient = ingredient_fixture()
    mu = measurement_unit_fixture()

    {:ok, recipe} =
      Enum.into(attrs, %{
        # Unique by default so a user can hold several fixture recipes — recipe
        # titles are now unique per user (Recipes.validate_title_unique/1).
        title: "some title #{System.unique_integer([:positive])}",
        user_id: user.id,
        author: "another author",
        cousine: "some cusine",
        description: "some description",
        servings: 4,
        language_name: "En",
        difficulty: 1,
        image_url: "https://www.dommu_url/image",
        cooking_time_lower_limit: 5,
        preperation_time_lower_limit: 5,
        recipe_ingredients: [
          %{ingredient_id: ingredient.id, measurement_unit_id: mu.id, quantity: 5}
        ]
      })
      |> Food.create_recipe()

    recipe
  end

  """
  @doc
  Generate a food_restriction_type.

  def food_restriction_type_fixture(attrs \\ %{}) do
    {:ok, food_restriction_type} =
      attrs
      |> Enum.into(%{
        alias: "some alias",
        title: "some title"
      })
      |> Mehungry.Food.create_food_restriction_type()

    food_restriction_type
  end
  """
end
