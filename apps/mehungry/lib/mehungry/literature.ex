defmodule Mehungry.Literature do
  @moduledoc """
  Literature context — scientific-literature discovery for the food domain.

  NCBI Entrez (PubMed) is treated as an external authority, exactly like USDA is
  for ingredients and PubChem is for compounds: `Mehungry.Literature.Entrez`
  crawls a food species' curated scientific name combined with
  compound/phytochemistry terms and records each discovered paper as a
  `ScientificStudy`, linked back to every ingredient curated onto the species
  (`StudyIngredient`) and — when the term matches the compound registry — the
  compound (`StudyCompound`).

  This context owns the registry, the join facts, and the two sidecar concerns:

    * `Entrez.RawResponse` (`entrez_responses`) — an append-only cache of every
      raw E-utilities payload, so the original response is never lost.
    * `CrawlAttempt` (`literature_crawl_attempts`) — a per-`(species, term)`
      ledger that dedupes work and guarantees the batch crawl terminates.

  It represents **discovered literature only** — a study never asserts a dietary
  fact (that stays in `Mehungry.Food.Compounds` / `IngredientCompoundRelationship`).
  """

  import Ecto.Query, warn: false

  alias Mehungry.Repo
  alias Mehungry.Food.{FoundementalFood, FoundementalFoodSpecies}

  alias Mehungry.Literature.{
    ScientificStudy,
    StudyIngredient,
    StudyCompound,
    StudyCondition,
    StudyConditionExclusion,
    StudyEntityMention,
    StudyEntityRelation,
    StudyFullText,
    StudyAnalyses,
    ResearchIngestionRuns,
    PmcFetchAttempt,
    CrawlAttempt,
    ConditionCrawlAttempt,
    AnnotationAttempt,
    Entrez,
    PubTator
  }

  alias Mehungry.Health.{Condition, ConditionState}

  alias Mehungry.Literature.Entrez.RawResponse
  alias Mehungry.Literature.PubTator.RawResponse, as: PubTatorRawResponse

  @doc """
  Crawl NCBI Entrez for one food species and sync discovered studies.

  See `Mehungry.Literature.Entrez.crawl_species/2`.
  """
  defdelegate import_species(species_id, opts \\ []), to: Entrez, as: :crawl_species

  @doc "The search terms (scientific name × compounds ∪ keywords) for a species."
  defdelegate search_terms_for_species(species_id), to: Entrez

  @doc """
  Crawl NCBI Entrez for one health condition (reverse crawl) and sync discovered
  studies. See `Mehungry.Literature.Entrez.crawl_condition/2`.
  """
  defdelegate crawl_condition(condition_id, opts \\ []), to: Entrez

  @doc "The search terms (name × dietary/phase keywords) for a condition."
  defdelegate search_terms_for_condition(condition_id), to: Entrez

  @doc "Opens a tracked run and enqueues the first crawl batch."
  def enqueue_crawl do
    run = Mehungry.Literature.CrawlRuns.start_run()

    {:ok, _job} =
      %{"run_id" => run.id}
      |> Mehungry.ObanWorkers.LiteratureCrawlWorker.new()
      |> Oban.insert()

    {:ok, run}
  end

  @doc "Opens a tracked condition-crawl run and enqueues the first batch."
  def enqueue_condition_crawl do
    run = Mehungry.Literature.ConditionCrawlRuns.start_run()

    {:ok, _job} =
      %{"run_id" => run.id}
      |> Mehungry.ObanWorkers.ConditionCrawlWorker.new()
      |> Oban.insert()

    {:ok, run}
  end

  @doc """
  Annotate one study with PubTator3 and sync its entity mentions.

  See `Mehungry.Literature.PubTator.annotate_study/2`.
  """
  defdelegate annotate_study(study_id, opts \\ []), to: PubTator

  @doc "Opens a tracked annotation run and enqueues the first annotation batch."
  def enqueue_annotation do
    run = Mehungry.Literature.AnnotationRuns.start_run()

    {:ok, _job} =
      %{"run_id" => run.id}
      |> Mehungry.ObanWorkers.PubTatorAnnotationWorker.new()
      |> Oban.insert()

    {:ok, run}
  end

  # ── Study registry (deduped by PMID) ──────────────────────────────────────

  @doc "Find-or-refresh a study by its natural key `pmid`; enrichment is additive-safe upsert."
  def upsert_study(attrs) do
    %ScientificStudy{}
    |> ScientificStudy.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: [:pmid],
      returning: true
    )
  end

  def get_study(id), do: Repo.get(ScientificStudy, id)

  def get_study_by_pmid(pmid), do: Repo.get_by(ScientificStudy, pmid: pmid)

  # ── Extractor analyses (per-paper `/analyze` results) ──────────────────────

  @doc """
  Persist + reconcile a `mehungry_extractor` `/analyze` response at the per-paper
  grain. See `Mehungry.Literature.StudyAnalyses.store_analysis_response/1`.
  """
  defdelegate store_analysis_response(response), to: StudyAnalyses

  @doc "The stored extractor analysis for a study id, or nil."
  defdelegate get_analysis_by_study_id(study_id), to: StudyAnalyses

  @doc "Stored analyses for every paper a condition was crawled for (`:study` preloaded)."
  defdelegate analyses_for_condition(condition_id), to: StudyAnalyses

  @doc "The research-search catalog: conditions that have digested research + study counts."
  defdelegate conditions_with_research(search \\ nil), to: StudyAnalyses

  @doc "The research-search landing list: every condition + its study count (0 if none)."
  defdelegate conditions_for_search(search \\ nil), to: StudyAnalyses

  @doc "Count of distinct conditions that have non-error digested research (0 if none)."
  defdelegate count_conditions_with_research(), to: StudyAnalyses

  @doc "Count of distinct papers with a non-error stored analysis (0 if none)."
  defdelegate count_analyzed_studies(), to: StudyAnalyses

  @doc "A condition's digested research grouped by research type (evidence-hierarchy order)."
  defdelegate grouped_research_for_condition(condition_id), to: StudyAnalyses

  @doc "The in-app reader payload for a study (sections + per-paragraph claim spans), or nil."
  defdelegate full_text_for_reader(study_id), to: StudyAnalyses

  @doc "Apply a `FullTextIntegrity` verification (licence + integrity) to a study's full text."
  defdelegate apply_full_text_verification(study_id, verification), to: StudyAnalyses

  @doc "Purge a study's full text as a content mismatch (delete row + flag analysis error)."
  defdelegate purge_full_text_mismatch(study_id, reason \\ "content_mismatch"), to: StudyAnalyses

  # ── Research ingestion runs (admin-triggered bulk /analyze + store) ─────────

  @doc "Enqueue an admin-triggered research-ingestion run. See `ResearchIngestionRuns.enqueue/1`."
  defdelegate enqueue_research_ingestion(opts \\ []), to: ResearchIngestionRuns, as: :enqueue

  @doc "The most recent research-ingestion run, or nil."
  defdelegate latest_research_ingestion_run, to: ResearchIngestionRuns, as: :latest_run

  @doc "PubSub topic carrying `{:research_ingestion_run, %Run{}}` progress updates."
  defdelegate research_ingestion_topic, to: ResearchIngestionRuns, as: :topic

  @doc "Cancel the in-flight research-ingestion run (cancel its jobs + mark failed)."
  defdelegate cancel_research_ingestion, to: ResearchIngestionRuns, as: :cancel_active

  @doc "Mark a stale `processing` run failed if no live Oban jobs back it (call on mount)."
  defdelegate reconcile_research_ingestion, to: ResearchIngestionRuns, as: :reconcile_stale

  @doc "Set the curation `position` on one claim within a study's stored analysis."
  defdelegate set_claim_position(study_id, claim_id, position), to: StudyAnalyses

  @doc """
  Backfill `issn` + `citation_status` on existing `ScientificStudy` rows by
  re-parsing the retained efetch payloads in `entrez_responses` — **no network**.
  These fields were added after many papers were already crawled; this populates
  them from the raw XML we kept. Idempotent; returns
  `%{updated: n, skipped: n}` (skipped = a payload with no usable XML).
  """
  def backfill_journal_metadata do
    RawResponse
    |> where([r], r.endpoint == "efetch")
    |> Repo.all()
    |> Enum.reduce(%{updated: 0, skipped: 0}, fn resp, acc ->
      with xml when is_binary(xml) <- resp.raw_json["raw_xml"],
           {:ok, articles} <- Entrez.Client.parse_efetch_xml(xml) do
        updated = Enum.reduce(articles, 0, &(&2 + backfill_study_journal_fields(&1)))
        Map.update!(acc, :updated, &(&1 + updated))
      else
        _ -> Map.update!(acc, :skipped, &(&1 + 1))
      end
    end)
  end

  defp backfill_study_journal_fields(%{pmid: pmid} = article) when is_integer(pmid) do
    case Repo.get_by(ScientificStudy, pmid: pmid) do
      nil ->
        0

      study ->
        {:ok, _} =
          study
          |> ScientificStudy.changeset(%{
            issn: article[:issn],
            citation_status: article[:citation_status]
          })
          |> Repo.update()

        1
    end
  end

  defp backfill_study_journal_fields(_), do: 0

  @doc "The valid claim curation positions."
  defdelegate claim_positions, to: StudyAnalyses

  @doc "The subset of `study_ids` that already have a stored analysis (a MapSet)."
  defdelegate analyzed_study_ids(study_ids), to: StudyAnalyses

  @doc "The subset of `study_ids` whose stored analysis is non-open-access, hence unusable (a MapSet)."
  defdelegate unusable_study_ids(study_ids), to: StudyAnalyses

  @doc "The subset of `study_ids` known to be abstract-only/`none` (no full text) — a MapSet."
  defdelegate known_abstract_study_ids(study_ids), to: StudyAnalyses

  @doc """
  Fetch a single paper by `pmid` and upsert it into the study registry, returning
  the `ScientificStudy`. Returns the already-stored row when present (no network
  call); otherwise pulls metadata via the Entrez `efetch` adapter. Used by
  professional article authoring to cite an arbitrary PubMed paper, not only ones
  the species crawl has discovered.
  """
  def fetch_and_upsert_study(pmid) when is_integer(pmid) do
    case get_study_by_pmid(pmid) do
      %ScientificStudy{} = study ->
        {:ok, study}

      nil ->
        case Entrez.Client.efetch([pmid]) do
          {:ok, [attrs | _], _raw} ->
            upsert_study(
              Map.put(attrs, :retrieved_at, DateTime.truncate(DateTime.utc_now(), :second))
            )

          {:ok, [], _raw} ->
            {:error, :not_found}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  def fetch_and_upsert_study(pmid) when is_binary(pmid) do
    case Integer.parse(String.trim(pmid)) do
      {int, ""} -> fetch_and_upsert_study(int)
      _ -> {:error, :invalid_pmid}
    end
  end

  @doc """
  Search PubMed for any paper by title words, PMID, PMCID or DOI (the
  nutritionist research library's PubMed tab). Writes nothing. See
  `Mehungry.Literature.PubmedLookup.search/1`.
  """
  defdelegate search_pubmed(query), to: Mehungry.Literature.PubmedLookup, as: :search

  @doc """
  The stored study for a paper's identifiers (`%{pmid, pmcid, doi}`, atom or
  string keys), or nil. **Database only** — never calls PubMed, so it is safe on
  every page load of the research browser extension. A PMID is matched exactly;
  without one, a DOI is matched (case-insensitively) only when exactly one stored
  study carries it.
  """
  def find_stored_paper(ids) do
    case Mehungry.Literature.PubmedLookup.normalize_ids(ids) do
      %{pmid: pmid} when is_integer(pmid) -> get_study_by_pmid(pmid)
      %{doi: doi} when is_binary(doi) -> get_study_by_doi(doi)
      _ -> nil
    end
  end

  defp get_study_by_doi(doi) do
    ScientificStudy
    |> where([s], fragment("lower(?)", s.doi) == ^String.downcase(doi))
    |> limit(2)
    |> Repo.all()
    |> case do
      [study] -> study
      _ -> nil
    end
  end

  @doc """
  The study for a paper's identifiers, putting it in the registry when it is not
  there yet (the write half of `find_stored_paper/1`). A PMID goes through
  `fetch_and_upsert_study/1`; a PMCID or DOI is first matched against stored
  studies, then asked of PubMed, and accepted only on an exact single match.
  `{:ok, study} | {:error, :not_found | :unavailable}`.
  """
  def resolve_paper(ids) do
    ids = Mehungry.Literature.PubmedLookup.normalize_ids(ids)

    cond do
      is_integer(ids.pmid) ->
        fetch_paper(ids.pmid)

      study = find_stored_paper(ids) ->
        {:ok, study}

      ids.pmcid || ids.doi ->
        with {:ok, pmid} <- Mehungry.Literature.PubmedLookup.resolve_pmid(ids),
             do: fetch_paper(pmid)

      true ->
        {:error, :not_found}
    end
  end

  defp fetch_paper(pmid) do
    case fetch_and_upsert_study(pmid) do
      {:ok, study} -> {:ok, study}
      {:error, :not_found} -> {:error, :not_found}
      {:error, _reason} -> {:error, :unavailable}
    end
  end

  @doc "Classify a PubMed search-box query. See `PubmedLookup.parse_query/1`."
  defdelegate parse_pubmed_query(query), to: Mehungry.Literature.PubmedLookup, as: :parse_query

  @doc """
  What may be shown of a paper: its licence, whether reuse is allowed, whether
  the full text is stored. See `Mehungry.Literature.EuropePmcFullText.access/1`.
  """
  defdelegate paper_access(study), to: Mehungry.Literature.EuropePmcFullText, as: :access

  @doc """
  Fetch and store a paper's full text from Europe PMC — only when its licence
  allows reuse. See `Mehungry.Literature.EuropePmcFullText.ensure/1`.
  """
  defdelegate ensure_full_text(study), to: Mehungry.Literature.EuropePmcFullText, as: :ensure

  @doc """
  The subset of `study_ids` whose full text we keep and may show (licence allows
  reuse, verified, has sections) — a `MapSet`.
  """
  def displayable_full_text_study_ids([]), do: MapSet.new()

  def displayable_full_text_study_ids(study_ids) when is_list(study_ids) do
    from(ft in StudyFullText,
      where:
        ft.study_id in ^study_ids and ft.full_text_displayable == true and
          ft.integrity_status == "verified" and fragment("jsonb_array_length(?) > 0", ft.sections),
      select: ft.study_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  def list_studies, do: Repo.all(from(s in ScientificStudy, order_by: [desc: s.id]))

  # ── Study ↔ ingredient / compound links (idempotent) ──────────────────────

  def link_study_ingredient(attrs) do
    %StudyIngredient{}
    |> StudyIngredient.changeset(attrs)
    |> Repo.insert(
      on_conflict: :nothing,
      conflict_target: [:study_id, :ingredient_id, :search_term]
    )
  end

  def link_study_compound(attrs) do
    %StudyCompound{}
    |> StudyCompound.changeset(attrs)
    |> Repo.insert(on_conflict: :nothing, conflict_target: [:study_id, :compound_id])
  end

  @doc "Link a study to a condition (reverse crawl), deduped on `(study, condition, term)`."
  def link_study_condition(attrs) do
    %StudyCondition{}
    |> StudyCondition.changeset(attrs)
    |> Repo.insert(
      on_conflict: :nothing,
      conflict_target: [:study_id, :condition_id, :search_term]
    )
  end

  # ── Condition re-assignment + exclusions ──────────────────────────────────

  @doc """
  Study ids flagged as *not belonging* to `condition_id` (via a prior re-assignment).
  The reverse crawl consults this so it never re-links a paper that was moved away.
  Returns a `MapSet`.
  """
  def excluded_study_ids_for_condition(condition_id) do
    Repo.all(
      from(e in StudyConditionExclusion,
        where: e.condition_id == ^condition_id,
        select: e.study_id
      )
    )
    |> MapSet.new()
  end

  @doc """
  Re-assign a discovered paper from one condition to a better-fitting one.

  "Move + flag" semantics (see `/professional/health`):

    * ensures the paper is linked to `to_condition_id` (no-op if it already is);
    * removes every `study_conditions` link to `from_condition_id`;
    * writes a term-agnostic `StudyConditionExclusion` on `from_condition_id` so a
      future re-crawl never re-grabs it;
    * clears any stale exclusion on `to_condition_id` (a manual move wins).

  Runs in one transaction. Returns `{:ok, %{already_present: boolean()}}` where
  `already_present` is true when the target already had the paper (the duplicate
  case), or `{:error, reason}`.
  """
  def reassign_study_to_condition(study_id, from_condition_id, to_condition_id)
      when from_condition_id != to_condition_id do
    Repo.transaction(fn ->
      already_present? =
        Repo.exists?(
          from(l in StudyCondition,
            where: l.study_id == ^study_id and l.condition_id == ^to_condition_id
          )
        )

      unless already_present? do
        {:ok, _} =
          link_study_condition(%{
            study_id: study_id,
            condition_id: to_condition_id,
            search_term: "(manual reassignment)",
            source: "manual"
          })
      end

      # A manual move to the target overrides any earlier flag against it.
      Repo.delete_all(
        from(e in StudyConditionExclusion,
          where: e.study_id == ^study_id and e.condition_id == ^to_condition_id
        )
      )

      Repo.delete_all(
        from(l in StudyCondition,
          where: l.study_id == ^study_id and l.condition_id == ^from_condition_id
        )
      )

      {:ok, _} =
        %StudyConditionExclusion{}
        |> StudyConditionExclusion.changeset(%{
          study_id: study_id,
          condition_id: from_condition_id,
          reassigned_to_condition_id: to_condition_id
        })
        |> Repo.insert(
          on_conflict: {:replace, [:reassigned_to_condition_id, :updated_at]},
          conflict_target: [:study_id, :condition_id]
        )

      %{already_present: already_present?}
    end)
  end

  def reassign_study_to_condition(_study_id, same, same),
    do: {:error, :same_condition}

  # ── Raw response cache (append-only) ──────────────────────────────────────

  @doc "Persist a raw Entrez payload. Append-only — never overwritten."
  def store_raw_response(attrs) do
    %RawResponse{}
    |> RawResponse.changeset(attrs)
    |> Repo.insert()
  end

  @doc "The most recent stored PMID list for an `esearch` query, or `nil`."
  def latest_search_pmids(query) do
    case Repo.one(
           from(r in RawResponse,
             where: r.endpoint == "esearch" and r.query == ^query,
             order_by: [desc: r.id],
             limit: 1,
             select: r.raw_json
           )
         ) do
      %{"esearchresult" => %{"idlist" => ids}} when is_list(ids) ->
        ids |> Enum.map(&to_int/1) |> Enum.reject(&is_nil/1)

      _ ->
        nil
    end
  end

  # ── Crawl ledger (dedup + incremental watermark) ──────────────────────────

  @doc "Upsert a crawl attempt for a `(species, search_term)` pair."
  def record_crawl_attempt(attrs) do
    %CrawlAttempt{}
    |> CrawlAttempt.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: [:foundemental_species_id, :search_term]
    )
  end

  @doc "Has `(species, search_term)` already been crawled?"
  def crawl_attempted?(species_id, search_term) do
    Repo.exists?(
      from(a in CrawlAttempt,
        where: a.foundemental_species_id == ^species_id and a.search_term == ^search_term
      )
    )
  end

  @doc "The last time `(species, search_term)` was crawled, or `nil` — the incremental watermark."
  def last_crawled_at(species_id, search_term) do
    Repo.one(
      from(a in CrawlAttempt,
        where: a.foundemental_species_id == ^species_id and a.search_term == ^search_term,
        select: a.last_crawled_at
      )
    )
  end

  # ── Condition-crawl ledger (reverse crawl) ────────────────────────────────

  def record_condition_crawl_attempt(attrs) do
    %ConditionCrawlAttempt{}
    |> ConditionCrawlAttempt.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: [:condition_id, :search_term]
    )
  end

  @doc "Has `(condition, search_term)` already been crawled?"
  def condition_crawl_attempted?(condition_id, search_term) do
    Repo.exists?(
      from(a in ConditionCrawlAttempt,
        where: a.condition_id == ^condition_id and a.search_term == ^search_term
      )
    )
  end

  @doc "The last time `(condition, search_term)` was crawled, or `nil` — the incremental watermark."
  def condition_last_crawled_at(condition_id, search_term) do
    Repo.one(
      from(a in ConditionCrawlAttempt,
        where: a.condition_id == ^condition_id and a.search_term == ^search_term,
        select: a.last_crawled_at
      )
    )
  end

  @doc """
  A batch of **phase-sensitive** conditions (those with ≥1 `condition_state`) that have
  no crawl attempt yet, newest first. Scoping the reverse crawl to state-bearing
  conditions keeps NCBI volume focused on exactly where phase-aware advice matters;
  add states to a condition to include it.
  """
  def list_uncrawled_conditions(limit) do
    Repo.all(
      from(c in Condition,
        join: st in ConditionState,
        on: st.condition_id == c.id,
        left_join: a in ConditionCrawlAttempt,
        on: a.condition_id == c.id,
        where: is_nil(a.id),
        distinct: c.id,
        order_by: [desc: c.id],
        limit: ^limit,
        select: c
      )
    )
  end

  @doc "Reverse-crawl coverage: state-bearing conditions crawled, out of the total."
  def condition_crawl_progress do
    total =
      from(c in Condition,
        join: st in ConditionState,
        on: st.condition_id == c.id,
        select: count(c.id, :distinct)
      )
      |> Repo.one()

    processed =
      from(a in ConditionCrawlAttempt,
        join: st in ConditionState,
        on: st.condition_id == a.condition_id,
        select: count(a.condition_id, :distinct)
      )
      |> Repo.one()

    %{processed: processed, total: total}
  end

  # ── Batch selection + progress ────────────────────────────────────────────

  @doc "A batch of food species that have a scientific name but no crawl attempt yet, newest first."
  def list_uncrawled_species(limit) do
    Repo.all(
      from(s in FoundementalFoodSpecies,
        left_join: a in CrawlAttempt,
        on: a.foundemental_species_id == s.id,
        where: not is_nil(s.scientific_name) and s.scientific_name != "" and is_nil(a.id),
        order_by: [desc: s.id],
        limit: ^limit
      )
    )
  end

  @doc "Crawl coverage: how many named food species have been crawled, out of the total."
  def crawl_progress do
    total =
      from(s in FoundementalFoodSpecies,
        where: not is_nil(s.scientific_name) and s.scientific_name != ""
      )
      |> Repo.aggregate(:count)

    processed =
      from(a in CrawlAttempt,
        join: s in FoundementalFoodSpecies,
        on: s.id == a.foundemental_species_id,
        where: not is_nil(s.scientific_name) and s.scientific_name != "",
        select: count(a.foundemental_species_id, :distinct)
      )
      |> Repo.one()

    %{processed: processed, total: total}
  end

  # ── Read API (for future UIs) ─────────────────────────────────────────────

  @doc "All studies discovered for an ingredient, newest first (each with its link preloaded)."
  def list_studies_for_ingredient(ingredient_id) do
    Repo.all(
      from(l in StudyIngredient,
        join: s in ScientificStudy,
        on: s.id == l.study_id,
        where: l.ingredient_id == ^ingredient_id,
        order_by: [desc: s.id],
        preload: [study: s]
      )
    )
    |> Enum.map(& &1.study)
    |> Enum.uniq_by(& &1.id)
  end

  @doc """
  All studies discovered for a food **species**, newest first — the union across the
  species' curated ingredients (studies link to ingredients via `StudyIngredient`, and
  ingredients belong to a species via `FoundementalFood`). Deduped.
  """
  def list_studies_for_species(species_id) do
    Repo.all(
      from(l in StudyIngredient,
        join: ff in FoundementalFood,
        on: ff.ingredient_id == l.ingredient_id,
        join: s in ScientificStudy,
        on: s.id == l.study_id,
        where: ff.foundemental_species_id == ^species_id,
        distinct: s.id,
        order_by: [desc: s.id],
        select: s
      )
    )
  end

  @doc "All studies linked to a compound."
  def list_studies_for_compound(compound_id) do
    Repo.all(
      from(l in StudyCompound,
        join: s in ScientificStudy,
        on: s.id == l.study_id,
        where: l.compound_id == ^compound_id,
        order_by: [desc: s.id],
        preload: [study: s]
      )
    )
    |> Enum.map(& &1.study)
    |> Enum.uniq_by(& &1.id)
  end

  @doc """
  All studies discovered *about* a condition by the reverse crawl, newest first
  (deduped) — powers the "Research on this condition" presentation.
  """
  def list_studies_for_condition(condition_id) do
    Repo.all(
      from(l in StudyCondition,
        join: s in ScientificStudy,
        on: s.id == l.study_id,
        where: l.condition_id == ^condition_id,
        order_by: [desc: s.id],
        preload: [study: s]
      )
    )
    |> Enum.map(& &1.study)
    |> Enum.uniq_by(& &1.id)
  end

  @doc """
  Studies grouped by condition for a set of `condition_ids` — one grouped query
  instead of N per-condition calls. Returns `%{condition_id => [%ScientificStudy{}]}`
  (newest first, deduped); conditions with no linked studies are simply absent.
  """
  def studies_by_condition(condition_ids) do
    Repo.all(
      from(l in StudyCondition,
        join: s in ScientificStudy,
        on: s.id == l.study_id,
        where: l.condition_id in ^condition_ids,
        order_by: [desc: s.id],
        select: {l.condition_id, s}
      )
    )
    |> Enum.group_by(fn {cid, _s} -> cid end, fn {_cid, s} -> s end)
    |> Map.new(fn {cid, studies} -> {cid, Enum.uniq_by(studies, & &1.id)} end)
  end

  @doc "All ingredients a study was discovered for."
  def list_ingredients_for_study(study_id) do
    Repo.all(
      from(l in StudyIngredient,
        where: l.study_id == ^study_id,
        preload: [:ingredient]
      )
    )
    |> Enum.map(& &1.ingredient)
    |> Enum.uniq_by(& &1.id)
  end

  # ── PubTator3 entity mentions (extracted facts) ───────────────────────────

  @doc "Insert-or-update an extracted entity mention on its natural key."
  def upsert_entity_mention(attrs) do
    %StudyEntityMention{}
    |> StudyEntityMention.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: [:study_id, :entity_type, :normalized_identifier, :offset]
    )
  end

  # ── PubTator3 entity relations (directional co-mentions) ──────────────────

  @doc "Insert-or-update an extracted entity relation on its natural key."
  def upsert_entity_relation(attrs) do
    %StudyEntityRelation{}
    |> StudyEntityRelation.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: [:study_id, :type, :entity1_identifier, :entity2_identifier]
    )
  end

  @doc """
  Persist the relations parsed from one study's BioC-JSON payload, resolving each
  endpoint against our registries (chemical → compound, disease → condition) with
  **DB-only** lookups (no external API — the entities were already resolved as
  mentions). Returns the number of relations persisted.
  """
  def persist_study_relations(study_id, relations) when is_list(relations) do
    Enum.reduce(relations, 0, fn rel, count ->
      attrs =
        rel
        |> Map.put(:study_id, study_id)
        |> Map.put(:compound_id, resolve_relation_compound(rel))
        |> Map.put(:condition_id, resolve_relation_condition(rel))

      case upsert_entity_relation(attrs) do
        {:ok, _} -> count + 1
        {:error, _} -> count
      end
    end)
  end

  @doc """
  Re-mine every stored PubTator payload for relations (no re-fetch). Parses
  `pubtator_responses.raw_json`, persists `study_entity_relations` idempotently, and
  resolves both endpoints. Safe to re-run. Returns `%{studies: n, relations: m}`.
  """
  def remine_relations do
    from(r in PubTatorRawResponse,
      where: not is_nil(r.pmid),
      select: {r.pmid, r.raw_json}
    )
    |> Repo.all()
    |> Enum.reduce(%{studies: 0, relations: 0}, fn {pmid, raw}, acc ->
      case get_study_by_pmid(pmid) do
        %{id: study_id} ->
          relations = PubTator.Client.parse_relations(raw)
          persisted = persist_study_relations(study_id, relations)
          %{studies: acc.studies + 1, relations: acc.relations + persisted}

        _ ->
          acc
      end
    end)
  end

  # ── Relation aggregation for recommendation candidates ────────────────────

  @doc """
  Deterministic, deduped `{condition_id, compound_id}` pairs that carry at least one
  fully-resolved chemical↔disease relation. The stable sort keeps offset-paged batch
  derivation reproducible.
  """
  def condition_compound_relation_pairs do
    Repo.all(
      from(r in StudyEntityRelation,
        where: not is_nil(r.condition_id) and not is_nil(r.compound_id),
        distinct: true,
        order_by: [asc: r.condition_id, asc: r.compound_id],
        select: {r.condition_id, r.compound_id}
      )
    )
  end

  @doc "All resolved relations for a `(condition, compound)` pair — `type`, `score`, `study_id`."
  def condition_compound_relations(condition_id, compound_id) do
    Repo.all(
      from(r in StudyEntityRelation,
        where: r.condition_id == ^condition_id and r.compound_id == ^compound_id,
        select: %{type: r.type, score: r.score, study_id: r.study_id}
      )
    )
  end

  @doc "Distinct reference study ids backing a `(condition, compound)` relation pair."
  def condition_compound_relation_study_ids(condition_id, compound_id) do
    Repo.all(
      from(r in StudyEntityRelation,
        where: r.condition_id == ^condition_id and r.compound_id == ^compound_id,
        distinct: true,
        select: r.study_id
      )
    )
  end

  @doc "Count of distinct resolved condition↔compound relation pairs (progress total)."
  def count_condition_compound_relation_pairs do
    Repo.one(
      from(r in StudyEntityRelation,
        where: not is_nil(r.condition_id) and not is_nil(r.compound_id),
        select: fragment("count(distinct (?, ?))", r.condition_id, r.compound_id)
      )
    ) || 0
  end

  # Resolve the chemical endpoint (if any) to a compound id — identifier-only DB
  # lookup, so no PubChem call. Nil when neither endpoint is a resolvable chemical.
  defp resolve_relation_compound(rel) do
    with %{identifier: id} when is_binary(id) <- relation_endpoint(rel, "chemical"),
         {ns, ident} <- split_namespaced(id),
         %{id: compound_id} <- Mehungry.Food.get_compound_by_identifier(ns, ident) do
      compound_id
    else
      _ -> nil
    end
  end

  # Resolve the disease endpoint (if any) to a condition id via the local resolver.
  defp resolve_relation_condition(rel) do
    case relation_endpoint(rel, "disease") do
      %{identifier: id, name: name} ->
        case Mehungry.Health.ConditionResolver.resolve_normalized(id, name) do
          {:ok, condition} -> condition.id
          {:error, _} -> nil
        end

      _ ->
        nil
    end
  end

  # The endpoint (role1/role2) whose biotype is `type`, as `%{identifier, name}`.
  defp relation_endpoint(rel, type) do
    cond do
      rel[:entity1_type] == type ->
        %{identifier: rel[:entity1_identifier], name: rel[:entity1_name]}

      rel[:entity2_type] == type ->
        %{identifier: rel[:entity2_identifier], name: rel[:entity2_name]}

      true ->
        nil
    end
  end

  defp split_namespaced(id) do
    case String.split(id, ":", parts: 2) do
      [ns, ident] -> {ns, ident}
      _ -> nil
    end
  end

  @doc "Persist a raw PubTator payload. Append-only — never overwritten."
  def store_pubtator_response(attrs) do
    %PubTatorRawResponse{}
    |> PubTatorRawResponse.changeset(attrs)
    |> Repo.insert()
  end

  @doc "Upsert the annotation ledger row for a study."
  def record_annotation_attempt(attrs) do
    %AnnotationAttempt{}
    |> AnnotationAttempt.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: [:study_id]
    )
  end

  @doc "Has `study_id` already been annotated?"
  def annotation_attempted?(study_id) do
    Repo.exists?(from(a in AnnotationAttempt, where: a.study_id == ^study_id))
  end

  @doc "A batch of studies with no annotation attempt yet, newest first."
  def list_unannotated_studies(limit) do
    Repo.all(
      from(s in ScientificStudy,
        left_join: a in AnnotationAttempt,
        on: a.study_id == s.id,
        where: is_nil(a.id),
        order_by: [desc: s.id],
        limit: ^limit
      )
    )
  end

  @doc "Annotation coverage: how many studies have been annotated, out of the total."
  def annotation_progress do
    total = Repo.aggregate(ScientificStudy, :count)
    processed = Repo.aggregate(AnnotationAttempt, :count, :study_id)
    %{processed: processed, total: total}
  end

  @doc "All entity mentions extracted from a study, ordered by offset."
  def list_entity_mentions_for_study(study_id) do
    Repo.all(
      from(m in StudyEntityMention,
        where: m.study_id == ^study_id,
        order_by: [asc: m.offset, asc: m.id]
      )
    )
  end

  @doc "A study's entity mentions of one type (`\"chemical\"|\"species\"|\"disease\"`)."
  def list_mentions_by_type(study_id, entity_type) do
    Repo.all(
      from(m in StudyEntityMention,
        where: m.study_id == ^study_id and m.entity_type == ^entity_type,
        order_by: [asc: m.offset, asc: m.id]
      )
    )
  end

  @doc "All studies that mention a resolved compound (via chemical mentions)."
  def list_studies_for_compound_mention(compound_id) do
    Repo.all(
      from(m in StudyEntityMention,
        join: s in ScientificStudy,
        on: s.id == m.study_id,
        where: m.compound_id == ^compound_id,
        order_by: [desc: s.id],
        preload: [study: s]
      )
    )
    |> Enum.map(& &1.study)
    |> Enum.uniq_by(& &1.id)
  end

  # ── Review reads (admin UI) ────────────────────────────────────────────────

  @doc "Total number of discovered studies."
  def count_studies, do: Repo.aggregate(ScientificStudy, :count)

  @doc "A page of studies, newest first, with an optional title/PMID search."
  def list_studies_page(opts \\ []) do
    limit = Keyword.get(opts, :limit, 25)
    offset = Keyword.get(opts, :offset, 0)

    ScientificStudy
    |> studies_search(normalize_search(Keyword.get(opts, :search)))
    |> order_by(desc: :id)
    |> limit(^limit)
    |> offset(^offset)
    |> Repo.all()
  end

  @doc "Count of studies matching the same optional search as `list_studies_page/1`."
  def count_studies_matching(search) do
    ScientificStudy
    |> studies_search(normalize_search(search))
    |> Repo.aggregate(:count)
  end

  defp normalize_search(term) when is_binary(term) do
    case String.trim(term) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp normalize_search(_), do: nil

  defp studies_search(query, nil), do: query

  defp studies_search(query, term) do
    like = "%#{term}%"

    case Integer.parse(term) do
      {pmid, ""} -> from(s in query, where: ilike(s.title, ^like) or s.pmid == ^pmid)
      _ -> from(s in query, where: ilike(s.title, ^like))
    end
  end

  @doc "Map of `study_id => linked-ingredient count` for the given study ids."
  def study_ingredient_counts(study_ids) do
    from(l in StudyIngredient,
      where: l.study_id in ^study_ids,
      group_by: l.study_id,
      select: {l.study_id, count(l.ingredient_id, :distinct)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "Map of `study_id => entity-mention count` for the given study ids."
  def study_mention_counts(study_ids) do
    from(m in StudyEntityMention,
      where: m.study_id in ^study_ids,
      group_by: m.study_id,
      select: {m.study_id, count(m.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "Crawl-ledger outcome summary: counts per outcome + total studies found."
  def crawl_ledger_summary do
    rows =
      from(a in CrawlAttempt,
        group_by: a.outcome,
        select: {a.outcome, count(a.id), sum(a.studies_found)}
      )
      |> Repo.all()

    base = %{"matched" => 0, "no_results" => 0, "error" => 0}

    counts = Enum.reduce(rows, base, fn {outcome, c, _}, acc -> Map.put(acc, outcome, c) end)
    studies_found = Enum.reduce(rows, 0, fn {_, _, s}, acc -> acc + (s || 0) end)

    Map.put(counts, :studies_found, studies_found)
  end

  @doc """
  Annotation-ledger summary: how many studies were processed, the outcome breakdown
  (`annotated | no_results | error`), and the total mentions found. Lets the review
  UI show that annotation *ran* even when it extracted nothing (e.g. papers too
  recent for PubTator3).
  """
  def annotation_ledger_summary do
    rows =
      from(a in AnnotationAttempt,
        group_by: a.outcome,
        select: {a.outcome, count(a.id), sum(a.mentions_found)}
      )
      |> Repo.all()

    base = %{"annotated" => 0, "no_results" => 0, "error" => 0}
    counts = Enum.reduce(rows, base, fn {outcome, c, _}, acc -> Map.put(acc, outcome, c) end)
    mentions = Enum.reduce(rows, 0, fn {_, _, m}, acc -> acc + (m || 0) end)
    processed = Enum.reduce(rows, 0, fn {_, c, _}, acc -> acc + c end)

    counts |> Map.put(:mentions_found, mentions) |> Map.put(:processed, processed)
  end

  @doc "Totals of entity mentions by type (`chemical | species | disease`)."
  def mention_type_totals do
    from(m in StudyEntityMention, group_by: m.entity_type, select: {m.entity_type, count(m.id)})
    |> Repo.all()
    |> Map.new()
  end

  @doc "Number of studies that have at least one entity mention."
  def count_annotated_studies do
    Repo.one(from(m in StudyEntityMention, select: count(m.study_id, :distinct))) || 0
  end

  @doc "A page of studies that have entity mentions, newest first."
  def list_annotated_studies_page(opts \\ []) do
    limit = Keyword.get(opts, :limit, 25)
    offset = Keyword.get(opts, :offset, 0)
    annotated = from(m in StudyEntityMention, select: m.study_id)

    from(s in ScientificStudy,
      where: s.id in subquery(annotated),
      order_by: [desc: s.id],
      limit: ^limit,
      offset: ^offset
    )
    |> Repo.all()
  end

  @doc "Map of `study_id => %{entity_type => count}` for the given study ids."
  def study_mention_type_counts(study_ids) do
    from(m in StudyEntityMention,
      where: m.study_id in ^study_ids,
      group_by: [m.study_id, m.entity_type],
      select: {m.study_id, m.entity_type, count(m.id)}
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn {sid, type, count}, acc ->
      Map.update(acc, sid, %{type => count}, &Map.put(&1, type, count))
    end)
  end

  @doc """
  Distinct-study co-occurrence counts per `(ingredient_id, compound_id)`: a
  resolved chemical mention appearing in a paper that is also linked to the
  ingredient. Returns `[%{ingredient_id: _, compound_id: _, study_count: _}]` —
  the literature evidence for a candidate ingredient↔compound relationship. This
  is discovery evidence, never a dietary assertion.
  """
  def compound_ingredient_cooccurrences do
    Repo.all(
      from(m in StudyEntityMention,
        join: si in StudyIngredient,
        on: si.study_id == m.study_id,
        where: m.entity_type == "chemical" and not is_nil(m.compound_id),
        group_by: [si.ingredient_id, m.compound_id],
        select: %{
          ingredient_id: si.ingredient_id,
          compound_id: m.compound_id,
          study_count: count(m.study_id, :distinct)
        }
      )
    )
  end

  @doc "Distinct co-occurrence study count for one `(ingredient_id, compound_id)` pair."
  def cooccurrence_study_count(ingredient_id, compound_id) do
    Repo.one(
      from(m in StudyEntityMention,
        join: si in StudyIngredient,
        on: si.study_id == m.study_id,
        where:
          m.entity_type == "chemical" and m.compound_id == ^compound_id and
            si.ingredient_id == ^ingredient_id,
        select: count(m.study_id, :distinct)
      )
    ) || 0
  end

  # ── Species-level co-occurrence (candidate derivation, stage 4) ─────────────
  # Same evidence as the ingredient version, one join deeper: a study's linked
  # ingredients are grouped up to their `FoundementalFoodSpecies` via `FoundementalFood`.

  @doc """
  Distinct-study co-occurrence counts per `(species_id, compound_id)`: a resolved
  chemical mention appearing in a paper linked to any ingredient of the species.
  Returns `[%{species_id: _, compound_id: _, study_count: _}]`.
  """
  def species_compound_cooccurrences do
    Repo.all(
      from(m in StudyEntityMention,
        join: si in StudyIngredient,
        on: si.study_id == m.study_id,
        join: ff in FoundementalFood,
        on: ff.ingredient_id == si.ingredient_id,
        where: m.entity_type == "chemical" and not is_nil(m.compound_id),
        group_by: [ff.foundemental_species_id, m.compound_id],
        select: %{
          species_id: ff.foundemental_species_id,
          compound_id: m.compound_id,
          study_count: count(m.study_id, :distinct)
        }
      )
    )
  end

  @doc "Distinct co-occurrence study count for one `(species_id, compound_id)` pair."
  def species_cooccurrence_study_count(species_id, compound_id) do
    Repo.one(
      from(m in StudyEntityMention,
        join: si in StudyIngredient,
        on: si.study_id == m.study_id,
        join: ff in FoundementalFood,
        on: ff.ingredient_id == si.ingredient_id,
        where:
          m.entity_type == "chemical" and m.compound_id == ^compound_id and
            ff.foundemental_species_id == ^species_id,
        select: count(m.study_id, :distinct)
      )
    ) || 0
  end

  @doc "Distinct study ids backing a `(species_id, compound_id)` co-occurrence — the provenance."
  def species_cooccurrence_studies(species_id, compound_id) do
    Repo.all(
      from(m in StudyEntityMention,
        join: si in StudyIngredient,
        on: si.study_id == m.study_id,
        join: ff in FoundementalFood,
        on: ff.ingredient_id == si.ingredient_id,
        where:
          m.entity_type == "chemical" and m.compound_id == ^compound_id and
            ff.foundemental_species_id == ^species_id,
        distinct: true,
        select: m.study_id
      )
    )
  end

  # ── PMC full-text (measurement extraction pipeline) ────────────────────────

  @doc "Store (or refresh) a study's fetched PMC full text; one row per study."
  def upsert_full_text(attrs) do
    %StudyFullText{}
    |> StudyFullText.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: [:study_id]
    )
  end

  @doc "Upsert the PMC fetch-attempt ledger row for a study."
  def record_pmc_attempt(attrs) do
    %PmcFetchAttempt{}
    |> PmcFetchAttempt.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: [:study_id]
    )
  end

  @doc "Has a PMC fetch been attempted for this study?"
  def pmc_attempted?(study_id),
    do: Repo.exists?(from(a in PmcFetchAttempt, where: a.study_id == ^study_id))

  @doc "A study's stored PMC full text, or `nil`."
  def get_full_text(study_id), do: Repo.get_by(StudyFullText, study_id: study_id)

  @doc "A batch of PMID-bearing studies with no PMC fetch attempt yet, newest first."
  def list_unfetched_studies(limit) do
    Repo.all(
      from(s in ScientificStudy,
        left_join: a in PmcFetchAttempt,
        on: a.study_id == s.id,
        where: not is_nil(s.pmid) and is_nil(a.id),
        order_by: [desc: s.id],
        limit: ^limit
      )
    )
  end

  @doc "PMC fetch coverage: attempted studies / PMID-bearing studies."
  def pmc_fetch_progress do
    total = Repo.aggregate(from(s in ScientificStudy, where: not is_nil(s.pmid)), :count)
    processed = Repo.aggregate(PmcFetchAttempt, :count, :study_id)
    %{processed: processed, total: total}
  end

  @doc """
  Was this study discovered by the path-B Glycemic Index crawl term
  (`scientific_name × "glycemic index"`)? Signals the local-AI service to also run GI
  extraction over its full text. See `docs/implementation/science/glycemic_index_licensing.md`.
  """
  def gi_discovered?(study_id) do
    Repo.exists?(
      from(l in StudyIngredient,
        where: l.study_id == ^study_id and ilike(l.search_term, "%glycemic index")
      )
    )
  end

  @doc "Distinct `FoundementalFoodSpecies` ids a study is linked to (via its ingredients)."
  def species_ids_for_study(study_id) do
    Repo.all(
      from(l in StudyIngredient,
        join: ff in FoundementalFood,
        on: ff.ingredient_id == l.ingredient_id,
        where: l.study_id == ^study_id,
        distinct: true,
        select: ff.foundemental_species_id
      )
    )
  end

  @doc "Distinct resolved compound ids a study mentions (chemicals)."
  def compound_ids_for_study(study_id) do
    Repo.all(
      from(m in StudyEntityMention,
        where:
          m.study_id == ^study_id and m.entity_type == "chemical" and not is_nil(m.compound_id),
        distinct: true,
        select: m.compound_id
      )
    )
  end

  defp to_int(v) when is_integer(v), do: v

  defp to_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp to_int(_), do: nil
end
