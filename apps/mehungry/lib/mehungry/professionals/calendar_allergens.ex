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

  @doc "`hits/4` with the allergies already loaded; `opts` as `marks_for/5`."
  def hits_for(allergies, client_id, %Date{} = from, %Date{} = to, opts \\ []) do
    allergies |> marks_for(client_id, from, to, opts) |> Enum.filter(&(&1.codes != []))
  end

  @doc """
  Every item marked on any view of the client's meals (7-B):
  `[%{meal_id, date, meal_type, item, ref, codes, low_lactose}]`, `ref` being
  `{:recipe | :ingredient | :food, id}`. An item is listed when it holds an
  allergy (`codes`) or is a low-lactose dairy food a lactose-intolerant client
  eats on purpose (`low_lactose`). `hits_for/5` keeps the first kind.

  `opts[:locale]` (7-C) names each `item` in the workspace language — recipe
  translations, food names verified or still AI drafts — and checks those names
  too, next to the catalogue's. `opts[:planned_by]` checks only that person's
  untouched meals (`History.list_calendar_user_meals/4`, a client without
  health-data consent seen by their nutritionist).
  """
  def marks_for(allergies, client_id, %Date{} = from, %Date{} = to, opts \\ []) do
    if ClientAllergies.checkable?(allergies),
      do:
        marks_for_meals(
          allergies,
          History.list_calendar_user_meals(
            client_id,
            from,
            to,
            Keyword.take(opts, [:planned_by])
          ),
          opts
        ),
      else: []
  end

  @doc """
  `marks_for/5` over meals already loaded with `History.list_calendar_user_meals/3`,
  so a page that has the week in hand checks it without fetching it again.
  """
  def marks_for_meals(allergies, meals, opts \\ []) when is_list(meals) do
    if ClientAllergies.checkable?(allergies),
      do: meal_marks(meals, allergies, opts[:locale]),
      else: []
  end

  @doc "`hits_for/5` over meals already loaded (see `marks_for_meals/3`)."
  def hits_for_meals(allergies, meals, opts \\ []) when is_list(meals) do
    allergies |> marks_for_meals(meals, opts) |> Enum.filter(&(&1.codes != []))
  end

  @doc """
  The marks that stop a week from being sent or printed for the client (9-D):
  an item holding one of the client's allergies or a food they must always
  avoid. An intolerance alone (lactose) is marked but does not block.
  """
  def blocking(marks) do
    intolerances = Mehungry.Food.Allergens.intolerance_codes()

    Enum.filter(marks, fn m ->
      Enum.any?(m.codes || [], &(&1 not in intolerances))
    end)
  end

  @doc """
  Removes the marked items from the client's meals (9-D "Remove and print"):
  each `{meal_id, ref}` row, only on `client_id`'s own meals; a meal left
  with nothing on it is removed too. Returns the number of items removed.
  """
  def remove_items(client_id, marks) do
    alias Mehungry.History.{FreeFoodUserMeal, IngredientUserMeal, RecipeUserMeal, UserMeal}
    import Ecto.Query
    repo = Mehungry.Repo

    meal_ids =
      from(m in UserMeal,
        where: m.user_id == ^client_id and m.id in ^Enum.map(marks, & &1.meal_id),
        select: m.id
      )
      |> repo.all()
      |> MapSet.new()

    mine = Enum.filter(marks, &MapSet.member?(meal_ids, &1.meal_id))

    {:ok, removed} =
      repo.transaction(fn ->
        removed =
          Enum.reduce(mine, 0, fn %{meal_id: meal_id, ref: ref}, n ->
            query =
              case ref do
                {:recipe, id} ->
                  from(r in RecipeUserMeal,
                    where: r.user_meal_id == ^meal_id and r.recipe_id == ^id
                  )

                {:ingredient, id} ->
                  from(i in IngredientUserMeal,
                    where: i.user_meal_id == ^meal_id and i.ingredient_id == ^id
                  )

                {:food, id} ->
                  from(f in FreeFoodUserMeal, where: f.user_meal_id == ^meal_id and f.id == ^id)
              end

            {count, _} = repo.delete_all(query)
            n + count
          end)

        for id <- MapSet.to_list(meal_ids) do
          empty? =
            not repo.exists?(from(r in RecipeUserMeal, where: r.user_meal_id == ^id)) and
              not repo.exists?(from(i in IngredientUserMeal, where: i.user_meal_id == ^id)) and
              not repo.exists?(from(f in FreeFoodUserMeal, where: f.user_meal_id == ^id))

          if empty?, do: repo.delete_all(from(m in UserMeal, where: m.id == ^id))
        end

        removed
      end)

    removed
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

  defp meal_marks(meals, allergies, locale) do
    recipe_ids =
      for m <- meals,
          r <- m.recipe_user_meals,
          is_integer(r.recipe_id),
          uniq: true,
          do: r.recipe_id

    ingredients_by_recipe = Food.ingredient_names_by_recipe(recipe_ids)
    shown = shown_names(meals, recipe_ids, locale)

    for meal <- meals,
        {ref, item, names} <- items(meal, ingredients_by_recipe, shown),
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

  # Recipe titles and food names in `locale` (7-C); empty in English.
  defp shown_names(_meals, _recipe_ids, locale) when locale in [nil, "en", "En"],
    do: %{recipes: %{}, ingredients: %{}}

  defp shown_names(meals, recipe_ids, locale) do
    ingredient_ids = for m <- meals, i <- m.ingredient_user_meals, uniq: true, do: i.ingredient_id

    %{
      recipes:
        for(
          {id, %{title: title}} <- Food.load_recipe_translations_map(recipe_ids, locale),
          is_binary(title) and title != "",
          into: %{},
          do: {id, title}
        ),
      ingredients: Food.workspace_ingredient_names(ingredient_ids, locale)
    }
  end

  # `{ref, label, names to check}` for each thing eaten at the meal; the label is
  # the name shown, and both it and the catalogue name are checked.
  defp items(meal, ingredients_by_recipe, shown) do
    recipes =
      for r <- meal.recipe_user_meals, %{title: title} <- [r.recipe] do
        label = Map.get(shown.recipes, r.recipe_id, title)

        {{:recipe, r.recipe_id}, label,
         Enum.uniq([title, label | Map.get(ingredients_by_recipe, r.recipe_id, [])])}
      end

    ingredients =
      for i <- meal.ingredient_user_meals, %{name: name} <- [i.ingredient] do
        label = Map.get(shown.ingredients, i.ingredient_id, name)
        {{:ingredient, i.ingredient_id}, label, Enum.uniq([name, label])}
      end

    foods =
      for f <- meal.free_food_user_meals, is_binary(f.name), do: {{:food, f.id}, f.name, [f.name]}

    recipes ++ ingredients ++ foods
  end
end
