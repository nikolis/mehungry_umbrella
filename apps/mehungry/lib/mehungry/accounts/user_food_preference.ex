defmodule Mehungry.Accounts.UserFoodPreference do
  @moduledoc """
  One food a person marked in "Foods you enjoy": `"love"`, `"try"` (willing to
  try) or `"never"`. A food left at "fine" has no row. See
  `Mehungry.Accounts.FoodPreferences`.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @levels ~w(love try never)

  schema "user_food_preferences" do
    field :level, :string

    belongs_to :user, Mehungry.Accounts.User
    belongs_to :preference_food, Mehungry.Food.PreferenceFood

    timestamps()
  end

  def levels, do: @levels

  def changeset(row, attrs) do
    row
    |> cast(attrs, [:user_id, :preference_food_id, :level])
    |> validate_required([:user_id, :preference_food_id, :level])
    |> validate_inclusion(:level, @levels)
    |> unique_constraint([:user_id, :preference_food_id])
  end
end
