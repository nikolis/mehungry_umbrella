defmodule Mehungry.History.RecipeUserMeal do
  @moduledoc false

  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Food.Recipe
  alias Mehungry.History.UserMeal
  alias Mehungry.History.ConsumeRecipeUserMeal

  schema "history_recipe_user_meals" do
    belongs_to :recipe, Recipe
    belongs_to :user_meal, UserMeal

    # Fractional: "half a portion" is a common instruction. Cooking stays whole.
    field :consume_portions, :float
    field :cooking, :boolean
    field :cooking_portions, :integer

    field :delete, :boolean, virtual: true

    has_many :consume_recipe_user_meals, ConsumeRecipeUserMeal, on_replace: :delete
  end

  @doc """
  Portions as people read them: a whole number stays whole (`2.0` → `2`), a
  fraction stays a fraction (`0.5`). Used wherever `consume_portions` is shown
  or serialized, so the integer-era output (`2`, never `2.0`) is unchanged.
  """
  def normalize_portions(n) when is_float(n) and n == trunc(n), do: trunc(n)
  def normalize_portions(n), do: n

  @doc false
  def changeset(recipe_user_meal, attrs) do
    changeset =
      recipe_user_meal
      |> cast(attrs, [
        :recipe_id,
        :user_meal_id,
        :cooking_portions,
        :cooking,
        :consume_portions,
        :delete
      ])
      |> validate_required([:recipe_id, :cooking_portions, :consume_portions])
      |> validate_number(:consume_portions, greater_than_or_equal_to: 0)
      |> validate_number(:cooking_portions, greater_than_or_equal_to: 0)
      |> cast_assoc(:consume_recipe_user_meals,
        with: &ConsumeRecipeUserMeal.changeset/2,
        required: false
      )

    if get_change(changeset, :delete) do
      %{changeset | action: :delete}
    else
      changeset
    end
  end
end
