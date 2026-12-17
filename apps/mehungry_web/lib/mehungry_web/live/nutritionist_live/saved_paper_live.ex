defmodule MehungryWeb.NutritionistLive.SavedPaperLive do
  @moduledoc """
  One paper in the nutritionist's research library
  (`/nutritionist/research/papers/:study_id`) — any PubMed paper, found on the
  research page's PubMed tab or opened from a condition's mined research.

  The nutritionist can **save** it (`Professionals.SavedPapers`), tag it with
  **conditions** (so it shows on the file of a client who has one) and keep
  **notes** on it (`Professionals.ResearchNotes`, owner-only).

  The licence decides what we keep (`Literature.paper_access/1`):

    * reuse allowed (CC0 / CC BY / CC BY-SA, confirmed by Europe PMC) — saving
      the paper fetches its **full text** into the reader
      (`Literature.ensure_full_text/1`), where highlighting a passage makes a note;
    * anything else — only the PubMed record (title, authors, journal, abstract)
      and the links; no full text is fetched or stored.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Health
  alias Mehungry.Literature
  alias Mehungry.Literature.JournalAuthority
  alias Mehungry.Professionals.{ResearchNotes, SavedPapers}
  alias MehungryWeb.NutritionistLive.ResearchReader, as: Reader

  @max_passage_length ResearchNotes.max_passage_length()

  @impl true
  def mount(%{"study_id" => study_id}, _session, socket) do
    case Integer.parse(study_id) do
      {id, ""} -> mount_study(Literature.get_study(id), socket)
      _ -> mount_study(nil, socket)
    end
  end

  defp mount_study(nil, socket) do
    {:ok,
     socket
     |> put_flash(:error, gettext("That paper could not be found."))
     |> push_navigate(to: ~p"/nutritionist/research")}
  end

  defp mount_study(study, socket) do
    user = socket.assigns.current_user

    socket =
      socket
      |> assign(:page_title, Reader.title(study))
      |> assign(:study, study)
      |> assign(
        :extension_hint,
        MehungryWeb.NutritionistLive.ResearchFormatting.extension_hint?(user)
      )
      |> assign_saved(SavedPapers.get(user.id, study.id))
      # nil while the licence is being checked.
      |> assign(:access, nil)
      # :idle | :loading | :failed — fetching the full text from Europe PMC.
      |> assign(:full_text_state, :idle)
      |> assign(:full_text, nil)
      |> assign(:sections, [])
      |> assign(:spans_by_paragraph, %{})
      |> assign(:note_mode, false)
      |> assign(:selection, nil)
      |> assign(:panel_collapsed, false)
      |> assign(:all_conditions, all_conditions())
      |> assign(:condition_query, "")
      |> refresh_notes()

    socket =
      if connected?(socket),
        do: start_async(socket, :access, fn -> Literature.paper_access(study) end),
        else: socket

    {:ok, socket}
  end

  # ── Licence + full text ─────────────────────────────────────────────────────

  @impl true
  def handle_async(:access, {:ok, access}, socket) do
    socket = assign(socket, :access, access)

    cond do
      access.full_text? -> {:noreply, load_reader(socket)}
      access.allowed? and socket.assigns.saved -> {:noreply, fetch_full_text(socket)}
      true -> {:noreply, socket}
    end
  end

  def handle_async(:access, {:exit, _reason}, socket) do
    {:noreply,
     assign(socket, :access, %{
       license: "unknown",
       allowed?: false,
       full_text?: false,
       pmcid: nil,
       checked?: false
     })}
  end

  def handle_async(:full_text, {:ok, {:ok, _full_text}}, socket) do
    {:noreply, socket |> load_reader() |> assign(:full_text_state, :idle)}
  end

  def handle_async(:full_text, {:ok, {:not_allowed, license}}, socket) do
    access = Map.merge(socket.assigns.access || %{}, %{license: license, allowed?: false})
    {:noreply, assign(socket, access: access, full_text_state: :idle)}
  end

  def handle_async(:full_text, _failed, socket) do
    {:noreply, assign(socket, :full_text_state, :failed)}
  end

  defp fetch_full_text(socket) do
    study = socket.assigns.study

    socket
    |> assign(:full_text_state, :loading)
    |> start_async(:full_text, fn -> Literature.ensure_full_text(study) end)
  end

  defp load_reader(socket) do
    case Literature.full_text_for_reader(socket.assigns.study.id) do
      nil ->
        socket

      data ->
        access = Map.merge(socket.assigns.access || %{}, %{full_text?: true, allowed?: true})

        socket
        |> assign(:access, access)
        |> assign(:full_text, data.full_text)
        |> assign(:sections, data.sections)
        |> assign(:spans_by_paragraph, data.spans_by_paragraph)
        |> refresh_notes()
    end
  end

  # ── Events ──────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("toggle_saved", _params, socket) do
    %{current_user: user, study: study} = socket.assigns

    if socket.assigns.saved do
      {:ok, _} = SavedPapers.unsave(user.id, study.id)

      {:noreply,
       socket
       |> assign_saved(nil)
       |> put_flash(:info, gettext("Removed from your saved papers. Your notes on it stay."))}
    else
      # No toast: the button turns to "Saved", and a toast in the bottom-right
      # corner covered the notes panel just when you'd start a note
      # (found by the workspace tutorials, 2026-12-12).
      {:noreply, save_paper(socket)}
    end
  end

  def handle_event("retry_full_text", _params, socket), do: {:noreply, fetch_full_text(socket)}

  def handle_event("retry_access", _params, socket) do
    study = socket.assigns.study

    {:noreply,
     socket
     |> assign(:access, nil)
     |> start_async(:access, fn -> Literature.paper_access(study) end)}
  end

  def handle_event("condition_search", %{"q" => q}, socket),
    do: {:noreply, assign(socket, :condition_query, String.slice(q, 0, 80))}

  def handle_event("add_condition", %{"condition_id" => id}, socket) do
    ids = tagged_ids(socket.assigns.saved) ++ [id]
    {:noreply, set_conditions(socket, ids)}
  end

  def handle_event("remove_condition", %{"condition_id" => id}, socket) do
    ids = Enum.reject(tagged_ids(socket.assigns.saved), &(to_string(&1) == to_string(id)))
    {:noreply, set_conditions(socket, ids)}
  end

  def handle_event("toggle_panel", _params, socket),
    do: {:noreply, assign(socket, :panel_collapsed, !socket.assigns.panel_collapsed)}

  def handle_event("start_note", _params, socket),
    do: {:noreply, socket |> assign(:note_mode, true) |> assign(:selection, nil)}

  def handle_event("cancel_note", _params, socket),
    do: {:noreply, socket |> assign(:note_mode, false) |> assign(:selection, nil)}

  # A passage was highlighted in the full text (or the abstract) while in note mode.
  def handle_event("select_passage", %{"text" => text} = params, socket) do
    if socket.assigns.note_mode and is_binary(text) and String.trim(text) != "" do
      # In the abstract (no full text held) only the passage is kept: it is found
      # again by its words, in the abstract now and in the full text if we get it.
      in_full_text = socket.assigns.sections != []

      selection = %{
        text: text |> String.trim() |> String.slice(0, @max_passage_length),
        paragraph_id: if(in_full_text, do: params["paragraph_id"]),
        section_id: if(in_full_text, do: params["section_id"])
      }

      {:noreply, assign(socket, :selection, selection)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("save_custom", %{"title" => body}, socket) do
    %{study: study, current_user: user, selection: selection} = socket.assigns

    # The shared write path (also the browser extension's): caps the text, files
    # the note under the paper's single condition and saves the paper.
    case ResearchNotes.create_paper_note(user.id, study.id, %{
           body: body,
           quoted_text: selection && selection.text,
           section_id: selection && selection.section_id,
           paragraph_id: selection && selection.paragraph_id
         }) do
      {:ok, _note} ->
        # Writing a note keeps the paper: show it saved (and get its full text).
        socket = if socket.assigns.saved, do: socket, else: save_paper(socket)

        {:noreply,
         socket
         |> assign(:note_mode, false)
         |> assign(:selection, nil)
         |> refresh_notes()
         |> put_flash(:info, gettext("Note saved."))}

      {:error, :blank} ->
        {:noreply, put_flash(socket, :error, gettext("Write something in your note first."))}
    end
  end

  def handle_event("delete_note", %{"id" => id}, socket) do
    if note = ResearchNotes.get_note(socket.assigns.current_user.id, id) do
      {:ok, _} = ResearchNotes.delete_note(note.user_id, note.id)
    end

    {:noreply, refresh_notes(socket)}
  end

  defp save_paper(socket) do
    %{current_user: user, study: study, access: access} = socket.assigns
    {:ok, saved} = SavedPapers.save(user.id, study.id)
    socket = assign_saved(socket, SavedPapers.get(user.id, saved.study_id))

    # The licence allows reuse → keep the full text now.
    if full_text_due?(access), do: fetch_full_text(socket), else: socket
  end

  defp set_conditions(socket, ids) do
    %{current_user: user, study: study} = socket.assigns
    had_saved = socket.assigns.saved

    case SavedPapers.set_conditions(user.id, study.id, ids) do
      {:ok, saved} ->
        socket = assign_saved(socket, saved)
        socket = assign(socket, :condition_query, "")

        # Tagging an unsaved paper saved it — fetch the full text like Save does.
        if is_nil(had_saved) and full_text_due?(socket.assigns.access),
          do: fetch_full_text(socket),
          else: socket

      _ ->
        put_flash(socket, :error, gettext("The conditions could not be saved."))
    end
  end

  # The licence allows reuse but the full text isn't stored yet.
  defp full_text_due?(%{allowed?: true, full_text?: false}), do: true
  defp full_text_due?(_access), do: false

  defp allowed?(%{allowed?: true}), do: true
  defp allowed?(_access), do: false

  defp tagged_ids(nil), do: []
  defp tagged_ids(saved), do: Enum.map(saved.conditions, & &1.id)

  defp refresh_notes(socket) do
    %{current_user: user, study: study, sections: sections} = socket.assigns
    # A passage marked on an outside page (browser extension) is found again in
    # our full text, when we hold it, so it is highlighted and linked here too.
    notes =
      user.id
      |> ResearchNotes.list_for_user_and_study(study.id)
      |> Reader.place_notes(sections)
      |> then(&if(sections == [], do: Reader.place_in_abstract(&1, study.abstract), else: &1))

    socket
    |> assign(:my_notes, notes)
    |> assign(:note_spans_by_paragraph, Reader.note_spans_by_paragraph(notes, sections))
  end

  defp all_conditions do
    Health.list_client_conditions_options()
    |> MehungryWeb.ConditionNames.localize()
    |> Health.ClinicalConditions.for_picker()
  end

  # ── Render ─────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:condition_matches, condition_matches(assigns))

    ~H"""
    <div class="max-w-3xl mx-auto pb-24">
      <MehungryWeb.NutritionistNav.breadcrumbs
        class="mb-3"
        items={[
          {gettext("Research"), ~p"/nutritionist/research"},
          {gettext("Saved papers"), ~p"/nutritionist/research/papers"},
          {gettext("Paper"), nil}
        ]}
      />

      <header class="mb-5 pb-4 border-b border-ink-panel2">
        <h1 class="text-2xl font-display font-bold text-parchment">{Reader.title(@study)}</h1>

        <p :if={Reader.authors_line(@study)} class="text-sm text-parchment-dim mt-1">
          {Reader.authors_line(@study)}
        </p>

        <div class="flex flex-wrap items-center gap-1.5 mt-2 text-xs">
          <span
            :if={JournalAuthority.label(@study)}
            class="px-2 py-0.5 rounded-full bg-basil/15 text-basil font-medium"
          >
            {JournalAuthority.label(@study)}
          </span>
          <span
            :if={Reader.journal(@study)}
            class="px-2 py-0.5 rounded-full bg-ink text-parchment-dim"
          >
            {Reader.journal(@study)}
          </span>
          <span
            :if={@study.publication_date}
            class="px-2 py-0.5 rounded-full bg-ink text-parchment-dim"
          >
            {@study.publication_date}
          </span>
          <a
            href={Reader.pubmed_url(@study)}
            target="_blank"
            rel="noopener"
            class="px-2 py-0.5 rounded-full bg-ink text-basil hover:underline"
          >
            PMID {@study.pmid} ↗
          </a>
          <a
            :if={@access && @access.pmcid}
            href={"https://pmc.ncbi.nlm.nih.gov/articles/#{@access.pmcid}/"}
            target="_blank"
            rel="noopener"
            class="px-2 py-0.5 rounded-full bg-ink text-basil hover:underline"
          >
            {@access.pmcid} ↗
          </a>
          <a
            :if={@study.doi}
            href={"https://doi.org/#{@study.doi}"}
            target="_blank"
            rel="noopener"
            class="px-2 py-0.5 rounded-full bg-ink text-basil hover:underline"
          >
            DOI ↗
          </a>
        </div>

        <MehungryWeb.NutritionistLive.ResearchFormatting.extension_hint
          show={@extension_hint}
          class="mt-3"
        />

        <div class="flex flex-wrap items-center gap-3 mt-4">
          <button
            id="toggle-saved"
            type="button"
            phx-click="toggle_saved"
            aria-pressed={to_string(!is_nil(@saved))}
            class={[
              "inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-sm font-medium transition",
              if(@saved,
                do: "bg-basil/15 text-basil hover:bg-basil/25",
                else: "bg-basil text-ink hover:bg-basil/90"
              )
            ]}
          >
            <.icon
              name={if @saved, do: "hero-bookmark-solid", else: "hero-bookmark"}
              class="w-4 h-4"
            />
            {if @saved, do: gettext("Saved"), else: gettext("Save paper")}
          </button>
          <.licence_badge access={@access} />
        </div>
      </header>

      <.condition_tags
        tagged={@tagged}
        matches={@condition_matches}
        query={@condition_query}
      />

      <%!-- Full text: only for a licence that allows reuse, once saved. --%>
      <div :if={@sections != []}>
        <Reader.article
          sections={@sections}
          spans_by_paragraph={@spans_by_paragraph}
          note_spans_by_paragraph={@note_spans_by_paragraph}
          note_mode={@note_mode}
        />
        <Reader.attribution full_text={@full_text} />
      </div>

      <div :if={@sections == []} id="paper-abstract">
        <p
          :if={@full_text_state == :loading}
          class="mb-4 text-sm text-parchment-dim flex items-center gap-2"
        >
          <.icon name="hero-arrow-path" class="w-4 h-4 animate-spin motion-reduce:animate-none" />
          {gettext("Getting the full text from Europe PMC…")}
        </p>
        <p
          :if={@full_text_state == :failed}
          class="mb-4 text-sm text-status-crit flex flex-wrap items-center gap-2"
        >
          {gettext("The full text could not be fetched.")}
          <button type="button" phx-click="retry_full_text" class="text-basil hover:underline">
            {gettext("Try again")}
          </button>
        </p>
        <p
          :if={allowed?(@access) and is_nil(@saved) and @full_text_state == :idle}
          class="mb-4 text-sm text-parchment-dim"
        >
          {gettext(
            "Its licence lets us keep the full text: save the paper to read it here and mark passages in it."
          )}
        </p>

        <h2 class="text-base font-semibold text-parchment mb-2">{gettext("Abstract")}</h2>
        <Reader.abstract
          :if={@study.abstract}
          text={@study.abstract}
          notes={@my_notes}
          note_mode={@note_mode}
        />
        <p :if={is_nil(@study.abstract)} class="text-sm text-parchment-dim italic">
          {gettext("PubMed has no abstract for this paper.")}
        </p>
        <p :if={@study.abstract} class="mt-3 text-xs text-parchment-dim/80">
          {gettext("Abstract from PubMed. Read the paper itself at the links above.")}
        </p>
      </div>

      <Reader.notes_widget
        panel_collapsed={@panel_collapsed}
        note_mode={@note_mode}
        selection={@selection}
        my_notes={@my_notes}
        can_select={@sections != [] or is_binary(@study.abstract)}
      />
    </div>
    """
  end

  attr(:access, :map, default: nil)

  defp licence_badge(assigns) do
    ~H"""
    <span
      :if={is_nil(@access)}
      id="licence-badge"
      class="text-xs text-parchment-dim inline-flex items-center gap-1"
    >
      <.icon name="hero-arrow-path" class="w-3.5 h-3.5 animate-spin motion-reduce:animate-none" />
      {gettext("Checking the licence…")}
    </span>
    <span
      :if={allowed?(@access)}
      id="licence-badge"
      class="text-xs text-status-ok inline-flex items-center gap-1"
    >
      <.icon name="hero-lock-open" class="w-3.5 h-3.5" />
      {gettext("Open licence (%{licence}): we keep the full text",
        licence: MehungryWeb.ResearchLabels.licence(@access.license)
      )}
    </span>
    <span
      :if={@access != nil and not allowed?(@access) and @access.checked?}
      id="licence-badge"
      class="text-xs text-parchment-dim inline-flex items-center gap-1"
    >
      <.icon name="hero-link" class="w-3.5 h-3.5" />
      {gettext("%{licence}: we keep the link, the abstract and your notes, not the full text",
        licence: MehungryWeb.ResearchLabels.licence(@access.license)
      )}
    </span>
    <span
      :if={@access != nil and not allowed?(@access) and not @access.checked?}
      id="licence-badge"
      class="text-xs text-parchment-dim inline-flex items-center gap-1"
    >
      {gettext("The licence could not be checked, so only the link is kept for now.")}
      <button type="button" phx-click="retry_access" class="text-basil hover:underline">
        {gettext("Check again")}
      </button>
    </span>
    """
  end

  attr(:tagged, :list, required: true)
  attr(:matches, :list, required: true)
  attr(:query, :string, required: true)

  defp condition_tags(assigns) do
    ~H"""
    <section id="paper-conditions" class="mb-6">
      <h2 class="text-xs font-semibold uppercase tracking-wide text-parchment-dim mb-2">
        {gettext("Conditions")}
      </h2>
      <p class="text-xs text-parchment-dim mb-2">
        {gettext(
          "Tag the conditions this paper is about. It then shows on the file of every client with one of them."
        )}
      </p>

      <div class="flex flex-wrap items-center gap-2">
        <span
          :for={condition <- @tagged}
          class="inline-flex items-center gap-2 pl-3 pr-2 py-1 rounded-full bg-ink-panel2 text-parchment text-xs"
        >
          {condition.name}
          <button
            type="button"
            phx-click="remove_condition"
            phx-value-condition_id={condition.id}
            aria-label={gettext("Remove %{name}", name: condition.name)}
            class="hover:text-parchment tap-target"
          >
            <.icon name="hero-x-mark" class="w-3 h-3" />
          </button>
        </span>
      </div>

      <form
        id="paper-condition-search"
        phx-change="condition_search"
        phx-submit="condition_search"
        class="max-w-sm mt-2"
      >
        <label for="paper-condition-q" class="sr-only">{gettext("Add a condition")}</label>
        <input
          id="paper-condition-q"
          type="search"
          name="q"
          value={@query}
          phx-debounce="150"
          autocomplete="off"
          placeholder={gettext("Add a condition — e.g. diabetes, PCOS, E11")}
          class="w-full bg-ink border border-ink-panel2 rounded-lg px-3 py-1.5 text-parchment text-sm"
        />
      </form>
      <ul id="paper-condition-matches" class="mt-2 flex flex-wrap gap-1.5">
        <li :for={condition <- @matches}>
          <button
            type="button"
            phx-click="add_condition"
            phx-value-condition_id={condition.id}
            class="inline-flex items-center gap-1 px-2.5 py-1 rounded-full border border-ink-panel2 text-parchment text-xs hover:border-parchment-dim"
          >
            <.icon name="hero-plus" class="w-3 h-3" /> {condition.name}
          </button>
        </li>
      </ul>
      <p :if={@query != "" and @matches == []} class="mt-1 text-xs text-parchment-dim">
        {gettext("No condition matches “%{query}”.", query: @query)}
      </p>
    </section>
    """
  end

  defp condition_matches(assigns) do
    tagged = MapSet.new(tagged_ids(assigns.saved))

    assigns.all_conditions
    |> Enum.reject(&MapSet.member?(tagged, &1.id))
    |> Health.ClinicalConditions.search(assigns.condition_query)
  end

  # The saved row and its condition tags named in the workspace language
  # (localizing reads translations, so it happens here, not in render).
  defp assign_saved(socket, nil), do: assign(socket, saved: nil, tagged: [])

  defp assign_saved(socket, saved),
    do:
      assign(socket,
        saved: saved,
        tagged: MehungryWeb.ConditionNames.localize(saved.conditions)
      )
end
