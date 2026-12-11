defmodule MehungryWeb.NutritionistLive.SavedPapersLive do
  @moduledoc """
  The nutritionist's research library (`/nutritionist/research/papers`): every
  paper they saved, newest first, with its conditions, how many notes they wrote
  on it, and whether its full text is kept (licence allows reuse) or only its
  link. Each opens `SavedPaperLive`. Owner-only.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Professionals.SavedPapers
  alias MehungryWeb.NutritionistLive.ResearchReader, as: Reader

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Saved papers"))
     |> assign(:query, "")
     |> load()}
  end

  @impl true
  def handle_event("filter", %{"q" => q}, socket),
    do: {:noreply, assign(socket, :query, String.slice(q, 0, 100))}

  def handle_event("unsave", %{"study_id" => study_id}, socket) do
    case Integer.parse(to_string(study_id)) do
      {id, ""} -> {:ok, _} = SavedPapers.unsave(socket.assigns.current_user.id, id)
      _ -> :ok
    end

    {:noreply, socket |> load() |> put_flash(:info, gettext("Removed. Your notes on it stay."))}
  end

  defp load(socket) do
    papers = SavedPapers.list_for_user(socket.assigns.current_user.id)
    study_ids = Enum.map(papers, & &1.saved.study_id)

    condition_names =
      papers
      |> Enum.flat_map(& &1.saved.conditions)
      |> Enum.uniq_by(& &1.id)
      |> MehungryWeb.ConditionNames.localize()
      |> Map.new(&{&1.id, &1.name})

    socket
    |> assign(:papers, papers)
    |> assign(:full_text_ids, Mehungry.Literature.displayable_full_text_study_ids(study_ids))
    |> assign(:condition_names, condition_names)
  end

  defp visible(papers, ""), do: papers

  defp visible(papers, query) do
    words = query |> String.downcase() |> String.split(~r/\s+/, trim: true)

    Enum.filter(papers, fn %{saved: saved} ->
      haystack =
        [saved.study.title, saved.study.journal, to_string(saved.study.pmid)]
        |> Kernel.++(saved.study.authors || [])
        |> Enum.reject(&is_nil/1)
        |> Enum.join(" ")
        |> String.downcase()

      Enum.all?(words, &String.contains?(haystack, &1))
    end)
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :shown, visible(assigns.papers, String.trim(assigns.query)))

    ~H"""
    <div class="max-w-3xl">
      <header class="mb-6">
        <MehungryWeb.NutritionistNav.breadcrumbs
          class="mb-1"
          items={[{gettext("Research"), ~p"/nutritionist/research"}, {gettext("Saved papers"), nil}]}
        />
        <h1 class="text-2xl font-display font-bold text-parchment">{gettext("Saved papers")}</h1>
        <p class="text-sm text-parchment-dim mt-1">
          {ngettext("%{count} saved paper", "%{count} saved papers", length(@papers))}. {gettext(
            "When a paper's licence allows it we keep its full text; otherwise its link and abstract."
          )}
        </p>
      </header>

      <div :if={@papers == []} class="text-sm text-parchment-dim py-8 text-center">
        <p>
          {gettext(
            "No saved papers yet. Find any paper on the Research page's PubMed tab, by title or PMID, and save it."
          )}
        </p>
        <.link
          navigate={~p"/nutritionist/research"}
          class="inline-flex items-center gap-1 text-basil hover:underline mt-2"
        >
          {gettext("Go to Research")} <.icon name="hero-arrow-right" class="w-4 h-4" />
        </.link>
      </div>

      <form :if={@papers != []} id="saved-papers-filter" phx-change="filter" class="mb-4 max-w-sm">
        <label for="saved-papers-q" class="sr-only">{gettext("Filter saved papers")}</label>
        <input
          id="saved-papers-q"
          type="search"
          name="q"
          value={@query}
          phx-debounce="150"
          autocomplete="off"
          placeholder={gettext("Filter by title, author, journal or PMID")}
          class="w-full bg-ink border border-ink-panel2 rounded-lg px-3 py-1.5 text-parchment text-sm"
        />
      </form>

      <p :if={@papers != [] and @shown == []} class="text-sm text-parchment-dim py-4">
        {gettext("No saved paper matches “%{query}”.", query: @query)}
      </p>

      <ul id="saved-papers" class="space-y-3">
        <li
          :for={%{saved: saved, note_count: note_count} <- @shown}
          id={"saved-paper-#{saved.study_id}"}
          class="p-4 rounded-xl bg-ink-panel2 border border-ink-panel2"
        >
          <div class="flex items-start justify-between gap-3">
            <.link
              navigate={~p"/nutritionist/research/papers/#{saved.study_id}"}
              class="text-parchment font-medium hover:text-basil hover:underline"
            >
              {Reader.title(saved.study)}
            </.link>
            <button
              type="button"
              phx-click="unsave"
              phx-value-study_id={saved.study_id}
              data-confirm={gettext("Remove this paper from your saved papers?")}
              class="tap-target shrink-0 text-parchment-dim hover:text-paprika"
              aria-label={gettext("Remove from saved papers")}
            >
              <.icon name="hero-trash" class="w-4 h-4" />
            </button>
          </div>

          <p :if={Reader.authors_line(saved.study)} class="text-xs text-parchment-dim mt-1">
            {Reader.authors_line(saved.study)}
          </p>

          <div class="flex flex-wrap items-center gap-1.5 mt-2 text-xs">
            <span
              :if={MapSet.member?(@full_text_ids, saved.study_id)}
              class="px-2 py-0.5 rounded-full bg-ink text-status-ok inline-flex items-center gap-1"
            >
              <.icon name="hero-document-text" class="w-3 h-3" /> {gettext("Full text")}
            </span>
            <span
              :if={not MapSet.member?(@full_text_ids, saved.study_id)}
              class="px-2 py-0.5 rounded-full bg-ink text-parchment-dim inline-flex items-center gap-1"
            >
              <.icon name="hero-link" class="w-3 h-3" /> {gettext("Link and abstract")}
            </span>
            <span
              :if={Reader.journal(saved.study)}
              class="px-2 py-0.5 rounded-full bg-ink text-parchment-dim"
            >
              {Reader.journal(saved.study)}
            </span>
            <span :if={note_count > 0} class="px-2 py-0.5 rounded-full bg-ink text-parchment-dim">
              {ngettext("%{count} note", "%{count} notes", note_count)}
            </span>
            <span
              :for={condition <- saved.conditions}
              class="px-2 py-0.5 rounded-full bg-basil/15 text-basil"
            >
              {Map.get(@condition_names, condition.id, condition.name)}
            </span>
          </div>
        </li>
      </ul>
    </div>
    """
  end
end
