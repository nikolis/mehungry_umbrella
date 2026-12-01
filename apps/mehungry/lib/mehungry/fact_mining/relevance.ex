defmodule Mehungry.FactMining.Relevance do
  @moduledoc """
  AI relevance pass over mined **species** facts, for the public food pages.

  The biomed-fact-miner keeps every grounded fact a paper asserts and stamps each
  with the *paper's* study design. On `/foods/:slug` that surfaced plant genetics
  ("subdioecy in *Sagittaria latifolia*"), environmental chemistry and veterinary
  findings as "Research findings", and labelled background sentences from trial
  papers "RCT". The miner's own `lay_tier` relevance hint only asks "is this about
  the subject?" (and is NULL on facts mined before it existed), not "does a person
  deciding what to eat care?". This pass answers that, per fact:

    * `diet_relevant` — false → excluded from the curated set
      (`FactMining.curated_facts_for_species/2`); still findable via search.
    * `design_supported` — false → the study-design chip is dropped
      (`FactMining.display_study_design/1`). A human-study design (RCT, cohort,
      case-control, cross-sectional) needs `true` to be shown at all, so an
      unclassified fact never carries one.
    * `relevance_classified_at` — stamped on every attempted fact, so a run always
      terminates even when the model skips one.

  Only the facts the curated set can show are classified: `verified` and not
  miner-`hide`. Unclassified facts (NULL) stay listed, so the pages are never
  emptier than before a run. A re-mine wipe-inserts the species' facts,
  which come back unclassified; `FactMining.mine_species/2` then enqueues a
  species-scoped pass.

  Runs follow the Oban-UI-connected pattern
  (`docs/reference_architecture/oban_ui_connected_worker.md`): a durable
  `FactRelevanceRun`, the self-re-enqueueing `FactRelevanceWorker` on
  `:ai_agents`, and `{:fact_relevance_run, run}` broadcasts on `topic/0`.
  """

  import Ecto.Query
  require Logger

  alias Mehungry.FactMining.{FactRelevanceRun, SpeciesMinedFact}
  alias Mehungry.Food.FoundementalFoodSpecies
  alias Mehungry.ObanWorkers.FactRelevanceWorker
  alias Mehungry.Repo

  @topic "fact_relevance"

  def topic, do: @topic

  # ── pending + coverage ───────────────────────────────────────────────────────

  defp eligible(query) do
    query
    |> where([f], f.label == "verified")
    |> where([f], is_nil(f.lay_tier) or f.lay_tier != "hide")
  end

  defp pending_query(species_id) do
    SpeciesMinedFact
    |> eligible()
    |> where([f], is_nil(f.relevance_classified_at))
    |> then(fn q ->
      if species_id, do: where(q, [f], f.foundemental_species_id == ^species_id), else: q
    end)
  end

  @doc """
  Ids of eligible facts not yet classified, grouped by species so a batch shares
  context. `opts[:species_id]` scopes to one species; `opts[:limit]` caps the list.
  """
  def pending_ids(opts \\ []) do
    query =
      opts[:species_id]
      |> pending_query()
      |> order_by([f], asc: f.foundemental_species_id, asc: f.id)
      |> select([f], f.id)

    query = if limit = opts[:limit], do: limit(query, ^limit), else: query
    Repo.all(query)
  end

  @doc "How many eligible facts are still unclassified (optionally for one species)."
  def pending_count(opts \\ []) do
    opts[:species_id] |> pending_query() |> Repo.aggregate(:count, :id)
  end

  @doc """
  Classification coverage over the eligible facts:
  `%{eligible, classified, pending, irrelevant, design_unsupported}`.
  """
  def coverage do
    Repo.one(
      from f in eligible(SpeciesMinedFact),
        select: %{
          eligible: count(f.id),
          classified:
            fragment("count(*) FILTER (WHERE ? IS NOT NULL)", f.relevance_classified_at),
          pending: fragment("count(*) FILTER (WHERE ? IS NULL)", f.relevance_classified_at),
          irrelevant: fragment("count(*) FILTER (WHERE ? = false)", f.diet_relevant),
          design_unsupported: fragment("count(*) FILTER (WHERE ? = false)", f.design_supported)
        }
    )
  end

  # ── classifier inputs + writes ───────────────────────────────────────────────

  @doc "What the classifier sees for each fact: id, food, text, study design."
  def classifier_inputs(ids) do
    from(f in SpeciesMinedFact,
      join: s in FoundementalFoodSpecies,
      on: s.id == f.foundemental_species_id,
      where: f.id in ^ids,
      order_by: f.id,
      select: %{
        id: f.id,
        food: s.name,
        scientific_name: s.scientific_name,
        text: f.text,
        study_design: f.study_design
      }
    )
    |> Repo.all()
    |> Enum.map(fn input ->
      food =
        if is_binary(input.scientific_name) and input.scientific_name != "",
          do: "#{input.food} (#{input.scientific_name})",
          else: input.food

      %{id: input.id, food: food, text: input.text, study_design: input.study_design}
    end)
  end

  @doc """
  Writes one batch of verdicts (`%{id => %{relevant:, design_ok:}}`) and stamps
  every id in `ids` as attempted. A fact the model skipped keeps NULL verdicts
  (shown as before) but is not retried by the run. Returns `:ok`.
  """
  def apply_verdicts(ids, verdicts) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.transaction(fn ->
      Enum.each(ids, fn id ->
        verdict = Map.get(verdicts, id, %{})

        from(f in SpeciesMinedFact, where: f.id == ^id)
        |> Repo.update_all(
          set: [
            diet_relevant: verdict[:relevant],
            design_supported: verdict[:design_ok],
            relevance_classified_at: now
          ]
        )
      end)
    end)

    :ok
  end

  @doc """
  Makes every eligible fact with a human-study design (`ResearchType.human_study?/1`)
  pending again, so the next run re-judges its study label — used after the
  classifier prompt changes. Only the attempt stamp is cleared: the old verdicts
  stay until the run overwrites them, so nothing hidden reappears in between.
  Returns the number of facts reset.
  """
  def reset_design_verdicts do
    designs = Mehungry.Literature.ResearchType.human_study_designs()

    {count, _} =
      SpeciesMinedFact
      |> eligible()
      |> where([f], f.study_design in ^designs)
      |> where([f], not is_nil(f.relevance_classified_at))
      |> Repo.update_all(set: [relevance_classified_at: nil])

    count
  end

  # ── runs ─────────────────────────────────────────────────────────────────────

  @doc """
  Starts a tracked "Classify research relevance" run over every species and
  enqueues its first batch. `{:ok, run}`, `{:error, :already_running}` or
  `{:error, :nothing_pending}`.
  """
  def enqueue_classification do
    total = if running?(latest_run()), do: :running, else: pending_count()

    case total do
      :running ->
        {:error, :already_running}

      0 ->
        {:error, :nothing_pending}

      total ->
        {:ok, run} =
          %FactRelevanceRun{}
          |> FactRelevanceRun.changeset(%{status: "pending", total: total, started_at: now()})
          |> Repo.insert()

        {:ok, _job} = %{"run_id" => run.id} |> FactRelevanceWorker.new() |> Oban.insert()
        {:ok, broadcast(run)}
    end
  end

  @doc """
  Untracked pass over one species' unclassified facts — enqueued after a mine so
  freshly mined facts are filtered without an admin click. No-op when nothing is
  pending; returns `:ok`.
  """
  def enqueue_for_species(species_id) when is_integer(species_id) do
    if pending_count(species_id: species_id) > 0 do
      %{"species_id" => species_id} |> FactRelevanceWorker.new() |> Oban.insert()
    end

    :ok
  end

  def latest_run do
    Repo.one(from r in FactRelevanceRun, order_by: [desc: r.id], limit: 1)
  end

  def get_run(id), do: Repo.get(FactRelevanceRun, id)

  def running?(%FactRelevanceRun{status: s}) when s in ["pending", "processing"], do: true
  def running?(_), do: false

  def mark_processing(run_id), do: update_run(run_id, %{status: "processing"})
  def mark_completed(run_id), do: update_run(run_id, %{status: "completed", completed_at: now()})

  def mark_failed(run_id, reason),
    do: update_run(run_id, %{status: "failed", error: inspect(reason), completed_at: now()})

  @doc "Atomically adds `n` to `processed`, then broadcasts the fresh row."
  def add_processed(run_id, n) do
    from(r in FactRelevanceRun, where: r.id == ^run_id)
    |> Repo.update_all(inc: [processed: n], set: [updated_at: NaiveDateTime.utc_now(:second)])

    case get_run(run_id) do
      nil -> nil
      run -> broadcast(run)
    end
  end

  defp update_run(run_id, attrs) do
    case get_run(run_id) do
      nil ->
        Logger.info("[FactRelevance] update skipped — run ##{run_id} is gone")
        nil

      run ->
        run |> FactRelevanceRun.changeset(attrs) |> Repo.update!() |> broadcast()
    end
  end

  defp broadcast(run) do
    Phoenix.PubSub.broadcast(Mehungry.PubSub, @topic, {:fact_relevance_run, run})
    run
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
