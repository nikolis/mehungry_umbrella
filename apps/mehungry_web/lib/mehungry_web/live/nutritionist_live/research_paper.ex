defmodule MehungryWeb.NutritionistLive.ResearchPaper do
  @moduledoc """
  The in-app **full-text reader** for one digested study
  (`/nutritionist/research/:condition_id/paper/:study_id`).

  Renders the paper's structured `sections` (the outline the `mehungry_extractor`
  `/analyze` response carries for open-access papers, stored on `StudyFullText`)
  with per-section (`#sec-<section_id>`) and per-paragraph (`#par-<paragraph_id>`)
  anchors, so a results-page section link scrolls straight to the deep-linked
  part. Each paragraph's extracted-claim evidence spans are highlighted inline
  (`<mark>`, tinted by polarity). The browser handles the `#sec-…`/`#par-…`
  fragment scroll on load.

  Offered only for papers that have a stored full-text outline; a study without
  one redirects back to the condition's results page.

  A **floating, independent notes widget** (bottom-right, collapsible) lets the
  nutritionist **Save** the paper's suggested notes and **write their own**: the
  "write your own note" button enters a selection mode (the article gets a text
  cursor via `data-note-mode` + the `NoteSelection` JS hook), the highlighted
  passage becomes the note's sub-text (`quoted_text`), and the nutritionist types
  the title (`body`). Persisted via `Mehungry.Professionals.ResearchNotes`.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Health
  alias Mehungry.Literature
  alias Mehungry.Literature.JournalAuthority
  alias Mehungry.Professionals.ResearchNotes
  alias MehungryWeb.NutritionistLive.ResearchReader, as: Reader

  @hidden_positions ~w(wrong ignore)
  @max_passage_length 2000

  @impl true
  def mount(%{"condition_id" => condition_id, "study_id" => study_id}, _session, socket) do
    condition = condition_id |> Health.get_condition!() |> MehungryWeb.ConditionNames.localize()

    case Literature.full_text_for_reader(study_id) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, gettext("No full text available for this paper."))
         |> push_navigate(to: ~p"/nutritionist/research/#{condition.id}")}

      data ->
        {:ok,
         socket
         |> assign(:page_title, data.study && data.study.title)
         |> assign(:condition, condition)
         |> assign(:study, data.study)
         |> assign(:analysis, data.analysis)
         |> assign(:sections, data.sections)
         |> assign(:full_text, data.full_text)
         |> assign(:spans_by_paragraph, data.spans_by_paragraph)
         |> assign(:claims, visible_claims(data.analysis))
         |> assign(:note_mode, false)
         |> assign(:selection, nil)
         |> assign(:panel_collapsed, false)
         |> refresh_notes()}
    end
  end

  # Reload the nutritionist's save-state + their existing notes for this paper
  # after any note mutation — the single source of truth for the widget.
  defp refresh_notes(socket) do
    %{current_user: user, study: study, condition: condition, sections: sections} = socket.assigns
    my_notes = ResearchNotes.list_for_user_and_study(user.id, study.id)

    socket
    |> assign(:saved_keys, ResearchNotes.saved_claim_keys(user.id, condition.id))
    |> assign(:my_notes, my_notes)
    |> assign(:note_spans_by_paragraph, Reader.note_spans_by_paragraph(my_notes, sections))
  end

  @impl true
  # Save ⇄ unsave a suggested note from the reader's notes widget.
  def handle_event("toggle_save", %{"claim_id" => claim_id}, socket) do
    %{study: study, condition: condition, current_user: user} = socket.assigns

    if MapSet.member?(socket.assigns.saved_keys, {study.id, claim_id}) do
      {:ok, _} = ResearchNotes.delete_suggested(user.id, study.id, claim_id)
    else
      case Enum.find(socket.assigns.claims, &(&1["claim_id"] == claim_id)) do
        nil ->
          :noop

        claim ->
          attrs = ResearchNotes.suggested_attrs_from_claim(condition.id, study.id, claim)
          {:ok, _} = ResearchNotes.save_suggested(user.id, attrs)
      end
    end

    {:noreply, refresh_notes(socket)}
  end

  def handle_event("delete_note", %{"id" => id}, socket) do
    {:ok, _} = ResearchNotes.delete_note(socket.assigns.current_user.id, String.to_integer(id))
    {:noreply, socket |> refresh_notes() |> put_flash(:info, gettext("Note removed."))}
  end

  # Enter "mark a passage" mode: the article gets a selection cursor and the next
  # text selection is captured as the note's sub-text (via the NoteSelection hook).
  def handle_event("start_note", _params, socket) do
    {:noreply, socket |> assign(:note_mode, true) |> assign(:selection, nil)}
  end

  def handle_event("cancel_note", _params, socket) do
    {:noreply, socket |> assign(:note_mode, false) |> assign(:selection, nil)}
  end

  # A passage was highlighted in the article while in note mode.
  def handle_event("select_passage", %{"text" => text} = params, socket) do
    if socket.assigns.note_mode and is_binary(text) and String.trim(text) != "" do
      selection = %{
        text: text |> String.trim() |> String.slice(0, @max_passage_length),
        paragraph_id: params["paragraph_id"],
        section_id: params["section_id"]
      }

      {:noreply, assign(socket, :selection, selection)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("save_custom", %{"title" => title}, socket) do
    %{study: study, condition: condition, current_user: user, selection: selection} =
      socket.assigns

    title = String.trim(title)

    cond do
      title == "" ->
        {:noreply, put_flash(socket, :error, gettext("Give your note a title first."))}

      true ->
        {:ok, _} =
          ResearchNotes.create_custom(user.id, %{
            condition_id: condition.id,
            study_id: study.id,
            body: title,
            quoted_text: selection && selection.text,
            section_id: selection && selection.section_id,
            paragraph_id: selection && selection.paragraph_id
          })

        {:noreply,
         socket
         |> assign(:note_mode, false)
         |> assign(:selection, nil)
         |> refresh_notes()
         |> put_flash(:info, gettext("Note saved to your notes."))}
    end
  end

  def handle_event("toggle_panel", _params, socket) do
    {:noreply, assign(socket, :panel_collapsed, !socket.assigns.panel_collapsed)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-3xl mx-auto">
      <MehungryWeb.NutritionistNav.breadcrumbs
        class="mb-3"
        items={[
          {gettext("Research"), ~p"/nutritionist/research"},
          {@condition.name, ~p"/nutritionist/research/#{@condition.id}"},
          {gettext("Paper"), nil}
        ]}
      />

      <header class="mb-6 pb-4 border-b border-ink-panel2">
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
          <a
            href={Reader.pubmed_url(@study)}
            target="_blank"
            rel="noopener"
            class="px-2 py-0.5 rounded-full bg-ink text-basil hover:underline"
          >
            {gettext("View on PubMed")}
          </a>
        </div>
      </header>

      <Reader.article
        sections={@sections}
        spans_by_paragraph={@spans_by_paragraph}
        note_spans_by_paragraph={@note_spans_by_paragraph}
        note_mode={@note_mode}
      />

      <Reader.attribution full_text={@full_text} />

      <Reader.notes_widget
        panel_collapsed={@panel_collapsed}
        note_mode={@note_mode}
        selection={@selection}
        my_notes={@my_notes}
        claims={@claims}
        saved_keys={@saved_keys}
        study_id={@study.id}
      />
    </div>
    """
  end

  defp visible_claims(%{claims: claims}) when is_list(claims),
    do: Enum.reject(claims, &(&1["position"] in @hidden_positions))

  defp visible_claims(_), do: []
end
