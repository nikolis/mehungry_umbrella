defmodule Mehungry.Accounts.UserProfile do
  use Ecto.Schema
  import Ecto.Changeset

  schema "user_profiles" do
    field :alias, :string
    field :intro, :string
    field :onboarding_level, :integer
    field :language_preference, :string, default: "en"
    field :daily_calorie_target, :integer
    field :diet, :string, default: "omnivore"
    # "normal" | "content_creator" — set only through `profile_type_changeset/2`
    # (the profile's own switch), never by the general profile form or the API.
    field :profile_type, :string, default: "normal"
    field :lactose_intolerant, :boolean, default: false
    # Personal free-text "foods I avoid" list (one food per entry). Surfaced on
    # the calendar to flag logged meals containing one; mirrors a meal
    # blueprint's `avoid_foods` but user-owned, not nutritionist-gated.
    field :avoid_foods, {:array, :string}, default: []
    # The meal blueprint the user is currently following on their calendar
    # (persists the selection across sessions until they switch or stop).
    field :followed_blueprint_id, :id
    # Where the person lives (ISO-2). Only used to pick fruit that is in season there
    # for AI meal plans (Mehungry.Food.SeasonalAvailability); never shown publicly.
    field :country, :string, default: "GR"

    # Food safety + kitchen, asked at onboarding (see Accounts.FoodPreferences and
    # docs/features/food_preferences.md). Set only through `food_safety_changeset/2`.
    # EU-14 allergen codes (Food.Allergens) and intolerance codes — hard rules
    # for the AI planner (except fructose / histamine / other).
    field :allergens, {:array, :string}, default: []
    field :intolerances, {:array, :string}, default: []
    field :intolerance_note, :string
    # Orthodox fasting practice (Food.OrthodoxFasting): none | wed_fri | periods | all
    field :fasting, :string, default: "none"
    field :cooking_time, :string
    field :budget, :string
    field :who_cooks, :string
    # When the person last saved their food preferences (nil = never filled in).
    field :food_preferences_updated_at, :utc_datetime

    belongs_to :user, Mehungry.Accounts.User

    has_many :user_category_rules, Mehungry.Accounts.UserCategoryRule, on_replace: :delete
    has_many :user_ingredient_rules, Mehungry.Accounts.UserIngredientRule

    timestamps()
  end

  @doc false
  @profile_types ~w(normal content_creator)

  @doc "The profile types a person can choose between."
  def profile_types, do: @profile_types

  @doc "Changes only the profile type (`\"normal\"` or `\"content_creator\"`)."
  def profile_type_changeset(user_profile, type) do
    user_profile
    |> cast(%{profile_type: type}, [:profile_type])
    |> validate_required([:profile_type])
    |> validate_inclusion(:profile_type, @profile_types)
  end

  @cooking_times ~w(quick normal any)
  @budgets ~w(tight normal flexible)
  @who_cooks ~w(me partner family rarely)

  def cooking_times, do: @cooking_times
  def budgets, do: @budgets
  def who_cooks_options, do: @who_cooks

  @doc """
  Changes the food-safety and kitchen fields (allergens, intolerances, fasting,
  cooking time, budget, who cooks). Keeps the older `lactose_intolerant` flag in
  step with the "lactose" intolerance and stamps `food_preferences_updated_at`.
  """
  def food_safety_changeset(user_profile, attrs) do
    user_profile
    |> cast(attrs, [
      :allergens,
      :intolerances,
      :intolerance_note,
      :fasting,
      :cooking_time,
      :budget,
      :who_cooks
    ])
    |> update_change(:allergens, &clean_codes/1)
    |> update_change(:intolerances, &clean_codes/1)
    |> validate_subset(:allergens, Mehungry.Food.Allergens.codes())
    |> validate_subset(:intolerances, Mehungry.Food.Allergens.intolerance_codes())
    |> validate_inclusion(:fasting, Mehungry.Food.OrthodoxFasting.practices())
    |> validate_inclusion(:cooking_time, @cooking_times)
    |> validate_inclusion(:budget, @budgets)
    |> validate_inclusion(:who_cooks, @who_cooks)
    |> validate_length(:intolerance_note, max: 200)
    |> sync_lactose()
    |> put_change(:food_preferences_updated_at, DateTime.utc_now() |> DateTime.truncate(:second))
  end

  defp clean_codes(codes) when is_list(codes),
    do: codes |> Enum.map(&to_string/1) |> Enum.reject(&(&1 == "")) |> Enum.uniq()

  defp clean_codes(_), do: []

  defp sync_lactose(changeset) do
    case get_change(changeset, :intolerances) do
      nil -> changeset
      list -> put_change(changeset, :lactose_intolerant, "lactose" in list)
    end
  end

  # The other direction: the older lactose switch (profile form, old app builds)
  # adds or removes "lactose" in the intolerances list.
  defp sync_intolerances(changeset) do
    case get_change(changeset, :lactose_intolerant) do
      nil ->
        changeset

      lactose? ->
        rest = List.delete(get_field(changeset, :intolerances) || [], "lactose")
        put_change(changeset, :intolerances, if(lactose?, do: rest ++ ["lactose"], else: rest))
    end
  end

  def changeset(user_profile, attrs) do
    user_profile
    |> cast(attrs, [
      :alias,
      :intro,
      :user_id,
      :onboarding_level,
      :language_preference,
      :daily_calorie_target,
      :diet,
      :lactose_intolerant,
      :avoid_foods,
      :followed_blueprint_id,
      :country
    ])
    |> validate_required([:user_id])
    |> validate_inclusion(:country, Mehungry.Food.SeasonalAvailability.supported_country_codes())
    |> validate_number(:daily_calorie_target, greater_than: 0, less_than: 20_000)
    |> validate_inclusion(:diet, ~w(omnivore vegetarian vegan pescatarian))
    |> sync_intolerances()
    |> cast_assoc(:user_category_rules,
      with: &Mehungry.Accounts.UserCategoryRule.changeset/2
    )
    |> cast_assoc(:user_ingredient_rules)
  end
end
