defmodule MehungryWeb.NutritionistLive.ResearchSearch do
  @moduledoc """
  Nutritionist **research search** landing (`/nutritionist/research`) — dual-mode.

  - **Conditions** (default, fast path): a search box over the full condition list
    (`FactMining.conditions_for_search/1`); picking one opens its grouped results
    (`ResearchCondition`).
  - **All research** (global, deep path): a cross-condition full-text search over
    mined findings + paper titles/abstracts (`FactMining.search_all_research/2`),
    rendered as **one card per PMID** with a per-condition labelled row list — a
    finding-match outranks a title/abstract-only one (abstract-inclusive). Both
    modes share the one search box; a segmented toggle switches intent.
  - **PubMed** (any paper): a title, PMID, PMCID, DOI or PubMed link is looked up
    on PubMed itself (`Literature.search_pubmed/1`), on submit only (NCBI rate
    limits). Opening a result puts it in the study registry and goes to its
    library page (`SavedPaperLive`), where it can be saved and annotated.

  Read-only over already-mined literature (the external biomed-fact-miner) —
  nothing is crawled on demand.
  """
  use MehungryWeb, :live_view

  import MehungryWeb.NutritionistLive.ResearchFormatting

  alias Mehungry.FactMining
  alias Mehungry.FactMining.QueryTranslation
  alias Mehungry.Literature
  alias Mehungry.Professionals.SavedPapers

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Research"))
     |> assign(:extension_hint, extension_hint?(socket.assigns.current_user))
     |> assign(:mode, :conditions)
     |> assign(:query, "")
     |> assign(:catalog, localize_entries(FactMining.conditions_for_search()))
     |> assign(:results, [])
     # Tracked, already-mined conditions the current All-research term resolves to
     # — surfaced as a "Browse condition" shortcut above the paper cards.
     |> assign(:condition_matches, [])
     # When a typo'd query returns nothing, we auto-retry a trigram-corrected
     # spelling and show `{original, corrected}` here as a "showing results for…".
     |> assign(:corrected, nil)
     |> assign(:untranslated, nil)
     # PubMed tab: :idle | :searching | :done | :error, its results (plain maps,
     # nothing stored) and which of them the nutritionist already saved.
     |> assign(:pubmed_state, :idle)
     |> assign(:pubmed_results, [])
     |> assign(:saved_pmids, MapSet.new())
     # Which All-research cards (by study id) the nutritionist saved.
     |> assign(:saved_study_ids, MapSet.new())
     |> assign(:opening_pmid, nil)}
  end

  @impl true
  def handle_event("set_mode", %{"mode" => mode}, socket) do
    mode =
      case mode do
        "papers" -> :papers
        "pubmed" -> :pubmed
        _ -> :conditions
      end

    {:noreply, assign(socket, mode: mode) |> run_query(socket.assigns.query)}
  end

  # Typing (phx-change). Enter is `submit_search` — the submit binding is what
  # stops Enter from doing a native form submit that would reload the page and
  # reset the mode back to Conditions.
  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, assign(socket, :query, q) |> run_query(q)}
  end

  # Enter. PubMed is searched only here — typing (`search`) just keeps the text.
  def handle_event("submit_search", %{"q" => q}, %{assigns: %{mode: :pubmed}} = socket) do
    {:noreply, socket |> assign(:query, q) |> search_pubmed(q)}
  end

  def handle_event("submit_search", params, socket), do: handle_event("search", params, socket)

  def handle_event("open_paper", %{"pmid" => pmid}, socket) do
    {:noreply, open_paper(socket, pmid)}
  end

  # All-research card: the paper is already in the registry.
  def handle_event("toggle_saved_paper", %{"study_id" => study_id}, socket) do
    user_id = socket.assigns.current_user.id

    case Integer.parse(study_id) do
      {id, ""} ->
        if MapSet.member?(socket.assigns.saved_study_ids, id),
          do: SavedPapers.unsave(user_id, id),
          else: SavedPapers.save(user_id, id)

        {:noreply, socket |> assign_saved_cards() |> refresh_saved_pmids()}

      _ ->
        {:noreply, socket}
    end
  end

  # PubMed result: unsave at once; saving first puts the paper in the registry
  # (a PubMed fetch), so it runs async.
  def handle_event("toggle_saved_paper", %{"pmid" => pmid}, socket) do
    user_id = socket.assigns.current_user.id

    with {int, ""} <- Integer.parse(pmid) do
      if MapSet.member?(socket.assigns.saved_pmids, int) do
        if study = Literature.get_study_by_pmid(int), do: SavedPapers.unsave(user_id, study.id)
        {:noreply, refresh_saved_pmids(socket)}
      else
        {:noreply,
         start_async(socket, {:save_pmid, int}, fn ->
           with {:ok, study} <- Literature.fetch_and_upsert_study(int),
                do: SavedPapers.save(user_id, study.id)
         end)}
      end
    else
      _ -> {:noreply, socket}
    end
  end

  defp refresh_saved_pmids(socket) do
    pmids = Enum.map(socket.assigns.pubmed_results, & &1.pmid)
    assign(socket, :saved_pmids, SavedPapers.saved_pmids(socket.assigns.current_user.id, pmids))
  end

  @impl true
  def handle_async(:pubmed_search, {:ok, {:ok, results}}, socket) do
    pmids = Enum.map(results, & &1.pmid)

    {:noreply,
     assign(socket,
       pubmed_state: :done,
       pubmed_results: results,
       saved_pmids: SavedPapers.saved_pmids(socket.assigns.current_user.id, pmids)
     )}
  end

  def handle_async({:save_pmid, _pmid}, {:ok, {:ok, _saved}}, socket) do
    {:noreply,
     socket
     |> refresh_saved_pmids()
     |> put_flash(:info, gettext("Saved to your papers."))}
  end

  def handle_async({:save_pmid, _pmid}, _failed, socket) do
    {:noreply,
     put_flash(socket, :error, gettext("PubMed could not be reached. Try again in a moment."))}
  end

  def handle_async(:pubmed_search, _error, socket) do
    {:noreply, assign(socket, pubmed_state: :error, pubmed_results: [])}
  end

  def handle_async(:open_paper, {:ok, {:ok, study}}, socket) do
    {:noreply, push_navigate(socket, to: ~p"/nutritionist/research/papers/#{study.id}")}
  end

  def handle_async(:open_paper, {:ok, {:error, :not_found}}, socket) do
    {:noreply,
     socket
     |> assign(:opening_pmid, nil)
     |> put_flash(:error, gettext("PubMed has no paper with that PMID."))}
  end

  def handle_async(:open_paper, _error, socket) do
    {:noreply,
     socket
     |> assign(:opening_pmid, nil)
     |> put_flash(:error, gettext("PubMed could not be reached. Try again in a moment."))}
  end

  # A PMID (or a PubMed link) opens that paper straight away; anything else is a
  # PubMed search.
  defp search_pubmed(socket, q) do
    case Literature.parse_pubmed_query(q) do
      :blank ->
        assign(socket, pubmed_state: :idle, pubmed_results: [])

      {:pmid, pmid} ->
        open_paper(socket, pmid)

      _ ->
        socket
        |> assign(:pubmed_state, :searching)
        |> start_async(:pubmed_search, fn -> Literature.search_pubmed(q) end)
    end
  end

  defp open_paper(socket, pmid) do
    socket
    |> assign(:opening_pmid, to_string(pmid))
    |> start_async(:open_paper, fn -> Literature.fetch_and_upsert_study(to_string(pmid)) end)
  end

  # Run the active mode's query. Conditions filters the catalog (tolerant: accents,
  # word order, synonyms, typo correction); papers runs the global cross-condition
  # search (blank → no cards) and also surfaces any tracked, mined condition the
  # term resolves to as a shortcut.
  defp run_query(%{assigns: %{mode: :conditions}} = socket, q) do
    %{entries: entries, corrected: corrected} = FactMining.search_conditions(q)

    assign(socket,
      catalog: localize_entries(entries),
      corrected: corrected,
      condition_matches: []
    )
  end

  # PubMed runs on submit (see handle_event "search"), never while typing.
  defp run_query(%{assigns: %{mode: :pubmed}} = socket, _q), do: socket

  defp run_query(%{assigns: %{mode: :papers}} = socket, q) do
    socket
    |> assign(condition_matches: condition_matches(q), untranslated: nil)
    |> run_papers_query(q)
    |> assign_saved_cards()
  end

  defp assign_saved_cards(socket) do
    ids = socket.assigns.results |> Enum.map(& &1.study_id) |> Enum.reject(&is_nil/1)

    assign(
      socket,
      :saved_study_ids,
      SavedPapers.saved_study_ids(socket.assigns.current_user.id, ids)
    )
  end

  defp run_papers_query(socket, q) do
    # The papers are English (7-F): a Greek query is searched in English and
    # says so; one with words we can't translate asks for the English term.
    case QueryTranslation.to_english(q) do
      {:ok, english} ->
        case FactMining.search_all_research(english) do
          [] ->
            assign(socket, results: [], corrected: {String.trim(q), english})

          results ->
            assign(socket,
              results: localize_cards(results),
              corrected: {String.trim(q), english}
            )
        end

      {:untranslated, words} ->
        assign(socket, results: [], corrected: nil, untranslated: Enum.join(words, " "))

      :not_greek ->
        search_papers(socket, q)
    end
  end

  defp search_papers(socket, q) do
    case FactMining.search_all_research(q) do
      [] ->
        # Nothing matched — try a trigram-corrected spelling (e.g. a missing
        # letter) before giving up, and surface what we searched instead.
        case FactMining.spelling_suggestion(q) do
          nil ->
            assign(socket, results: [], corrected: nil)

          suggestion ->
            case FactMining.search_all_research(suggestion) do
              [] ->
                assign(socket, results: [], corrected: nil)

              results ->
                assign(socket,
                  results: localize_cards(results),
                  corrected: {String.trim(q), suggestion}
                )
            end
        end

      results ->
        assign(socket, results: localize_cards(results), corrected: nil)
    end
  end

  defp with_studies(catalog), do: Enum.filter(catalog, &(&1.study_count > 0))
  defp without_studies(catalog), do: Enum.reject(catalog, &(&1.study_count > 0))

  attr :entry, :map, required: true

  defp catalog_row(assigns) do
    ~H"""
    <li class="border-b border-line">
      <.link
        navigate={~p"/nutritionist/research/#{@entry.condition.id}"}
        class="flex items-center justify-between gap-3 px-2 py-2.5 rounded-md hover:bg-ink-panel2 transition"
      >
        <span class={[
          "font-medium",
          if(@entry.study_count > 0, do: "text-parchment", else: "text-parchment-dim")
        ]}>
          {@entry.condition.name}
        </span>
        <span class="text-xs text-parchment-dim shrink-0">
          {ngettext("%{count} study", "%{count} studies", @entry.study_count)}
        </span>
      </.link>
    </li>
    """
  end

  # Condition names in the workspace language (5-C), clinical ones only, each
  # once, the common ones first (5-F).
  defp localize_entries(entries) do
    named =
      entries
      |> Enum.map(& &1.condition)
      |> MehungryWeb.ConditionNames.localize()
      |> Map.new(&{&1.id, &1})

    entries
    |> Enum.map(&%{&1 | condition: Map.get(named, &1.condition.id, &1.condition)})
    # Clinical conditions only, each once, the common ones first (5-F).
    |> Mehungry.Health.ClinicalConditions.for_picker(& &1.condition)
  end

  defp localize_cards(cards) do
    ids = for card <- cards, c <- card.conditions, uniq: true, do: c.condition_id

    names =
      Mehungry.Health.list_conditions_by_ids(ids)
      |> MehungryWeb.ConditionNames.localize()
      |> Map.new(&{&1.id, &1.name})

    Enum.map(cards, fn card ->
      %{
        card
        | conditions:
            Enum.map(
              card.conditions,
              &%{&1 | condition_name: Map.get(names, &1.condition_id, &1.condition_name)}
            )
      }
    end)
  end

  # Tracked conditions with at least one mined study that the All-research term
  # resolves to (tolerant match) — the bridge back to the curated Conditions page.
  defp condition_matches(q) do
    if String.trim(q || "") == "" do
      []
    else
      FactMining.search_conditions(q).entries
      |> Enum.filter(&(&1.study_count > 0))
      |> Enum.take(3)
      |> localize_entries()
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-3xl">
      <%!-- "My notes" is in the nav under Research (7-G). --%>
      <.page_header
        title={gettext("Research")}
        subtitle={
          gettext(
            "Search pre-digested, nutrition-relevant PubMed research. Browse by condition, or search every condition at once for a substance or term."
          )
        }
        class="mb-5"
      />

      <%!-- Mode toggle: Conditions (fast path) vs All research (global). --%>
      <div
        class="inline-flex items-center gap-1 mb-4 p-1 rounded-xl bg-ink-panel2"
        role="tablist"
        aria-label={gettext("Search mode")}
      >
        <button
          :for={
            {key, label} <- [
              {:conditions, gettext("Conditions")},
              {:papers, gettext("All research")},
              {:pubmed, gettext("PubMed")}
            ]
          }
          type="button"
          role="tab"
          aria-selected={to_string(@mode == key)}
          phx-click="set_mode"
          phx-value-mode={key}
          class={[
            "px-3 py-1.5 rounded-lg text-sm transition-colors",
            if(@mode == key,
              do: "bg-basil/15 text-basil font-medium",
              else: "text-parchment-dim hover:text-parchment"
            )
          ]}
        >
          {label}
        </button>
      </div>

      <form id="research-search-form" phx-change="search" phx-submit="submit_search" class="mb-2">
        <div class="relative">
          <%!-- Magnifier (idle) swaps to a spinner while a search request is in
               flight. LiveView stamps phx-change-loading/phx-submit-loading on this
               form the instant the event is pushed and strips it when the diff
               lands — so this is the pending cue even though run_query is sync. --%>
          <.icon
            name="hero-magnifying-glass"
            class="w-5 h-5 absolute left-3 top-1/2 -translate-y-1/2 text-parchment-dim phx-change-loading:hidden phx-submit-loading:hidden"
          />
          <svg
            viewBox="0 0 24 24"
            fill="none"
            aria-hidden="true"
            class="hidden phx-change-loading:block phx-submit-loading:block w-5 h-5 absolute left-3 top-1/2 -translate-y-1/2 text-basil animate-spin motion-reduce:animate-none"
          >
            <circle cx="12" cy="12" r="9" stroke="currentColor" stroke-width="2.5" class="opacity-25" />
            <path
              d="M21 12a9 9 0 0 0-9-9"
              stroke="currentColor"
              stroke-width="2.5"
              stroke-linecap="round"
            />
          </svg>
          <input
            type="text"
            name="q"
            aria-label={
              case @mode do
                :papers -> gettext("Search all research")
                :pubmed -> gettext("Search PubMed")
                _ -> gettext("Search conditions")
              end
            }
            value={@query}
            phx-debounce="250"
            autocomplete="off"
            placeholder={
              case @mode do
                :papers -> gettext("Search all research — e.g. curcumin, low-FODMAP")
                :pubmed -> gettext("Paper title, PMID or PubMed link")
                _ -> gettext("Search a condition — e.g. Ulcerative Colitis")
              end
            }
            class="w-full pl-10 pr-4 py-2.5 rounded-xl bg-ink-panel2 border border-ink-panel2 text-parchment placeholder:text-parchment-dim focus:outline-none focus:border-basil"
          />
          <%!-- Indeterminate sweep under the field — motion even on a fast query. --%>
          <span
            aria-hidden="true"
            class="hidden phx-change-loading:block phx-submit-loading:block absolute inset-x-0 -bottom-1 h-0.5 overflow-hidden rounded-full"
          >
            <span class="block h-full w-1/3 bg-basil animate-sweep motion-reduce:animate-none"></span>
          </span>
        </div>
      </form>

      <.extension_hint show={@extension_hint} class="mt-3 mb-4" />

      <p :if={@mode == :papers} class="text-xs text-parchment-dim/80 mb-5">
        {gettext(
          "Searches distilled findings, titles, and abstracts across every condition — not full paper text."
        )}
      </p>
      <p :if={@mode == :pubmed} class="text-xs text-parchment-dim/80 mb-5">
        {gettext(
          "Any paper on PubMed. Type a title (or words from it) and press Enter, or paste a PMID or PubMed link. Save a paper to come back to it and keep notes on it."
        )}
        <.link navigate={~p"/nutritionist/research/papers"} class="text-basil hover:underline">
          {gettext("Saved papers")}
        </.link>
      </p>
      <div :if={@mode == :conditions} class="mb-5"></div>

      <%!-- ── PubMed mode (any paper) ──────────────────────────────────────── --%>
      <div :if={@mode == :pubmed} id="pubmed-results" aria-live="polite">
        <p :if={@opening_pmid} class="text-sm text-parchment-dim py-4">
          {gettext("Opening PMID %{pmid}…", pmid: @opening_pmid)}
        </p>
        <p :if={@pubmed_state == :searching} class="text-sm text-parchment-dim py-8 text-center">
          {gettext("Searching PubMed…")}
        </p>
        <p :if={@pubmed_state == :error} class="text-sm text-status-crit py-8 text-center">
          {gettext("PubMed could not be reached. Try again in a moment.")}
        </p>
        <p
          :if={@pubmed_state == :done and @pubmed_results == []}
          class="text-sm text-parchment-dim py-8 text-center"
        >
          {gettext("PubMed found no paper for “%{q}”.", q: @query)}
        </p>

        <ul :if={@pubmed_state == :done and @pubmed_results != []} class="space-y-2">
          <li
            :for={paper <- @pubmed_results}
            id={"pubmed-#{paper.pmid}"}
            class="p-4 rounded-xl bg-ink-panel2 border border-ink-panel2"
          >
            <button
              type="button"
              phx-click="open_paper"
              phx-value-pmid={paper.pmid}
              class="text-left text-parchment font-medium hover:text-basil hover:underline"
            >
              {paper.title || gettext("PMID %{pmid}", pmid: paper.pmid)}
            </button>
            <p :if={authors_line(paper.authors)} class="text-xs text-parchment-dim mt-1">
              {authors_line(paper.authors)}
            </p>
            <div class="flex flex-wrap items-center gap-1.5 mt-2 text-xs">
              <.save_paper_button
                saved={MapSet.member?(@saved_pmids, paper.pmid)}
                phx-value-pmid={paper.pmid}
              />
              <span :if={paper.journal} class="px-2 py-0.5 rounded-full bg-ink text-parchment-dim">
                {paper.journal}
              </span>
              <span
                :if={paper.publication_date}
                class="px-2 py-0.5 rounded-full bg-ink text-parchment-dim"
              >
                {paper.publication_date}
              </span>
              <span class="px-2 py-0.5 rounded-full bg-ink text-parchment-dim">
                PMID {paper.pmid}
              </span>
            </div>
          </li>
        </ul>
      </div>

      <%!-- ── Conditions mode ──────────────────────────────────────────────── --%>
      <div :if={@mode == :conditions}>
        <%!-- Auto-corrected a typo'd condition name — mirror the All-research banner. --%>
        <p :if={@corrected} class="text-xs text-parchment-dim mb-3">
          {gettext("Showing results for")}
          <span class="text-parchment font-medium">“{elem(@corrected, 1)}”</span>
          — {gettext("searched for")} <span class="italic">“{elem(@corrected, 0)}”</span>
        </p>

        <div :if={@catalog == [] and @query != ""} class="py-8 text-center">
          <p class="text-sm text-parchment-dim">
            {gettext("No conditions match “%{query}”.", query: @query)}
          </p>
          <%!-- The term isn't a condition name — offer it to the global search
               (e.g. a substance like “curcumin”). set_mode re-runs this query. --%>
          <button
            type="button"
            phx-click="set_mode"
            phx-value-mode="papers"
            class="inline-flex items-center gap-1.5 mt-3 px-3 py-1.5 rounded-lg text-sm bg-basil/15 text-basil font-medium hover:bg-basil/25 transition"
          >
            {gettext("Search all research for “%{query}”", query: @query)}
            <.icon name="hero-arrow-right" class="w-4 h-4" />
          </button>
        </div>

        <p :if={@catalog == [] and @query == ""} class="text-sm text-parchment-dim py-8 text-center">
          {gettext("No conditions available yet.")}
        </p>

        <%!-- Compact rows in two columns (worklist 3-C 9): ~190 conditions as
             cards made a 14,000px page. Conditions with studies first; the ones
             with none yet fold under "Show all" (6-I) — open while searching, so
             a typed condition is never hidden. --%>
        <ul id="condition-catalog" class="grid sm:grid-cols-2 gap-x-6 border-t border-line">
          <.catalog_row :for={entry <- with_studies(@catalog)} entry={entry} />
        </ul>

        <details
          :if={without_studies(@catalog) != []}
          id="conditions-without-studies"
          class="mt-4"
          open={@query != "" or with_studies(@catalog) == []}
        >
          <summary class="cursor-pointer text-sm font-medium text-paprika">
            {ngettext(
              "Show all — %{count} condition without studies yet",
              "Show all — %{count} conditions without studies yet",
              length(without_studies(@catalog))
            )}
          </summary>
          <ul class="mt-2 grid sm:grid-cols-2 gap-x-6 border-t border-line">
            <.catalog_row :for={entry <- without_studies(@catalog)} entry={entry} />
          </ul>
        </details>
      </div>

      <%!-- ── All-research mode (global, one card per PMID) ─────────────────── --%>
      <div :if={@mode == :papers} aria-live="polite">
        <%!-- Cross-link back to the curated Conditions page: the global search can
             miss a tracked condition's rich page (the index only matches papers
             literally containing the term), so lead with a direct shortcut. --%>
        <div :if={@condition_matches != []} class="mb-4 space-y-2">
          <.link
            :for={m <- @condition_matches}
            navigate={~p"/nutritionist/research/#{m.condition.id}"}
            class="flex items-center justify-between gap-3 px-4 py-3 rounded-xl bg-basil/10 border border-basil/30 hover:bg-basil/20 transition"
          >
            <span class="min-w-0">
              <span class="block text-xs uppercase tracking-wide text-basil/80">
                {gettext("Tracked condition")}
              </span>
              <span class="text-parchment font-medium">
                {gettext("Browse %{name}", name: m.condition.name)}
              </span>
            </span>
            <span class="flex items-center gap-1.5 text-xs text-parchment-dim shrink-0">
              {ngettext("%{count} study", "%{count} studies", m.study_count)}
              <.icon name="hero-arrow-right" class="w-4 h-4 text-basil" />
            </span>
          </.link>
        </div>

        <p :if={@query == ""} class="text-sm text-parchment-dim py-8 text-center">
          {gettext("Type a term to search findings and abstracts across every condition.")}
        </p>

        <p
          :if={@query != "" and @results == [] and @untranslated}
          id="research-search-in-english"
          class="text-sm text-parchment-dim py-8 text-center"
        >
          {gettext(
            "The research is in English, and we don't know “%{words}” yet. Search with the English term (for example “zinc” for “ψευδάργυρος”).",
            words: @untranslated
          )}
        </p>
        <p
          :if={@query != "" and @results == [] and !@untranslated}
          class="text-sm text-parchment-dim py-8 text-center"
        >
          {gettext(
            "No findings or abstracts mention “%{q}” in any condition. Full paper text isn't searchable — open papers on PubMed to check.",
            q: (@corrected && elem(@corrected, 1)) || @query
          )}
        </p>

        <%!-- Auto-corrected a typo'd query — tell the nutritionist what we searched. --%>
        <p :if={@corrected} class="text-xs text-parchment-dim mb-3">
          {gettext("Showing results for")}
          <span class="text-parchment font-medium">“{elem(@corrected, 1)}”</span>
          — {gettext("searched for")} <span class="italic">“{elem(@corrected, 0)}”</span>
        </p>

        <p :if={@results != []} class="text-xs text-parchment-dim mb-3">
          {ngettext(
            "%{count} matching paper — best match first.",
            "%{count} matching papers — best match first.",
            length(@results)
          )}<span :if={length(@results) == 50}>{gettext("(showing the top 50)")}</span>
        </p>

        <.global_result_card
          :for={card <- @results}
          card={card}
          query={@query}
          saved={MapSet.member?(@saved_study_ids, card.study_id)}
        />
      </div>
    </div>
    """
  end

  # One card per PMID: the paper, its match cue, and the per-condition rows it's
  # filed under — each row keeps its own verification label (never collapsed).
  attr(:card, :map, required: true)
  attr(:query, :any, required: true)
  attr(:saved, :boolean, default: false)

  defp global_result_card(assigns) do
    ~H"""
    <article class="mb-3 p-4 rounded-xl bg-ink-panel2 border border-ink-panel2">
      <a
        href={pubmed_url(@card)}
        target="_blank"
        rel="noopener"
        class="text-parchment font-medium hover:text-basil hover:underline"
      >
        <.highlighted
          text={@card.title || gettext("PMID %{pmid}", pmid: @card.pmid || "—")}
          query={@query}
        />
      </a>

      <p :if={authors_line(@card.authors)} class="text-xs text-parchment-dim mt-1">
        {authors_line(@card.authors)}
      </p>

      <div class="flex flex-wrap items-center gap-1.5 mt-2 text-xs">
        <span
          :if={@card.any_in_finding}
          class="px-2 py-0.5 rounded-full bg-basil/15 text-basil font-medium"
          title={gettext("Your term appears in a distilled finding of this paper.")}
        >
          {gettext("Matched in a finding")}
        </span>
        <span
          :if={not @card.any_in_finding}
          class="px-2 py-0.5 rounded-full bg-ink text-parchment-dim"
          title={gettext("Your term appears only in this paper's abstract — no finding mentions it.")}
        >
          {gettext("Matched in abstract")}
        </span>
        <span
          :if={@card.medline?}
          class="px-2 py-0.5 rounded-full bg-basil/15 text-basil font-medium"
          title={gettext("Published in a MEDLINE-indexed journal.")}
        >
          {gettext("MEDLINE")}
        </span>
        <span :if={@card.journal} class="px-2 py-0.5 rounded-full bg-ink text-parchment-dim">
          {@card.journal}
        </span>
        <span :if={@card.publication_year} class="px-2 py-0.5 rounded-full bg-ink text-parchment-dim">
          {@card.publication_year}
        </span>
        <.save_paper_button
          :if={@card.study_id}
          saved={@saved}
          phx-value-study_id={@card.study_id}
        />
        <.link
          :if={@card.study_id}
          navigate={~p"/nutritionist/research/papers/#{@card.study_id}"}
          class="px-2 py-0.5 rounded-full bg-ink text-basil hover:underline inline-flex items-center gap-1"
        >
          <.icon name="hero-document-text" class="w-3 h-3" /> {gettext("Open paper")}
        </.link>
      </div>

      <%!-- Abstract snippet only when the match was abstract-only (no finding hit). --%>
      <p :if={@card.abstract_snippet} class="text-xs text-parchment-dim/80 italic mt-2 line-clamp-3">
        <.highlighted text={@card.abstract_snippet} query={@query} />
      </p>

      <%!-- Per-condition rows: the paper's findings under each condition it's filed
           under, verified-first, each keeping its own label. The chip deep-links to
           that condition's research page. --%>
      <ul class="mt-3 space-y-1.5 border-t border-ink pt-3">
        <li
          :for={c <- @card.conditions}
          class="text-xs flex flex-wrap items-baseline gap-x-1.5 gap-y-0.5"
        >
          <.link
            navigate={~p"/nutritionist/research/#{c.condition_id}"}
            class="px-2 py-0.5 rounded-full bg-ink text-parchment hover:text-basil shrink-0"
          >
            {c.condition_name}
          </.link>
          <.verification_label label={c.label} />
          <span class="text-parchment-dim">·</span>
          <span class="text-parchment-dim min-w-0">
            <.highlighted text={c.finding_text} query={@query} />
          </span>
        </li>
      </ul>
    </article>
    """
  end
end
