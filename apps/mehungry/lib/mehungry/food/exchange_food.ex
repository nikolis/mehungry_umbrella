defmodule Mehungry.Food.ExchangeFood do
  @moduledoc """
  One food in an exchange group (worklist Phase 4): `portion_g` grams of the
  ingredient make one exchange of `group` — computed from the ingredient's own
  USDA nutrients by `Mehungry.Food.Exchanges` — with an optional household
  measure in English and Greek ("1 slice" / "1 φέτα").
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "exchange_foods" do
    field(:group, :string)
    field(:portion_g, :float)
    field(:name_en, :string)
    field(:name_el, :string)
    field(:measure_en, :string)
    field(:measure_el, :string)
    field(:position, :integer, default: 0)
    # A practice's own food (8-G): only that nutritionist's lists show it; nil
    # for the standard list.
    field(:professional_id, :id)
    # Set when a practice's own portion replaces the standard one (5-G): the
    # standard grams and measures, kept to show beside it and to reset to.
    field(:standard, :map, virtual: true)

    belongs_to(:ingredient, Mehungry.Food.Ingredient)

    timestamps()
  end

  @doc false
  def changeset(food, attrs) do
    food
    |> cast(attrs, [
      :ingredient_id,
      :group,
      :portion_g,
      :name_en,
      :name_el,
      :measure_en,
      :measure_el,
      :position,
      :professional_id
    ])
    |> validate_required([:ingredient_id, :group, :portion_g])
    |> validate_inclusion(:group, Mehungry.Food.Exchanges.group_keys())
    |> validate_number(:portion_g, greater_than: 0)
    |> unique_constraint([:ingredient_id, :group], name: :exchange_foods_standard_unique)
    |> unique_constraint([:ingredient_id, :group], name: :exchange_foods_practice_unique)
    |> foreign_key_constraint(:ingredient_id)
  end
end
