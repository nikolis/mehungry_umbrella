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
    allergies |> marks_for(client_id, from, to) |> Enum.filter(&(&1.codes != []))
  end

  @doc """
  Every item marked on any view of the client's meals (7-B):
  `[%{meal_id, date, meal_type, item, ref, codes, low_lactose}]`, `ref` being
  `{:recipe | :ingredient | :food, id}`. An item is listed when it holds an
  allergy (`codes`) or is a low-lactose dairy food a lactose-intolerant client
  eats on purpose (`low_lactose`). `hits_for/4` keeps the first kind.
  """
  def marks_for(allergies, client_id, %Date{} = from, %Date{} = to) do
    if ClientAllergies.checkable?(allergies),
      do: meal_marks(History.list_calendar_user_meals(client_id, from, to), allergies),
      else: []
  end

  @doc """
  `%{meal_id => %{codes, low_lactose}}` — a meal's marks, all items together:
  its allergies, and whether a low-lactose food passes on purpose.
  """
  def marks_by_meal(marks) do
    marks
    |> Enum.group_by(& &1.meal_id)
    |> Map.new(fn {id, ms} -> {id, merge_marks(ms)} end)
  end

  @doc "One mark for several items: their allergies together, low lactose only without one."
  def merge_marks(marks) do
    codes = marks |> Enum.flat_map(& &1.codes) |> Enum.uniq()
    %{codes: codes, low_lactose: codes == [] and Enum.any?(marks, & &1.low_lactose)}
  end

  @doc "`%{meal_id => [code]}` — a meal's allergies, all items together."
  def codes_by_meal(marks) do
    marks
    |> Enum.group_by(& &1.meal_id, & &1.codes)
    |> Map.new(fn {id, codes} -> {id, codes |> List.flatten() |> Enum.uniq()} end)
    |> Map.reject(fn {_id, codes} -> codes == [] end)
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

  defp meal_marks(meals, allergies) do
    recipe_ids =
      for m <- meals,
          r <- m.recipe_user_meals,
          is_integer(r.recipe_id),
          uniq: true,
          do: r.recipe_id

    ingredients_by_recipe = Food.ingredient_names_by_recipe(recipe_ids)

    for meal <- meals,
        {ref, item, names} <- items(meal, ingredients_by_recipe),
        mark = ClientAllergies.item_mark(names, allergies),
        mark.codes != [] or mark.low_lactose do
      Map.merge(mark, %{
        meal_id: meal.id,
        date: NaiveDateTime.to_date(meal.start_dt),
        meal_type: meal.meal_type,
        item: item,
        ref: ref
      })
    end
    |> Enum.sort_by(&Date.to_iso8601(&1.date))
  end

  # `{ref, label, names to check}` for each thing eaten at the meal.
  defp items(meal, ingredients_by_recipe) do
    recipes =
      for r <- meal.recipe_user_meals, %{title: title} <- [r.recipe] do
        {{:recipe, r.recipe_id}, title, [title | Map.get(ingredients_by_recipe, r.recipe_id, [])]}
      end

    ingredients =
      for i <- meal.ingredient_user_meals, %{name: name} <- [i.ingredient] do
        {{:ingredient, i.ingredient_id}, name, [name]}
      end

    foods =
      for f <- meal.free_food_user_meals, is_binary(f.name), do: {{:food, f.id}, f.name, [f.name]}

    recipes ++ ingredients ++ foods
  end
end
