defmodule Mehungry.ObanWorkers.FactRelevanceWorker do
  @moduledoc """
  One batch of the species-fact relevance pass (`Mehungry.FactMining.Relevance`):
  classifies the next 40 unclassified eligible facts with
  `AI.FactRelevanceClassifier`, writes the verdicts (every attempted fact
  stamped), and re-enqueues itself until nothing is pending. Always terminates:
  an attempted fact is never pending again.

  Two modes, by args:
    * `%{"run_id" => id}` — the tracked admin run over every species (progress on
      the `FactRelevanceRun` row);
    * `%{"species_id" => id}` — the untracked pass enqueued after a species is
      (re-)mined, scoped to that species.

  Same self-re-enqueueing shape as `RecipeTimeEstimationWorker`.
  """

  use Oban.Worker, queue: :ai_agents, max_attempts: 3

  require Logger

  alias Mehungry.AI.FactRelevanceClassifier
  alias Mehungry.FactMining.Relevance

  @batch_size 40

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"run_id" => run_id} = args}) do
    Relevance.mark_processing(run_id)

    case run_batch([]) do
      :done ->
        Relevance.mark_completed(run_id)
        :ok

      {:ok, n} ->
        Relevance.add_processed(run_id, n)
        args |> new() |> Oban.insert!()
        :ok

      {:error, reason} ->
        Relevance.mark_failed(run_id, reason)
        {:error, reason}
    end
  end

  def perform(%Oban.Job{args: %{"species_id" => species_id} = args}) do
    case run_batch(species_id: species_id) do
      :done ->
        :ok

      {:ok, _n} ->
        args |> new() |> Oban.insert!()
        :ok

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp run_batch(scope) do
    case Relevance.pending_ids(Keyword.put(scope, :limit, @batch_size)) do
      [] ->
        :done

      ids ->
        inputs = Relevance.classifier_inputs(ids)

        case FactRelevanceClassifier.impl().classify(inputs) do
          {:ok, verdicts} ->
            Relevance.apply_verdicts(ids, verdicts)
            {:ok, length(ids)}

          {:error, reason} = error ->
            Logger.warning("FactRelevanceWorker: batch failed: #{inspect(reason)}")
            error
        end
    end
  end
end
