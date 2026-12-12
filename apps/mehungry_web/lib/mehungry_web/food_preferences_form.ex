defmodule MehungryWeb.FoodPreferencesForm do
  @moduledoc """
  The editing state behind the food-preferences screens (onboarding steps 2–4
  and the profile's Food preferences panel), kept as a plain map so the
  onboarding wizard and the profile panel share one set of event handlers:

      %{allergens: [code], intolerances: [code], intolerance_note: string | nil,
        fasting: string, cooking_time: string | nil, budget: string | nil,
        who_cooks: string | nil, levels: %{food_id => "love" | "try" | "never"},
        open_groups: MapSet}

  Every event the `MehungryWeb.FoodPreferencesComponents` emit starts with
  `"fp_"`; a host forwards those to `handle_event/3`.
  """

  alias Mehungry.Accounts
  alias Mehungry.Food.{Allergens, OrthodoxFasting}
  alias Mehungry.Accounts.UserProfile

  # Tap cycles fine → love → try → never → fine.
  @next %{nil => "love", "love" => "try", "try" => "never", "never" => nil}

  @doc "A form for a person, from their saved summary (or empty for nil)."
  def new(nil), do: new(%{})

  def new(summary) when is_map(summary) do
    levels =
      for level <- ~w(love try never)a,
          food <- Map.get(summary, level, []),
          into: %{},
          do: {food.id, Atom.to_string(level)}

    %{
      allergens: Map.get(summary, :allergens, []),
      intolerances: Map.get(summary, :intolerances, []),
      intolerance_note: Map.get(summary, :intolerance_note),
      fasting: Map.get(summary, :fasting) || "none",
      cooking_time: Map.get(summary, :cooking_time),
      budget: Map.get(summary, :budget),
      who_cooks: Map.get(summary, :who_cooks),
      levels: levels,
      # The first three groups start open.
      open_groups: MapSet.new(~w(proteins starches vegetables))
    }
  end

  @doc "True for an event this module handles."
  def event?("fp_" <> _), do: true
  def event?(_), do: false

  @doc "Applies one `fp_*` event to the form."
  def handle_event("fp_allergen", %{"code" => code}, form) do
    if code in Allergens.codes(),
      do: %{form | allergens: toggle(form.allergens, code)},
      else: form
  end

  def handle_event("fp_intolerance", %{"code" => code}, form) do
    if code in Allergens.intolerance_codes(),
      do: %{form | intolerances: toggle(form.intolerances, code)},
      else: form
  end

  def handle_event("fp_note", %{"intolerance_note" => note}, form),
    do: %{form | intolerance_note: String.slice(note, 0, 200)}

  def handle_event("fp_none", _params, form),
    do: %{form | allergens: [], intolerances: [], intolerance_note: nil, fasting: "none"}

  # The choice travels as `phx-value-choice`, never `phx-value-value`: LiveView
  # overwrites a click's `value` with the button's own `.value` (empty), so
  # fasting and the kitchen answers never saved in a real browser.
  def handle_event("fp_set", %{"field" => field, "choice" => value}, form) do
    case {field, value} do
      {"fasting", v} -> if v in OrthodoxFasting.practices(), do: %{form | fasting: v}, else: form
      {"cooking_time", v} -> set_choice(form, :cooking_time, v, UserProfile.cooking_times())
      {"budget", v} -> set_choice(form, :budget, v, UserProfile.budgets())
      {"who_cooks", v} -> set_choice(form, :who_cooks, v, UserProfile.who_cooks_options())
      _ -> form
    end
  end

  def handle_event("fp_cycle", %{"id" => id}, form) do
    case Integer.parse(to_string(id)) do
      {id, ""} ->
        case Map.fetch!(@next, Map.get(form.levels, id)) do
          nil -> %{form | levels: Map.delete(form.levels, id)}
          level -> %{form | levels: Map.put(form.levels, id, level)}
        end

      _ ->
        form
    end
  end

  def handle_event("fp_group", %{"group" => group}, form) do
    open =
      if MapSet.member?(form.open_groups, group),
        do: MapSet.delete(form.open_groups, group),
        else: MapSet.put(form.open_groups, group)

    %{form | open_groups: open}
  end

  def handle_event(_event, _params, form), do: form

  # Tapping the chosen option again clears it.
  defp set_choice(form, key, value, allowed) do
    cond do
      Map.get(form, key) == value -> Map.put(form, key, nil)
      value in allowed -> Map.put(form, key, value)
      true -> form
    end
  end

  defp toggle(list, code), do: if(code in list, do: List.delete(list, code), else: list ++ [code])

  @doc "The safety + kitchen attrs for `Accounts.update_food_safety/2`."
  def safety_attrs(form) do
    %{
      "allergens" => form.allergens,
      "intolerances" => form.intolerances,
      "intolerance_note" => if("other" in form.intolerances, do: form.intolerance_note),
      "fasting" => form.fasting,
      "cooking_time" => form.cooking_time,
      "budget" => form.budget,
      "who_cooks" => form.who_cooks
    }
  end

  @doc """
  Saves the form for `user_id`: safety + kitchen always, food levels unless
  `foods?: false` (a skipped "Foods you enjoy" step saves no foods).
  """
  def save(user_id, form, opts \\ []) do
    with {:ok, profile} <- Accounts.update_food_safety(user_id, safety_attrs(form)) do
      if Keyword.get(opts, :foods?, true), do: Accounts.put_food_preferences(user_id, form.levels)
      {:ok, profile}
    end
  end
end
