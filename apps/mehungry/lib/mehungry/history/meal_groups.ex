defmodule Mehungry.History.MealGroups do
  @moduledoc """
  Meals a nutritionist puts on several days of a week as **one group** — "Chicken
  Salad, Lunch, Mon Wed Fri" — and edits as one.

  A group has no row of its own: its meals share `user_meals.meal_group_id`, and
  its slot, week and days are read from them. Each day is still a normal calendar
  meal (the client's calendar, nutrition totals and the mobile app see plain
  meals). On the nutritionist's client calendar the group is edited only as a
  whole (`update/5`, `ungroup/2`, `delete/2`); a day the client changes on their
  own calendar leaves the group (`History.update_user_meal/2`).

  **Locked days** are never touched by a group edit: days before today (past days
  are read-only everywhere) and days the client already marked as eaten (their
  consumption record would be lost).
  """

  import Ecto.Query, warn: false

  alias Mehungry.History
  alias Mehungry.History.{ConsumeRecipeUserMeal, UserMeal}
  alias Mehungry.Repo

  @doc """
  Puts the meal (`attrs`, as for `History.create_user_meal/2`) on each of
  `dates` as one new group. Same returns as `History.create_user_meal_on_days/3`.
  """
  def create(attrs, dates, opts \\ []) do
    History.create_user_meal_on_days(
      attrs,
      dates,
      Keyword.put(opts, :meal_group_id, Ecto.UUID.generate())
    )
  end

  @doc """
  The group `group_id` on `user_id`'s calendar, or nil:

      %{id, meal_type, dates: [Date], locked: MapSet<Date>, template: %UserMeal{}}

  `template` is the meal the group's items are read from (a day that can still
  be changed when there is one), loaded like the meal dialog loads a meal.
  """
  def get(user_id, group_id) do
    with {:ok, group_id} <- Ecto.UUID.cast(group_id),
         [_ | _] = meals <- members(user_id, group_id) do
      locked = locked_ids(meals)

      template =
        Enum.find(meals, &(not MapSet.member?(locked, &1.id))) || hd(meals)

      %{
        id: group_id,
        meal_type: template.meal_type,
        dates: Enum.map(meals, &date/1),
        locked: meals |> Enum.filter(&MapSet.member?(locked, &1.id)) |> MapSet.new(&date/1),
        template: History.get_user_meal_raw!(user_id, template.id)
      }
    else
      _ -> nil
    end
  end

  @doc """
  Edits the group as a whole: every day that can still change gets the meal in
  `attrs`, days no longer in `dates` lose it, new days in `dates` gain it. Locked
  days stay exactly as they are (and stay in the group). One transaction.

  Returns `{:ok, [%UserMeal{}]}` (the group's changeable days after the edit),
  `{:error, :not_found | :no_days | :past_day}` or `{:error, %Ecto.Changeset{}}`.
  """
  def update(user_id, group_id, attrs, dates, opts \\ []) do
    today = Date.utc_today()
    dates = Enum.uniq(dates)

    with {:ok, group_id} <- Ecto.UUID.cast(group_id),
         [_ | _] = meals <- members(user_id, group_id),
         true <- dates != [] || {:error, :no_days},
         true <- Enum.all?(dates, &(Date.compare(&1, today) != :lt)) || {:error, :past_day} do
      locked = locked_ids(meals)
      {keep, change} = Enum.split_with(meals, &MapSet.member?(locked, &1.id))
      locked_dates = MapSet.new(keep, &date/1)
      new_dates = dates |> Enum.reject(&MapSet.member?(locked_dates, &1)) |> Enum.sort(Date)

      result =
        Repo.transaction(fn ->
          Enum.each(change, &Repo.delete!/1)

          case new_dates do
            [] ->
              []

            _ ->
              case History.create_user_meal_on_days(
                     Map.put(attrs, "user_id", user_id),
                     new_dates,
                     opts
                     |> Keyword.put(:meal_group_id, group_id)
                     |> Keyword.put(:broadcast, false)
                   ) do
                {:ok, created} -> created
                {:error, reason} -> Repo.rollback(reason)
              end
          end
        end)

      if match?({:ok, _}, result), do: History.broadcast_meals_changed(user_id)
      result
    else
      {:error, _} = error -> error
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Turns the group back into ordinary meals (each editable on its own).
  Returns the number of meals released.
  """
  def ungroup(user_id, group_id) do
    case Ecto.UUID.cast(group_id) do
      {:ok, group_id} ->
        {n, _} =
          from(m in UserMeal, where: m.user_id == ^user_id and m.meal_group_id == ^group_id)
          |> Repo.update_all(set: [meal_group_id: nil])

        if n > 0, do: History.broadcast_meals_changed(user_id)
        {:ok, n}

      :error ->
        {:ok, 0}
    end
  end

  @doc """
  Deletes the group's days that can still change; locked days (past, or already
  eaten) are kept as a record and become ordinary meals. Returns
  `{:ok, deleted_count}`.
  """
  def delete(user_id, group_id) do
    with {:ok, group_id} <- Ecto.UUID.cast(group_id),
         [_ | _] = meals <- members(user_id, group_id) do
      locked = locked_ids(meals)
      {keep, change} = Enum.split_with(meals, &MapSet.member?(locked, &1.id))

      {:ok, _} =
        Repo.transaction(fn ->
          Enum.each(change, &Repo.delete!/1)
          ids = Enum.map(keep, & &1.id)

          from(m in UserMeal, where: m.id in ^ids)
          |> Repo.update_all(set: [meal_group_id: nil])
        end)

      History.broadcast_meals_changed(user_id)
      {:ok, length(change)}
    else
      _ -> {:ok, 0}
    end
  end

  defp members(user_id, group_id) do
    from(m in UserMeal,
      where: m.user_id == ^user_id and m.meal_group_id == ^group_id,
      order_by: [asc: m.start_dt]
    )
    |> Repo.all()
  end

  # Past days, and days the client already marked as eaten.
  defp locked_ids(meals) do
    today = Date.utc_today()
    ids = Enum.map(meals, & &1.id)

    eaten =
      from(c in ConsumeRecipeUserMeal,
        where: c.user_meal_id in ^ids,
        distinct: true,
        select: c.user_meal_id
      )
      |> Repo.all()
      |> MapSet.new()

    meals
    |> Enum.filter(&(Date.compare(date(&1), today) == :lt or MapSet.member?(eaten, &1.id)))
    |> MapSet.new(& &1.id)
  end

  defp date(%UserMeal{start_dt: dt}), do: NaiveDateTime.to_date(dt)
end
