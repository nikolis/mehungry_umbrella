defmodule Mehungry.Food.RecipeQualityRun do
  @moduledoc """
  Tracks one "Run recipe filter" run on `/professional/recipes` — the
  self-re-enqueueing chain of `RecipeQualityCheckWorker` batches
  (`Mehungry.Food.RecipeQuality`).

    * `status` — `pending → processing → completed | failed`
    * `processed` / `total` — progress counters for the live bar
    * `failed_count` — how many of the processed recipes failed the filter
  """

  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(pending processing completed failed)

  schema "recipe_quality_runs" do
    field :status, :string, default: "pending"
    field :processed, :integer, default: 0
    field :failed_count, :integer, default: 0
    field :total, :integer, default: 0
    field :error, :string
    field :started_at, :utc_datetime
    field :completed_at, :utc_datetime

    timestamps()
  end

  def changeset(run, attrs) do
    run
    |> cast(attrs, [
      :status,
      :processed,
      :failed_count,
      :total,
      :error,
      :started_at,
      :completed_at
    ])
    |> validate_required([:status])
    |> validate_inclusion(:status, @statuses)
  end
end
