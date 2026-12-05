defmodule MehungryWeb.Api.V1.PreferencesController do
  @moduledoc """
  Onboarding & dietary preferences (spec §7): the static wizard vocabulary plus
  the current user's selections. Backed by `UserProfile.diet` /
  `lactose_intolerant` (via `Accounts.Profiles`) and the food preferences,
  allergens, fasting and kitchen of `Accounts.FoodPreferences` — the same
  functions the web onboarding wizard and profile panel call.
  """
  use MehungryWeb, :controller

  import MehungryWeb.Api.V1.JSON.Helpers

  alias Mehungry.Accounts
  alias Mehungry.Food.{Allergens, PreferenceFood, PreferenceFoods}

  action_fallback MehungryWeb.Api.V1.FallbackController

  # Language labels are always shown in their own language, so they are not
  # translated. Diet/intolerance labels ARE localized to the request locale
  # (set on the process by `SetLocale`) — same gettext msgids as the web
  # onboarding wizard (`onboarding/form_component.ex`).
  @languages [%{code: "en", label: "EN — English"}, %{code: "el", label: "ΕΛ — Ελληνικά"}]

  @doc "GET /api/v1/preferences/options — static wizard vocabulary (localized)."
  def options(conn, _params) do
    json(
      conn,
      data(%{
        languages: @languages,
        diets: diets(),
        intolerances: intolerances(),
        allergens: Enum.map(Allergens.options(locale()), &%{key: &1.code, label: &1.label}),
        food_intolerances:
          Enum.map(Allergens.intolerance_options(locale()), &%{key: &1.code, label: &1.label}),
        fasting: [
          %{key: "none", label: gettext("No")},
          %{key: "wed_fri", label: gettext("Wednesdays & Fridays")},
          %{key: "periods", label: gettext("Fasting periods")},
          %{key: "all", label: gettext("Both")}
        ],
        cooking_time: [
          %{key: "quick", label: gettext("≤ 20 min")},
          %{key: "normal", label: gettext("≤ 45 min")},
          %{key: "any", label: gettext("No limit")}
        ],
        budget: [
          %{key: "tight", label: gettext("Tight")},
          %{key: "normal", label: gettext("Normal")},
          %{key: "flexible", label: gettext("Flexible")}
        ],
        who_cooks: [
          %{key: "me", label: gettext("Me")},
          %{key: "partner", label: gettext("My partner")},
          %{key: "family", label: gettext("Family member")},
          %{key: "rarely", label: gettext("I rarely cook")}
        ],
        food_levels: ["love", "try", "never"],
        food_groups: food_groups()
      })
    )
  end

  defp diets do
    [
      %{key: "omnivore", label: gettext("Omnivore")},
      %{key: "vegetarian", label: gettext("Vegetarian")},
      %{key: "vegan", label: gettext("Vegan")},
      %{key: "pescatarian", label: gettext("Pescatarian")}
    ]
  end

  defp intolerances do
    [%{key: "lactose", label: gettext("I am lactose intolerant")}]
  end

  defp locale do
    case Gettext.get_locale(MehungryWeb.Gettext) do
      "el" -> "el"
      _ -> "en"
    end
  end

  # The admin-curated "Foods you enjoy" list, grouped (spec §7).
  defp food_groups do
    for {group, foods} <- PreferenceFoods.grouped_active() do
      %{
        key: group,
        label: PreferenceFoods.group_label(group, locale()),
        foods:
          Enum.map(
            foods,
            &%{id: &1.id, label: PreferenceFood.label(&1, locale()), emoji: &1.emoji}
          )
      }
    end
  end

  @doc "GET /api/v1/me/preferences — current selections + onboarding_level."
  def show(conn, _params) do
    profile = profile!(conn)
    json(conn, data(preferences_map(profile)))
  end

  @doc """
  PUT /api/v1/me/preferences — update diet/intolerances/language and, when sent,
  the food-safety + kitchen fields and the food levels (`food_preferences`,
  replacing the whole list).
  """
  def update(conn, params) do
    profile = profile!(conn)
    user_id = profile.user_id

    with {:ok, profile} <-
           Accounts.update_user_profile(profile, profile_attrs(params) |> with_rules(profile)),
         {:ok, _profile} <- maybe_update_safety(profile, params),
         :ok <- maybe_put_levels(user_id, params) do
      json(conn, data(preferences_map(Accounts.get_user_profile_by_user_id(user_id))))
    end
  end

  # A diet or lactose change rebuilds the food-category rules, exactly like the
  # web onboarding wizard and profile form (`Accounts.diet_category_rules/3`).
  defp with_rules(attrs, profile) do
    if Map.has_key?(attrs, :diet) or Map.has_key?(attrs, :lactose_intolerant) do
      diet = Map.get(attrs, :diet, profile.diet)
      lactose? = Map.get(attrs, :lactose_intolerant, profile.lactose_intolerant)

      Map.put(
        attrs,
        :user_category_rules,
        Accounts.diet_category_rules(profile.user_id, diet, lactose?)
      )
    else
      attrs
    end
  end

  @safety_keys ~w(allergens food_intolerances intolerance_note fasting cooking_time budget who_cooks)

  defp maybe_update_safety(profile, params) do
    attrs =
      params
      |> Map.take(@safety_keys)
      |> rename("food_intolerances", "intolerances")
      |> legacy_lactose(profile, params)

    if attrs == %{}, do: {:ok, profile}, else: Accounts.update_food_safety(profile, attrs)
  end

  defp rename(map, from, to) do
    case Map.pop(map, from) do
      {nil, map} -> map
      {value, map} -> Map.put(map, to, value)
    end
  end

  # An older client sends only `intolerances: ["lactose"]`: keep the food
  # intolerance list in step with it.
  defp legacy_lactose(attrs, profile, %{"intolerances" => list} = params)
       when is_list(list) and not is_map_key(params, "food_intolerances") do
    current = List.delete(profile.intolerances || [], "lactose")

    Map.put(
      attrs,
      "intolerances",
      if("lactose" in list, do: current ++ ["lactose"], else: current)
    )
  end

  defp legacy_lactose(attrs, _profile, _params), do: attrs

  defp maybe_put_levels(user_id, %{"food_preferences" => list}) when is_list(list) do
    levels =
      for %{"id" => id, "level" => level} <- list, into: %{}, do: {id, level}

    Accounts.put_food_preferences(user_id, levels)
  end

  defp maybe_put_levels(_user_id, %{"food_preferences" => _}), do: {:error, :bad_request}
  defp maybe_put_levels(_user_id, _params), do: :ok

  # ── helpers ────────────────────────────────────────────────────────────

  defp profile!(conn), do: Accounts.get_user_profile_by_user_id(conn.assigns.current_user.id)

  defp preferences_map(profile) do
    %{
      language: profile.language_preference,
      diet: profile.diet,
      intolerances: if(profile.lactose_intolerant, do: ["lactose"], else: []),
      onboarding_level: profile.onboarding_level,
      allergens: profile.allergens || [],
      food_intolerances: profile.intolerances || [],
      intolerance_note: profile.intolerance_note,
      fasting: profile.fasting || "none",
      cooking_time: profile.cooking_time,
      budget: profile.budget,
      who_cooks: profile.who_cooks,
      food_preferences:
        profile.user_id
        |> Accounts.food_preference_levels()
        |> Enum.map(fn {id, level} -> %{id: id, level: level} end)
        |> Enum.sort_by(& &1.id),
      food_preferences_complete: Accounts.food_preferences_complete?(profile.user_id),
      food_preferences_updated_at: profile.food_preferences_updated_at
    }
  end

  defp profile_attrs(params) do
    %{}
    |> put_if(params, "language", :language_preference)
    |> put_if(params, "diet", :diet)
    |> put_if(params, "onboarding_level", :onboarding_level)
    |> maybe_put_intolerances(params)
  end

  defp put_if(attrs, params, source_key, target_key) do
    case Map.fetch(params, source_key) do
      {:ok, value} -> Map.put(attrs, target_key, value)
      :error -> attrs
    end
  end

  defp maybe_put_intolerances(attrs, %{"intolerances" => list}) when is_list(list) do
    Map.put(attrs, :lactose_intolerant, "lactose" in list)
  end

  defp maybe_put_intolerances(attrs, _params), do: attrs
end
