defmodule Mehungry.Professionals.ClientCalendarAccess do
  @moduledoc """
  What a nutritionist may see of a client's own calendar (outside review
  D-3/D-7 follow-up).

  With the client's health-data consent (`Professionals.clinical_consent_granted?/1`)
  the nutritionist sees the whole calendar, including what the client logged
  themselves, the changes they made to planned meals and their "I ate this"
  ticks. Without it they see and touch only the meals they planned themselves
  and the client never changed (`History.planned_untouched?/2`), never a tick.

  The scope is read again on every call, so a withdrawal takes effect on the
  next load or request. Callers check the assignment themselves
  (`Professionals.get_assignment/2`); this module only decides the scope.
  """

  alias Mehungry.{History, Professionals}

  @doc """
  `%{consent?: boolean, opts: keyword}` for `professional_id` reading
  `client_id`'s calendar. `opts` is `[]` with consent, else
  `[planned_by: professional_id]` — the option the `History` range loaders,
  counts, copies and deletes take.
  """
  def scope(professional_id, client_id) do
    if Professionals.clinical_consent_granted?(client_id),
      do: %{consent?: true, opts: []},
      else: %{consent?: false, opts: [planned_by: professional_id]}
  end

  @doc """
  The client's meals from `from` to `to` (both days included) as the
  nutritionist may see them: `%{consent?, opts, meals}` (`consent?` and `opts`
  as in `scope/2`, read with the meals). `shape` is `:calendar`
  (`History.list_calendar_user_meals/4`, the web calendar) or `:full`
  (`History.list_user_meals_in_range/4`, the API). Without consent every
  recipe's ticks are emptied as well. The one loader the web client calendar
  and `GET /api/v1/nutritionist/clients/:id/meals` share.
  """
  def meals(professional_id, client_id, %Date{} = from, %Date{} = to, shape \\ :calendar) do
    %{consent?: consent?, opts: opts} = scope = scope(professional_id, client_id)

    meals =
      case shape do
        :calendar -> History.list_calendar_user_meals(client_id, from, to, opts)
        :full -> History.list_user_meals_in_range(client_id, from, to, opts)
      end

    meals = if consent?, do: meals, else: Enum.map(meals, &drop_ticks/1)

    Map.put(scope, :meals, meals)
  end

  @doc "Whether `meal` is inside `scope` (from `scope/2`)."
  def visible?(%{consent?: true}, _meal), do: true

  def visible?(%{opts: opts}, meal),
    do: History.planned_untouched?(meal, Keyword.get(opts, :planned_by))

  defp drop_ticks(meal) do
    meal = %{meal | consume_recipe_user_meals: []}

    case meal.recipe_user_meals do
      rums when is_list(rums) ->
        %{meal | recipe_user_meals: Enum.map(rums, &%{&1 | consume_recipe_user_meals: []})}

      _ ->
        meal
    end
  end
end
