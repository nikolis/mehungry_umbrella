defmodule Mehungry.Food.ExchangeFoodOverride do
  @moduledoc """
  A practice's own portion for one food of the exchange lists (worklist 5-G):
  grams and/or household measures that replace the standard ones on that
  nutritionist's lists and printouts. "Reset to standard" deletes the row.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "exchange_food_overrides" do
    field(:professional_id, :id)
    field(:portion_g, :float)
    field(:measure_en, :string)
    field(:measure_el, :string)
    # The practice took this standard food off its lists (8-G).
    field(:hidden, :boolean, default: false)

    belongs_to(:exchange_food, Mehungry.Food.ExchangeFood)

    timestamps()
  end

  @doc false
  def changeset(override, attrs) do
    override
    |> cast(attrs, [
      :professional_id,
      :exchange_food_id,
      :portion_g,
      :measure_en,
      :measure_el,
      :hidden
    ])
    |> validate_required([:professional_id, :exchange_food_id])
    |> validate_number(:portion_g, greater_than: 0, less_than_or_equal_to: 1000)
    |> unique_constraint([:professional_id, :exchange_food_id])
    |> foreign_key_constraint(:exchange_food_id)
  end
end
