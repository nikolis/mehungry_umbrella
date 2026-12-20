defmodule Mehungry.Professionals.PlanDraft do
  @moduledoc """
  A meal-plan draft for a client, waiting for the nutritionist's review: an AI
  draft (`NutritionistMealPlanAgent` via `ObanWorkers.NutritionistAgentWorker`),
  or a week sent earlier that the nutritionist reopened for another week
  (`Professionals.SentPlans.reopen/5` — `reopened_from_id` is set, no AI ran).

  The draft is **not** on the client's calendar: it waits here, visible only to
  the nutritionist, until they approve it (`PlanDrafts.approve/1` writes it to
  the calendar in the stored `mode`) or discard it. At most one draft per
  nutritionist + client is `"pending"` at a time; a newer draft replaces it.

  `entries` holds the normalized plan entries (`MealPlanCore.normalize_entries/3`
  shape) as jsonb; `PlanDrafts.entries/1` reads them back with atom keys.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Accounts.User

  @statuses ~w(pending approved discarded)
  @modes ~w(fill_gaps replace_week)

  def statuses, do: @statuses

  schema "nutritionist_plan_drafts" do
    field :start_date, :date
    field :mode, :string, default: "fill_gaps"
    field :entries, {:array, :map}, default: []
    field :summary, :string
    field :status, :string, default: "pending"
    field :approved_at, :utc_datetime
    # When the client first opened this week on their calendar (5-J); set by
    # `PlanDrafts.mark_seen/3`, never by the changeset.
    field :client_seen_at, :utc_datetime
    field :meals_created, :integer
    # The sent week (`SentPlan`) this draft was reopened from; nil for an AI draft.
    field :reopened_from_id, :id

    belongs_to :professional, User
    belongs_to :client, User

    timestamps()
  end

  @doc false
  def changeset(draft, attrs) do
    draft
    |> cast(attrs, [
      :professional_id,
      :client_id,
      :start_date,
      :mode,
      :entries,
      :summary,
      :status,
      :approved_at,
      :meals_created,
      :reopened_from_id
    ])
    |> validate_required([:professional_id, :client_id, :start_date, :mode, :status])
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:mode, @modes)
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:client_id)
    |> unique_constraint([:professional_id, :client_id],
      name: :nutritionist_plan_drafts_one_pending
    )
  end
end
