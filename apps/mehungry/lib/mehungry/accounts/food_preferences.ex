defmodule Mehungry.Accounts.FoodPreferences do
  @moduledoc """
  A person's food preferences, food safety and kitchen — asked at onboarding
  (steps 2–4), edited on the profile and through `/api/v1/me/preferences`.

    * **Foods** (`user_food_preferences`): per admin-curated food
      (`Food.PreferenceFood`) a level `"love"`, `"try"` (willing to try) or
      `"never"`; "fine" is no row.
    * **Safety** (`user_profiles`): EU-14 `allergens`, `intolerances` (+ note) and
      Orthodox `fasting` practice. Kept apart from taste on purpose: these are
      hard rules for the planner.
    * **Kitchen** (`user_profiles`): `cooking_time`, `budget`, `who_cooks`.

  `summary/1` is the one read shape every surface uses (AI planners, the
  nutritionist's client card, the API).
  """

  import Ecto.Query

  alias Mehungry.Repo
  alias Mehungry.Accounts.{Profiles, UserFoodPreference, UserProfile}
  alias Mehungry.Food.PreferenceFoods

  def levels, do: UserFoodPreference.levels()

  @doc "`%{preference_food_id => level}` for the person."
  def levels_for_user(user_id) do
    from(p in UserFoodPreference,
      where: p.user_id == ^user_id,
      select: {p.preference_food_id, p.level}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Sets one food's level for the person (`nil` or `"fine"` clears it) and stamps
  the profile as filled in.
  """
  def set_level(user_id, food_id, level) when level in [nil, "fine"] do
    from(p in UserFoodPreference,
      where: p.user_id == ^user_id and p.preference_food_id == ^food_id
    )
    |> Repo.delete_all()

    touch(user_id)
    :ok
  end

  def set_level(user_id, food_id, level) do
    result =
      %UserFoodPreference{}
      |> UserFoodPreference.changeset(%{
        user_id: user_id,
        preference_food_id: food_id,
        level: level
      })
      |> Repo.insert(
        on_conflict: [set: [level: level, updated_at: NaiveDateTime.utc_now(:second)]],
        conflict_target: [:user_id, :preference_food_id]
      )

    with {:ok, _row} <- result do
      touch(user_id)
      :ok
    end
  end

  @doc """
  Replaces all the person's food levels with `levels` (`%{food_id => level}`;
  ids may be strings, "fine"/nil entries are dropped; unknown food ids are
  ignored) and stamps the profile.
  """
  def put_levels(user_id, levels) when is_map(levels) do
    known = MapSet.new(PreferenceFoods.list_active(), & &1.id)
    now = NaiveDateTime.utc_now(:second)

    rows =
      for {id, level} <- levels,
          id = to_int(id),
          id && MapSet.member?(known, id),
          level in UserFoodPreference.levels() do
        %{
          user_id: user_id,
          preference_food_id: id,
          level: level,
          inserted_at: now,
          updated_at: now
        }
      end

    Repo.transaction(fn ->
      from(p in UserFoodPreference, where: p.user_id == ^user_id) |> Repo.delete_all()
      if rows != [], do: Repo.insert_all(UserFoodPreference, rows)
      touch(user_id)
    end)

    :ok
  end

  @doc """
  Saves the safety + kitchen fields (allergens, intolerances, intolerance_note,
  fasting, cooking_time, budget, who_cooks) on the person's profile.
  """
  def update_safety(%UserProfile{} = profile, attrs) do
    changeset = UserProfile.food_safety_changeset(profile, attrs)
    lactose_changed? = Ecto.Changeset.changed?(changeset, :lactose_intolerant)

    with {:ok, updated} <- Repo.update(changeset) do
      # Lactose also drives the dairy category rule (feed filter, grading).
      if lactose_changed?, do: Profiles.rebuild_diet_category_rules(updated), else: {:ok, updated}
    end
  end

  def update_safety(user_id, attrs) when is_integer(user_id),
    do: user_id |> profile!() |> update_safety(attrs)

  @doc """
  Everything about the person's food preferences in one map:

      %{
        love: [%PreferenceFood{}], try: [...], never: [...],
        allergens: ["peanuts"], intolerances: ["lactose"], intolerance_note: nil,
        fasting: "wed_fri", cooking_time: "quick", budget: "tight", who_cooks: "partner",
        updated_at: ~U[...] | nil,
        complete?: boolean   # saved at least once AND at least one food marked —
                             # false keeps the "add your preferences" nudge showing
      }
  """
  def summary(user_id) do
    profile = Profiles.get_user_profile_by_user_id(user_id)
    levels = levels_for_user(user_id)
    foods = levels |> Map.keys() |> PreferenceFoods.get_many()
    by_level = Enum.group_by(foods, &Map.fetch!(levels, &1.id))

    %{
      love: Map.get(by_level, "love", []),
      try: Map.get(by_level, "try", []),
      never: Map.get(by_level, "never", []),
      allergens: (profile && profile.allergens) || [],
      intolerances: (profile && profile.intolerances) || [],
      intolerance_note: profile && profile.intolerance_note,
      fasting: (profile && profile.fasting) || "none",
      cooking_time: profile && profile.cooking_time,
      budget: profile && profile.budget,
      who_cooks: profile && profile.who_cooks,
      updated_at: profile && profile.food_preferences_updated_at,
      complete?:
        not is_nil(profile && profile.food_preferences_updated_at) and map_size(levels) > 0
    }
  end

  @doc """
  True once the person has saved their food preferences and marked at least one
  food (skipping "Foods you enjoy" keeps the nudge showing).
  """
  def complete?(user_id) do
    from(p in UserProfile,
      join: f in UserFoodPreference,
      on: f.user_id == p.user_id,
      where: p.user_id == ^user_id and not is_nil(p.food_preferences_updated_at),
      select: true
    )
    |> Repo.exists?()
  end

  @doc "True when the summary holds nothing at all (no foods, safety or kitchen answers)."
  def empty?(summary) do
    summary.love == [] and summary.try == [] and summary.never == [] and
      summary.allergens == [] and summary.intolerances == [] and summary.fasting in [nil, "none"] and
      is_nil(summary.cooking_time) and is_nil(summary.budget) and is_nil(summary.who_cooks)
  end

  defp touch(user_id) do
    from(p in UserProfile, where: p.user_id == ^user_id)
    |> Repo.update_all(set: [food_preferences_updated_at: DateTime.utc_now(:second)])
  end

  defp profile!(user_id) do
    Profiles.get_user_profile_by_user_id(user_id) ||
      raise ArgumentError, "no profile for user #{user_id}"
  end

  defp to_int(id) when is_integer(id), do: id

  defp to_int(id) when is_binary(id) do
    case Integer.parse(id) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp to_int(_), do: nil
end
