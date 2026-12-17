defmodule MehungryWeb.NutritionistLive.MyResearchNotes do
  @moduledoc """
  The nutritionist's own **research notes** (`/nutritionist/research/notes`) —
  the saved suggestions + custom notes captured from the research search
  (`ResearchCondition`), the paper pages and the browser extension. Grouped by
  condition and, inside it, by paper: the paper's title is a heading shown once,
  with its notes under it. Each note links back to its passage (in the paper's
  page, and on the outside page it was marked on) and can be deleted. Private to
  the owning nutritionist.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Professionals.ResearchNotes
  alias Mehungry.Health

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket}
  end

  # A `condition_id` query param (e.g. from a client overview) scopes the page to
  # the notes saved under that one condition.
  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, assign_notes(socket, params["condition_id"])}
  end

  @impl true
  def handle_event("delete_note", %{"id" => id}, socket) do
    {:ok, _} = ResearchNotes.delete_note(socket.assigns.current_user.id, String.to_integer(id))

    condition_id =
      socket.assigns.filter_condition && to_string(socket.assigns.filter_condition.id)

    {:noreply, socket |> assign_notes(condition_id) |> put_flash(:info, gettext("Note removed."))}
  end

  defp assign_notes(socket, condition_id) do
    {condition, notes} = scoped_notes(socket.assigns.current_user.id, condition_id)

    socket
    |> assign(
      :page_title,
      if(condition,
        do: gettext("My notes · %{name}", name: condition.name),
        else: gettext("My notes")
      )
    )
    |> assign(:filter_condition, condition)
    |> assign(:count, length(notes))
    |> assign(:grouped, group_by_condition(notes))
  end

  # A valid `condition_id` filters to that condition's notes; anything else (blank,
  # non-integer, unknown id) falls back to the full list.
  defp scoped_notes(user_id, condition_id) when is_binary(condition_id) and condition_id != "" do
    case Integer.parse(condition_id) do
      {id, _} ->
        case Health.get_condition(id) do
          nil ->
            {nil, ResearchNotes.list_for_user(user_id)}

          condition ->
            {MehungryWeb.ConditionNames.localize(condition),
             ResearchNotes.list_for_user_and_condition(user_id, id)}
        end

      :error ->
        {nil, ResearchNotes.list_for_user(user_id)}
    end
  end

  defp scoped_notes(user_id, _), do: {nil, ResearchNotes.list_for_user(user_id)}

  # [{condition_or_nil, [note]}] in the notes' existing (newest-first) order.
  defp group_by_condition(notes) do
    named =
      notes
      |> Enum.map(& &1.condition)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq_by(& &1.id)
      |> MehungryWeb.ConditionNames.localize()
      |> Map.new(&{&1.id, &1})

    notes
    |> Enum.group_by(&(&1.condition && Map.get(named, &1.condition.id, &1.condition)))
    |> Enum.sort_by(fn {condition, _} -> condition_name(condition) end)
    |> Enum.map(fn {condition, notes} -> {condition, group_by_paper(notes)} end)
  end

  # [{study_or_nil, [note]}]: the papers in the order of their newest note, each
  # with its notes newest first; notes with no paper come last.
  defp group_by_paper(notes) do
    notes
    |> Enum.chunk_by(& &1.study_id)
    |> Enum.reduce([], fn [first | _] = chunk, acc ->
      case List.keyfind(acc, first.study_id, 0) do
        nil -> acc ++ [{first.study_id, first.study, chunk}]
        {id, study, earlier} -> List.keyreplace(acc, id, 0, {id, study, earlier ++ chunk})
      end
    end)
    |> Enum.sort_by(fn {study_id, _study, _notes} -> is_nil(study_id) end)
    |> Enum.map(fn {_id, study, paper_notes} -> {study, paper_notes} end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-3xl">
      <header class="mb-6">
        <MehungryWeb.NutritionistNav.breadcrumbs
          class="mb-1"
          items={[{gettext("Research"), ~p"/nutritionist/research"}, {gettext("My notes"), nil}]}
        />
        <h1 class="text-2xl font-display font-bold text-parchment">
          {gettext("My notes")}<span
            :if={@filter_condition}
            class="text-parchment-dim font-normal"
          > · {@filter_condition.name}</span>
        </h1>
        <p class="text-sm text-parchment-dim mt-1">
          {ngettext("%{count} saved note", "%{count} saved notes", @count)}<span :if={
            @filter_condition
          }> {gettext("for %{name}", name: @filter_condition.name)}</span>.
        </p>
        <.link
          :if={@filter_condition}
          navigate={~p"/nutritionist/research/notes"}
          class="inline-flex items-center gap-1 text-xs text-basil hover:underline mt-1"
        >
          {gettext("View all notes")}
        </.link>
      </header>

      <div :if={@count == 0} class="text-sm text-parchment-dim py-8 text-center">
        <%= if @filter_condition do %>
          <p>{gettext("No notes saved for %{name} yet.", name: @filter_condition.name)}</p>
          <.link
            navigate={~p"/nutritionist/research/#{@filter_condition.id}"}
            class="inline-flex items-center gap-1 text-basil hover:underline mt-2"
          >
            {gettext("Open %{name} research", name: @filter_condition.name)}
            <.icon name="hero-arrow-right" class="w-4 h-4" />
          </.link>
        <% else %>
          <p>
            {gettext("No saved notes yet. Open a condition's research and use")}
            <strong>{gettext("Save")}</strong>
            {gettext("on a suggested note, or write your own.")}
          </p>
        <% end %>
      </div>

      <section :for={{condition, papers} <- @grouped} class="mb-10">
        <h2 class="text-xs font-semibold uppercase tracking-wide text-parchment-dim mb-3">
          {condition_name(condition)}
        </h2>

        <%!-- One block per paper: its title once, as the heading of its notes. --%>
        <section
          :for={{study, notes} <- papers}
          id={paper_dom_id(condition, study)}
          class="mb-5 rounded-xl border border-line bg-ink-panel2 overflow-hidden"
        >
          <header class="px-4 py-3 border-b border-line bg-ink-panel border-l-4 border-l-basil">
            <h3 class="text-base font-semibold text-parchment leading-snug">
              <.link
                :if={study}
                navigate={~p"/nutritionist/research/papers/#{study.id}"}
                class="hover:text-basil hover:underline"
              >
                {study.title || gettext("PMID %{pmid}", pmid: study.pmid)}
              </.link>
              <span :if={is_nil(study)}>{gettext("Notes without a paper")}</span>
            </h3>
            <p
              :if={study}
              class="flex flex-wrap items-center gap-x-2 gap-y-1 mt-1 text-xs text-parchment-dim"
            >
              <span :if={study.journal}>{study.journal}</span>
              <span :if={study.publication_date}>{study.publication_date}</span>
              <a
                :if={pubmed_link(study)}
                href={pubmed_link(study)}
                target="_blank"
                rel="noopener"
                class="text-basil hover:underline"
              >
                PMID {study.pmid} ↗
              </a>
              <span>· {ngettext("%{count} note", "%{count} notes", length(notes))}</span>
            </p>
          </header>

          <ul class="divide-y divide-line">
            <li :for={note <- notes} id={"note-#{note.id}"} class="px-4 py-3">
              <div class="flex items-start justify-between gap-3">
                <%!-- What kind of note, by icon and word (not brand orange). --%>
                <span class="inline-flex items-center gap-1 text-xs px-2 py-0.5 rounded-full bg-ink-panel text-parchment-dim">
                  <.icon
                    name={if note.kind == "custom", do: "hero-pencil-square", else: "hero-bookmark"}
                    class="w-3.5 h-3.5"
                  />
                  {if note.kind == "custom",
                    do: gettext("My note"),
                    else: pgettext("research note", "Suggested")}
                </span>
                <button
                  type="button"
                  phx-click="delete_note"
                  phx-value-id={note.id}
                  data-confirm={gettext("Remove this note?")}
                  class="tap-target text-parchment-dim hover:text-paprika"
                  aria-label={gettext("Remove note")}
                >
                  <.icon name="hero-trash" class="w-4 h-4" />
                </button>
              </div>

              <p class="text-sm text-parchment mt-2 whitespace-pre-line">{note.body}</p>

              <p
                :if={note.quoted_text}
                class="text-xs text-parchment-dim/80 italic mt-1 border-l-2 border-line pl-2"
              >
                “{note.quoted_text}”
              </p>

              <div class="flex flex-wrap items-center gap-3 mt-2 text-xs">
                <.link
                  :if={reader_link(note)}
                  navigate={reader_link(note)}
                  class="inline-flex items-center gap-0.5 text-basil hover:underline"
                >
                  <.icon name="hero-arrow-top-right-on-square" class="w-3 h-3" /> {gettext(
                    "Open paper"
                  )}
                </.link>
                <%!-- Marked with the browser extension: back to the page it was read on. --%>
                <a
                  :if={ResearchNotes.page_url(note)}
                  href={ResearchNotes.page_url(note)}
                  target="_blank"
                  rel="noopener noreferrer"
                  class="inline-flex items-center gap-0.5 text-basil hover:underline"
                >
                  <.icon name="hero-arrow-top-right-on-square" class="w-3 h-3" />
                  {gettext("Open on the page")}
                </a>
              </div>
            </li>
          </ul>
        </section>
      </section>
    </div>
    """
  end

  defp paper_dom_id(condition, study),
    do: "notes-paper-#{(condition && condition.id) || "none"}-#{(study && study.id) || "none"}"

  defp condition_name(nil), do: gettext("Unlinked")
  defp condition_name(condition), do: condition.name

  # Deep-link back to the paper's page (its full text when the licence allows
  # it, else its abstract), at the marked passage when the note has one.
  defp reader_link(%{study_id: sid, paragraph_id: pid}) when is_integer(sid) and is_binary(pid),
    do: ~p"/nutritionist/research/papers/#{sid}" <> "#par-#{pid}"

  defp reader_link(%{study_id: sid}) when is_integer(sid),
    do: ~p"/nutritionist/research/papers/#{sid}"

  defp reader_link(_), do: nil

  defp pubmed_link(%{pmid: pmid}) when is_integer(pmid),
    do: "https://pubmed.ncbi.nlm.nih.gov/#{pmid}/"

  defp pubmed_link(_), do: nil
end
