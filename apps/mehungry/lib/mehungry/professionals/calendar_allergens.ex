defmodule Mehungry.Professionals.CalendarAllergens do
  @moduledoc """
  The meals on a client's calendar that hold one of the allergies their
  nutritionist's drafts must keep out (`ClientMealContext.enforced_allergies/2`).

  The draft review checks a plan before it reaches the calendar; this checks
  what is on the calendar however it got there — added or edited by hand, a
  copied day or week, an adapted recipe, a dish swapped after approving. Same
  test as the draft review (`ClientAllergies.codes_in_names/2`): the dish's
  title and every ingredient of a recipe, the name of a food logged on its own.
  """

  alias Mehungry.{Food, History}
  alias Mehungry.Professionals.{ClientAllergies, ClientMealContext}

  @doc """
  `[%{meal_id, date, meal_type, item, codes}]` for the client's meals between
  `from` and `to` (inclusive), by date. Empty when nothing is recorded.
  """
  def hits(professional_id, client_id, %Date{} = from, %Date{} = to) do
    professional_id
    |> ClientMealContext.enforced_allergies(client_id)
    |> hits_for(client_id, from, to)
  end

  @doc "`hits/4` with the allergies already loaded."
  def hits_for(allergies, client_id, %Date{} = from, %Date{} = to) do
    if ClientAllergies.checkable?(allergies),
      do: meal_hits(History.list_calendar_user_meals(client_id, from, to), allergies),
      else: []
  end

  @doc """
  `%{recipe_id => [code or food word]}` for the recipes holding one of
  `allergies` — title and every ingredient, the same test (6-A: marks them in
  the meal dialog's picker before one is chosen).
  """
  def recipe_hits(recipes, allergies) do
    if ClientAllergies.checkable?(allergies) do
      by_recipe = Food.ingredient_names_by_recipe(Enum.map(recipes, & &1.id))

      for r <- recipes,
          codes =
            ClientAllergies.codes_in_names([r.title | Map.get(by_recipe, r.id, [])], allergies),
          codes != [],
          into: %{},
          do: {r.id, codes}
    else
      %{}
    end
  end

  defp meal_hits(meals, allergies) do
    recipe_ids =
      for m <- meals,
          r <- m.recipe_user_meals,
          is_integer(r.recipe_id),
          uniq: true,
          do: r.recipe_id

    ingredients_by_recipe = Food.ingredient_names_by_recipe(recipe_ids)

    for meal <- meals,
        {item, names} <- items(meal, ingredients_by_recipe),
        codes = ClientAllergies.codes_in_names(names, allergies),
        codes != [] do
      %{
        meal_id: meal.id,
        date: NaiveDateTime.to_date(meal.start_dt),
        meal_type: meal.meal_type,
        item: item,
        codes: codes
      }
    end
    |> Enum.sort_by(&Date.to_iso8601(&1.date))
  end

  # `{label, names to check}` for each thing eaten at the meal.
  defp items(meal, ingredients_by_recipe) do
    recipes =
      for r <- meal.recipe_user_meals, %{title: title} <- [r.recipe] do
        {title, [title | Map.get(ingredients_by_recipe, r.recipe_id, [])]}
      end

    ingredients =
      for i <- meal.ingredient_user_meals, %{name: name} <- [i.ingredient], do: {name, [name]}

    foods =
      for f <- meal.free_food_user_meals, is_binary(f.name), do: {f.name, [f.name]}

    recipes ++ ingredients ++ foods
  end
end
