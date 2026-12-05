defmodule Mehungry.Food.PreferenceFoods do
  @moduledoc """
  The admin-curated list of foods (`Mehungry.Food.PreferenceFood`) people mark as
  love / willing to try / never in "Foods you enjoy". Curated on
  `/professional/preference-foods`; read by onboarding, the profile and the
  mobile `/api/v1/preferences/options`. See docs/features/food_preferences.md.
  """

  import Ecto.Query

  alias Mehungry.Repo
  alias Mehungry.Accounts.UserFoodPreference
  alias Mehungry.Food.PreferenceFood

  @doc "The food groups, in display order."
  def groups, do: PreferenceFood.groups()

  @doc "Display label of a food group in `locale`."
  def group_label(group, locale \\ "en")
  def group_label("proteins", "el"), do: "Πρωτεΐνες"
  def group_label("starches", "el"), do: "Άμυλα"
  def group_label("vegetables", "el"), do: "Λαχανικά"
  def group_label("fruit", "el"), do: "Φρούτα"
  def group_label("dairy", "el"), do: "Γαλακτοκομικά"
  def group_label("fats_spreads", "el"), do: "Λιπαρά & αλείμματα"
  def group_label("sweets_snacks", "el"), do: "Γλυκά & σνακ"
  def group_label("drinks", "el"), do: "Ροφήματα"
  def group_label("proteins", _), do: "Proteins"
  def group_label("starches", _), do: "Starches"
  def group_label("vegetables", _), do: "Vegetables"
  def group_label("fruit", _), do: "Fruit"
  def group_label("dairy", _), do: "Dairy"
  def group_label("fats_spreads", _), do: "Fats & spreads"
  def group_label("sweets_snacks", _), do: "Sweets & snacks"
  def group_label("drinks", _), do: "Drinks"
  def group_label(group, _), do: group

  @doc "Active foods, ordered by group then position."
  def list_active do
    from(f in PreferenceFood, where: f.active)
    |> ordered()
    |> Repo.all()
    |> with_icons()
  end

  @doc "Active foods grouped: `[{group, [food]}]` in group display order (empty groups left out)."
  def grouped_active do
    by_group = Enum.group_by(list_active(), & &1.group)

    for group <- groups(), foods = Map.get(by_group, group, []), foods != [], do: {group, foods}
  end

  @doc "Every food in `group` (active or not), by position — the admin list."
  def list_group(group) do
    from(f in PreferenceFood, where: f.group == ^group)
    |> ordered()
    |> Repo.all()
    |> with_icons()
  end

  @doc "`%{group => count}` of every food (active or not)."
  def group_counts do
    from(f in PreferenceFood, group_by: f.group, select: {f.group, count(f.id)})
    |> Repo.all()
    |> Map.new()
  end

  @doc "`%{food_id => %{love: n, try: n, never: n}}` — how many people marked each food."
  def level_counts do
    from(p in UserFoodPreference,
      group_by: [p.preference_food_id, p.level],
      select: {p.preference_food_id, p.level, count(p.id)}
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn {id, level, n}, acc ->
      Map.update(
        acc,
        id,
        %{String.to_existing_atom(level) => n},
        &Map.put(&1, String.to_existing_atom(level), n)
      )
    end)
  end

  def get!(id), do: Repo.get!(PreferenceFood, id)

  @doc "Foods by id (active or not), with icons — for showing a person's marks."
  def get_many(ids) when is_list(ids) do
    from(f in PreferenceFood, where: f.id in ^ids)
    |> ordered()
    |> Repo.all()
    |> with_icons()
  end

  def change(%PreferenceFood{} = food, attrs \\ %{}), do: PreferenceFood.changeset(food, attrs)

  @doc "Adds a food at the end of its group."
  def create(attrs) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
    position = next_position(attrs["group"])

    %PreferenceFood{}
    |> PreferenceFood.changeset(Map.put_new(attrs, "position", position))
    |> Repo.insert()
  end

  def update(%PreferenceFood{} = food, attrs),
    do: food |> PreferenceFood.changeset(attrs) |> Repo.update()

  @doc "Moves a food one place up (`:up`) or down (`:down`) within its group."
  def move(%PreferenceFood{} = food, direction) when direction in [:up, :down] do
    siblings = list_group(food.group)
    index = Enum.find_index(siblings, &(&1.id == food.id))
    other_index = if direction == :up, do: index - 1, else: index + 1

    if other_index < 0 or other_index >= length(siblings) do
      {:ok, food}
    else
      reordered =
        siblings
        |> List.replace_at(index, Enum.at(siblings, other_index))
        |> List.replace_at(other_index, food)

      Repo.transaction(fn ->
        reordered
        |> Enum.with_index(1)
        |> Enum.each(fn {f, pos} ->
          from(p in PreferenceFood, where: p.id == ^f.id) |> Repo.update_all(set: [position: pos])
        end)

        get!(food.id)
      end)
    end
  end

  defp next_position(group) do
    (from(f in PreferenceFood, where: f.group == ^group, select: max(f.position))
     |> Repo.one() || 0) + 1
  end

  defp ordered(query), do: order_by(query, [f], asc: f.group, asc: f.position, asc: f.id)

  # A food with no emoji of its own shows its linked ingredient's icon.
  defp with_icons(foods) do
    ids =
      foods
      |> Enum.filter(&(blank?(&1.emoji) and &1.ingredient_id))
      |> Enum.map(& &1.ingredient_id)

    icons = if ids == [], do: %{}, else: Mehungry.Food.ingredient_icons(ids)

    Enum.map(foods, fn f ->
      if blank?(f.emoji), do: %{f | emoji: Map.get(icons, f.ingredient_id, "🍽️")}, else: f
    end)
  end

  defp blank?(value), do: value in [nil, ""]
end
