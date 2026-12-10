defmodule Mehungry.Professionals.AiDraftRunStatusTest do
  @moduledoc """
  Worklist 7-D: where a client's AI draft run stands, from the job table —
  running, or failed (and why) within the last day with no draft stored since —
  per client (`status/3`) and across a practice (`run_statuses/2`).
  """
  use Mehungry.DataCase

  import Ecto.Query
  import Mehungry.AccountsFixtures

  alias Mehungry.ObanWorkers.NutritionistAgentWorker
  alias Mehungry.Professionals.PlanDraft
  alias Mehungry.Repo

  setup do
    %{pro: user_fixture(), client: user_fixture(), other: user_fixture()}
  end

  defp job(pro, client, state, opts \\ []) do
    %{"professional_id" => pro.id, "client_id" => client.id}
    |> NutritionistAgentWorker.new()
    |> Oban.insert!()
    |> then(fn job ->
      at = Keyword.get(opts, :at, DateTime.utc_now() |> DateTime.truncate(:second))

      changes =
        case state do
          "discarded" ->
            [
              state: "discarded",
              discarded_at: at,
              errors: [
                %{"attempt" => 1, "at" => at, "error" => Keyword.get(opts, :error, "")}
              ]
            ]

          state ->
            [state: state]
        end

      from(j in Oban.Job, where: j.id == ^job.id) |> Repo.update_all(set: changes)
      job
    end)
  end

  test "a queued or running run is :running", ctx do
    job(ctx.pro, ctx.client, "executing")
    assert NutritionistAgentWorker.status(ctx.pro.id, ctx.client.id) == :running
  end

  test "a failed run says why, for a day, until a draft is stored", ctx do
    job(ctx.pro, ctx.client, "discarded",
      error: "{:error, :max_iterations_reached}",
      at: DateTime.add(DateTime.utc_now(), -60, :second) |> DateTime.truncate(:second)
    )

    assert {:failed, :max_iterations_reached, %DateTime{}} =
             NutritionistAgentWorker.status(ctx.pro.id, ctx.client.id)

    # Older than a day: not shown.
    job(ctx.pro, ctx.other, "discarded",
      error: "{:error, :crashed}",
      at: DateTime.add(DateTime.utc_now(), -25 * 3600, :second) |> DateTime.truncate(:second)
    )

    assert NutritionistAgentWorker.status(ctx.pro.id, ctx.other.id) == nil

    Repo.insert!(%PlanDraft{
      professional_id: ctx.pro.id,
      client_id: ctx.client.id,
      start_date: ~D[2099-03-02],
      status: "pending",
      entries: []
    })

    assert NutritionistAgentWorker.status(ctx.pro.id, ctx.client.id) == nil
  end

  test "the latest run counts, and a practice sees all its clients' runs", ctx do
    job(ctx.pro, ctx.client, "discarded", error: "{:error, :crashed}")
    job(ctx.pro, ctx.client, "available")
    job(ctx.pro, ctx.other, "discarded", error: "{:error, :no_meals_created}")
    job(user_fixture(), ctx.client, "discarded", error: "{:error, :crashed}")

    statuses = NutritionistAgentWorker.run_statuses(ctx.pro.id)
    assert statuses[ctx.client.id] == :running
    assert {:failed, :no_meals_created, _} = statuses[ctx.other.id]
    assert map_size(statuses) == 2
  end
end
