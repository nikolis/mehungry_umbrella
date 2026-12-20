defmodule Mehungry.Professionals.SentPlan do
  @moduledoc """
  A week a nutritionist sent to a client, kept as it stood when it was sent
  (plan history, outside review D-5). Written by `Professionals.SentPlans.record/5`
  when a draft is approved (`source: "draft"`) or a week is sent with "Send to
  client" (`source: "calendar"`); never updated afterwards.

  `entries` is one map per meal the nutritionist put on the client's calendar in
  that week (string keys) — meals the client logged are not copied:

      %{"day_index" => 1..7, "meal_type" => "lunch" | nil, "title" => "Lunch",
        "items" => [
          %{"recipe_id", "adapted_from", "name", "servings", "cooking_portions", "leftover"},
          %{"ingredient_id", "name", "quantity", "measurement_unit_id", "ingredient_portion_id"}
        ],
        "free" => [%{"name", "grams", "portion_name", "portions"}]}

  The names are stored so a week still reads after a recipe is deleted.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Accounts.User

  @sources ~w(draft calendar)

  schema "nutritionist_sent_plans" do
    field :start_date, :date
    field :sent_at, :utc_datetime
    field :source, :string
    field :plan_draft_id, :id
    field :meals_count, :integer, default: 0
    field :entries, {:array, :map}, default: []

    belongs_to :professional, User
    belongs_to :client, User

    timestamps()
  end

  @doc false
  def changeset(sent_plan, attrs) do
    sent_plan
    |> cast(attrs, [
      :professional_id,
      :client_id,
      :start_date,
      :sent_at,
      :source,
      :plan_draft_id,
      :meals_count,
      :entries
    ])
    |> validate_required([:professional_id, :client_id, :start_date, :sent_at, :source])
    |> validate_inclusion(:source, @sources)
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:client_id)
    |> foreign_key_constraint(:plan_draft_id)
  end
end
