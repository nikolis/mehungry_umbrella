defmodule Mehungry.Food.ReferenceDishRecipe do
  @moduledoc """
  The recipe made for one dish of the reference list (worklist 6-B) and its
  review state. See `Mehungry.Food.ReferenceDishes`.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(generating pending_review approved rejected failed)

  schema "reference_dish_recipes" do
    field :dish_key, :string
    field :group, :string
    field :reference_url, :string
    field :status, :string, default: "generating"
    field :error, :string
    field :source_title, :string
    field :source_ingredients, {:array, :string}, default: []
    # What the automatic checks found ("Onion" for a low-FODMAP dish).
    field :check_issues, {:array, :string}, default: []
    field :reviewed_at, :utc_datetime

    belongs_to :recipe, Mehungry.Food.Recipe
    belongs_to :reviewed_by, Mehungry.Accounts.User

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def changeset(row, attrs) do
    row
    |> cast(attrs, [
      :dish_key,
      :group,
      :reference_url,
      :status,
      :error,
      :recipe_id,
      :source_title,
      :source_ingredients,
      :check_issues,
      :reviewed_by_id,
      :reviewed_at
    ])
    |> validate_required([:dish_key, :group, :reference_url, :status])
    |> validate_inclusion(:status, @statuses)
    |> unique_constraint(:dish_key)
  end
end
