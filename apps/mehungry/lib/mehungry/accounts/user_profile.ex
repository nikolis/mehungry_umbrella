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
    |> cast_assoc(:user_category_rules,
      with: &Mehungry.Accounts.UserCategoryRule.changeset/2
    )
    |> cast_assoc(:user_ingredient_rules)
  end
end
