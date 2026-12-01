defmodule MehungryWeb.SpeciesDetailAnswerTest do
  @moduledoc """
  The `/foods/:slug` SEO answer: the plain raw food is the default variant, its
  kcal leads the (localized) `<title>`, and an answer-first sentence sits under
  the H1 on the crawlable dead render, ahead of the variant picker.
  """
  use MehungryWeb.ConnCase, async: true

  alias Mehungry.{Food, Repo}
  alias Mehungry.Food.{FoundementalFood, IngredientNutrient, MeasurementUnit, Nutrient}

  setup do
    uniq = System.unique_integer([:positive])
    name = "Answersp#{uniq}"
    {:ok, species} = Food.FoundementalFoods.create_species(%{name: name})

    cooked = link(species, "Answerfood #{uniq}, cooked, boiled, drained, with salt", 44, 2.9)
    raw = link(species, "Answerfood #{uniq}, raw", 41, 0.9)

    %{slug: String.downcase(name), name: name, raw: raw, cooked: cooked}
  end

  test "the Greek food page is in Greek, head and body", %{conn: conn, slug: slug, name: name} do
    html = conn |> get(~p"/el/foods/#{slug}") |> html_response(200)

    assert html =~
             ~s(<meta name="description" content="#{name} ανά 100 g: 41 kcal, 0.9 g πρωτεΐνη)

    assert html =~ "Πλήρη διατροφικά στοιχεία USDA"
    assert html =~ ~r/Διατροφή\s*<span[^>]*>ανά 100g<\/span>/
    assert html =~ "Επιλέξτε τρόφιμο"

    refute html =~ "Full USDA nutrition facts"
    refute html =~ "Choose a food"
    refute html =~ ~r/Nutrition\s*<span[^>]*>per 100g/
  end

  test "defaults to the raw food, with kcal in the title and an answer under the H1",
       %{conn: conn, slug: slug, name: name, raw: raw} do
    html = conn |> get(~p"/en/foods/#{slug}") |> html_response(200)

    assert html =~ "<title>#{name} Calories per 100g (41 kcal) &amp; Macros"

    assert html =~
             "Per 100 g, #{raw.name} has 41 kcal, 0.9 g protein, 9.6 g carbs and 0.2 g fat (USDA FoodData Central)."

    # The answer is in the dead render before the variant picker.
    {answer_at, _} = :binary.match(html, "species-answer")
    {picker_at, _} = :binary.match(html, "ingredient-select")
    assert answer_at < picker_at

    # The raw variant is the selected <option>.
    assert html =~ ~r/<option value="#{raw.id}" selected/
  end

  test "links diet-watchers to the nutritionist waitlist (locale-prefixed)", %{
    conn: conn,
    slug: slug
  } do
    html = conn |> get(~p"/en/foods/#{slug}") |> html_response(200)

    assert html =~ ~s(id="find-nutritionist-cta")
    assert html =~ ~s(href="/en/nutritionists?from=food#find-help")
    # The footer no longer publishes a personal address. (The address does sit
    # in the sitewide Organization JSON-LD `contactPoint`, which is not shown.)
    refute html =~ "mailto:nikolisgal@gmail.com"
  end

  test "Greek page gets a Greek title and answer", %{conn: conn, slug: slug, name: name} do
    html = conn |> get(~p"/el/foods/#{slug}") |> html_response(200)

    assert html =~ "#{name}: θερμίδες ανά 100g (41 kcal) &amp; μακροθρεπτικά"
    assert html =~ "41 kcal, 0.9 g πρωτεΐνη, 9.6 g υδατάνθρακες και 0.2 g λιπαρά"
  end

  test "a species with only a processed food never advertises its kcal under the bare name",
       %{conn: conn} do
    uniq = System.unique_integer([:positive])
    name = "Nutsp#{uniq}"
    {:ok, species} = Food.FoundementalFoods.create_species(%{name: name})
    milk = link(species, "Nutsp#{uniq} milk, unsweetened, plain, refrigerated", 19, 0.7)

    html = conn |> get(~p"/en/foods/#{String.downcase(name)}") |> html_response(200)

    assert html =~ "<title>#{name} (milk) Calories per 100g (19 kcal) &amp; Macros"
    refute html =~ "<title>#{name} Calories per 100g"
    assert html =~ ~s|content="#{name} (milk) per 100 g: 19 kcal|
    assert html =~ ~s(id="species-form-note")
    assert html =~ "These figures are for #{milk.name}."

    assert [%{species: %{id: id}, default: %{id: default_id}, form: :processed}] =
             Enum.filter(Food.species_without_plain_default(), &(&1.species.id == species.id))

    assert {id, default_id} == {species.id, milk.id}
  end

  test "no form note when the default is the plain food", %{conn: conn, slug: slug} do
    html = conn |> get(~p"/en/foods/#{slug}") |> html_response(200)
    refute html =~ ~s(id="species-form-note")
  end

  defp link(species, name, kcal, protein) do
    ingredient = Mehungry.FoodFixtures.ingredient_fixture(%{name: name})

    %FoundementalFood{}
    |> FoundementalFood.changeset(%{
      foundemental_species_id: species.id,
      ingredient_id: ingredient.id,
      usda_name: name
    })
    |> Repo.insert!()

    kcal_mu = unit("kilocalorie")
    gram = unit("gram")

    for {nutrient, amount} <- [
          {nutrient("Energy", "1008", 1, kcal_mu.id), kcal},
          {nutrient("Protein", "203", 2, gram.id), protein},
          {nutrient("Total lipid (fat)", "204", 3, gram.id), 0.2},
          {nutrient("Carbohydrate, by difference", "205", 4, gram.id), 9.6}
        ] do
      Repo.insert!(%IngredientNutrient{
        ingredient_id: ingredient.id,
        nutrient_id: nutrient.id,
        amount: amount * 1.0
      })
    end

    ingredient
  end

  defp unit(name),
    do: Repo.get_by(MeasurementUnit, name: name) || Repo.insert!(%MeasurementUnit{name: name})

  defp nutrient(name, number, rank, mu_id) do
    Repo.get_by(Nutrient, name: name, measurement_unit_id: mu_id) ||
      Repo.insert!(%Nutrient{name: name, number: number, rank: rank, measurement_unit_id: mu_id})
  end
end
