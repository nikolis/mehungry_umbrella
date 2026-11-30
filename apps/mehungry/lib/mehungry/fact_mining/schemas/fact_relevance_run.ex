defmodule Mehungry.FactMining.FactRelevanceRun do
  @moduledoc """
  Tracks one "Classify research relevance" run on `/professional/compound-pipeline`
  — the self-re-enqueueing chain of `FactRelevanceWorker` batches.

    * `status` — `pending → processing → completed | failed`
    * `processed` / `total` — progress counters (facts) for the live bar
  """

  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(pending processing completed failed)

  schema "fact_relevance_runs" do
    field :status, :string, default: "pending"
    field :processed, :integer, default: 0
    field :total, :integer, default: 0
    field :error, :string
    field :started_at, :utc_datetime
    field :completed_at, :utc_datetime

    timestamps()
  end

  def changeset(run, attrs) do
    run
    |> cast(attrs, [:status, :processed, :total, :error, :started_at, :completed_at])
    |> validate_required([:status])
    |> validate_inclusion(:status, @statuses)
  end
end
