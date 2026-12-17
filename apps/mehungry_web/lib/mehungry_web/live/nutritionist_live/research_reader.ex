defmodule MehungryWeb.NutritionistLive.ResearchReader do
  @moduledoc """
  The pieces of the nutritionist **full-text reader** shared by the condition
  reader (`ResearchPaper`) and the research-library paper page (`SavedPaperLive`):

    * `article/1` — the paper's sections with `#sec-…` / `#par-…` anchors, claim
      spans and the nutritionist's own note spans highlighted inline, and the
      `NoteSelection` hook for "mark a passage";
    * `attribution/1` — the licence credit a reusable full text requires;
    * `notes_widget/1` — the floating notes panel (write a note against a
      highlighted passage, list and delete your notes, optionally the paper's
      suggested notes);
    * `note_spans_by_paragraph/2` — where each note's quoted passage sits.

  The LiveViews using `notes_widget/1` handle the events `toggle_panel`,
  `start_note`, `cancel_note`, `select_passage`, `save_custom` (`title`),
  `delete_note` (`id`) and, when claims are shown, `toggle_save` (`claim_id`).
  """
  use MehungryWeb, :html

  alias Mehungry.Literature.License

  # ── Article ────────────────────────────────────────────────────────────────

  attr(:sections, :list, required: true)
  attr(:spans_by_paragraph, :map, default: %{})
  attr(:note_spans_by_paragraph, :map, default: %{})
  attr(:note_mode, :boolean, default: false)

  def article(assigns) do
    ~H"""
    <article
      id="reader-article"
      phx-hook="NoteSelection"
      data-note-mode={to_string(@note_mode)}
      class={[
        "space-y-6 transition-all",
        @note_mode &&
          "cursor-text [&_*]:cursor-text ring-2 ring-basil/30 rounded-lg -mx-2 px-2 py-1"
      ]}
    >
      <section
        :for={section <- @sections}
        id={"sec-" <> section["section_id"]}
        class={["scroll-mt-20", subsection_indent(section)]}
      >
        <h2 class={[
          "flex items-baseline gap-2 mb-2 scroll-mt-20",
          if(subsection?(section),
            do: "text-sm font-medium text-parchment-dim",
            else: "text-base font-semibold text-parchment"
          )
        ]}>
          <span :if={section_number(section)} class="shrink-0 tabular-nums text-basil">
            {section_number(section)}
          </span>
          <span>{section_label(section)}</span>
        </h2>

        <p
          :for={paragraph <- section["paragraphs"] || []}
          id={"par-" <> paragraph["paragraph_id"]}
          class="text-sm text-parchment-dim leading-relaxed mb-3 scroll-mt-20"
        >
          <%= for segment <- segments(paragraph, @spans_by_paragraph, @note_spans_by_paragraph) do %>
            <mark
              :if={elem(segment, 0) == :mark}
              class={["rounded px-0.5 text-parchment", elem(segment, 2)]}
            >{elem(segment, 1)}</mark><span :if={elem(segment, 0) == :text}>{elem(segment, 1)}</span>
          <% end %>
        </p>
      </section>
    </article>
    """
  end

  # ── Attribution ────────────────────────────────────────────────────────────

  attr(:full_text, :any, required: true)

  @doc """
  Required reuse attribution: the verbatim full text is only shown for a
  commercially-reusable licence (CC0/CC BY/CC BY-SA); credit the source.
  """
  def attribution(assigns) do
    ~H"""
    <footer
      :if={@full_text}
      class="mt-6 pt-4 border-t border-parchment/10 text-xs text-parchment-dim leading-relaxed"
    >
      {gettext("Full text from PubMed Central")}<span :if={@full_text.pmcid}>
          ({@full_text.pmcid})</span>. © {gettext(
        "the authors"
      )} ·
      <a
        :if={License.deed_url(@full_text.license, @full_text.license_url)}
        href={License.deed_url(@full_text.license, @full_text.license_url)}
        target="_blank"
        rel="noopener license"
        class="text-basil hover:underline"
      >
        {MehungryWeb.ResearchLabels.licence(@full_text.license)}
      </a>
      <span :if={is_nil(License.deed_url(@full_text.license, @full_text.license_url))}>
        {MehungryWeb.ResearchLabels.licence(@full_text.license)}
      </span>. {gettext(
        "Reproduced under licence; retrieved via Europe PMC."
      )}
    </footer>
    """
  end

  # ── Notes widget ───────────────────────────────────────────────────────────

  attr(:panel_collapsed, :boolean, required: true)
  attr(:note_mode, :boolean, required: true)
  attr(:selection, :map, default: nil)
  attr(:my_notes, :list, required: true)
  attr(:claims, :list, default: [])
  attr(:saved_keys, :any, default: MapSet.new())
  attr(:study_id, :integer, default: nil)
  # false when there is no full text to mark a passage in.
  attr(:can_select, :boolean, default: true)

  def notes_widget(assigns) do
    ~H"""
    <div class="fixed bottom-4 right-4 z-40 w-80 max-w-[calc(100vw-2rem)]">
      <button
        :if={@panel_collapsed}
        type="button"
        phx-click="toggle_panel"
        class="ml-auto flex items-center gap-1.5 px-3 py-2 rounded-full bg-ink-panel2 border border-ink-panel2 text-sm text-parchment shadow-lg hover:border-basil/40"
      >
        <.icon name="hero-bookmark" class="w-4 h-4" /> {gettext("Notes")}
        <span :if={@claims != []} class="text-xs text-parchment-dim">({length(@claims)})</span>
        <span :if={@claims == [] and @my_notes != []} class="text-xs text-parchment-dim">
          ({length(@my_notes)})
        </span>
      </button>

      <div
        :if={not @panel_collapsed}
        id="reader-notes-panel"
        class="rounded-xl bg-ink-panel border border-ink-panel2 shadow-xl overflow-hidden flex flex-col max-h-[70vh]"
      >
        <div class="flex items-center justify-between px-3 py-2 border-b border-ink-panel2">
          <span class="text-xs font-semibold uppercase tracking-wide text-parchment-dim">
            {gettext("Notes")}
          </span>
          <div class="flex items-center gap-2.5">
            <.link
              navigate={~p"/nutritionist/research/notes"}
              class="text-parchment-dim hover:text-parchment"
              title={gettext("My notes")}
            >
              <.icon name="hero-bookmark" class="w-4 h-4" />
            </.link>
            <button
              type="button"
              phx-click="toggle_panel"
              class="text-parchment-dim hover:text-parchment"
              aria-label={gettext("Collapse notes")}
            >
              <.icon name="hero-chevron-down" class="w-4 h-4" />
            </button>
          </div>
        </div>

        <div class="overflow-auto p-3 space-y-3">
          <button
            :if={not @note_mode}
            type="button"
            phx-click="start_note"
            class="inline-flex items-center gap-1 text-xs text-basil hover:underline"
          >
            <.icon name="hero-pencil-square" class="w-3.5 h-3.5" /> {gettext("Write your own note")}
          </button>

          <div :if={@note_mode} class="rounded-lg border border-basil/40 bg-ink p-2.5">
            <p
              :if={@can_select and is_nil(@selection)}
              class="text-xs text-parchment-dim flex items-start gap-1"
            >
              <.icon name="hero-cursor-arrow-rays" class="w-3.5 h-3.5 shrink-0 mt-0.5" />
              {gettext("Select a passage in the text to quote it, then add a title.")}
            </p>
            <p
              :if={@selection}
              class="text-xs text-parchment-dim/80 italic border-l-2 border-basil/40 pl-2"
            >
              “{@selection.text}”
            </p>

            <form id="reader-note-form" phx-submit="save_custom" class="mt-2">
              <input
                :if={@can_select}
                type="text"
                name="title"
                autocomplete="off"
                aria-label={gettext("Note title")}
                placeholder={gettext("Note title…")}
                class="w-full rounded-md border border-ink-panel2 bg-ink-panel text-parchment text-xs px-2.5 py-1.5 focus:outline-none focus:ring-1 focus:ring-basil/50"
              />
              <textarea
                :if={not @can_select}
                name="title"
                rows="4"
                aria-label={gettext("Your note")}
                placeholder={gettext("Your note…")}
                class="w-full rounded-md border border-ink-panel2 bg-ink-panel text-parchment text-xs px-2.5 py-1.5 focus:outline-none focus:ring-1 focus:ring-basil/50"
              ></textarea>
              <div class="flex items-center gap-2 mt-1.5">
                <button
                  type="submit"
                  class="px-2.5 py-1 rounded-md bg-basil/15 text-basil text-xs hover:bg-basil/25"
                >
                  {gettext("Save note")}
                </button>
                <button
                  type="button"
                  phx-click="cancel_note"
                  class="text-xs text-parchment-dim hover:text-parchment"
                >
                  {gettext("Cancel")}
                </button>
              </div>
            </form>
          </div>

          <div :if={@my_notes != []} class="border-t border-ink-panel2 pt-3">
            <p class="text-xs font-medium text-parchment-dim mb-2">
              {gettext("Your notes (%{count})", count: length(@my_notes))}
            </p>
            <ul class="space-y-2.5">
              <li
                :for={note <- @my_notes}
                id={"reader-note-#{note.id}"}
                class="text-xs border-l-2 border-basil/40 pl-2 flex items-start justify-between gap-2"
              >
                <div>
                  <a
                    :if={note_anchor(note)}
                    href={note_anchor(note)}
                    class="text-parchment hover:text-accent-400 hover:underline"
                  >
                    {note.body}
                  </a>
                  <p :if={is_nil(note_anchor(note))} class="text-parchment whitespace-pre-line">
                    {note.body}
                  </p>
                  <p :if={note.quoted_text} class="text-parchment-dim/80 italic mt-0.5">
                    “{note.quoted_text}”
                  </p>
                  <%!-- Marked with the browser extension: back to that page. --%>
                  <a
                    :if={Mehungry.Professionals.ResearchNotes.page_url(note)}
                    href={Mehungry.Professionals.ResearchNotes.page_url(note)}
                    target="_blank"
                    rel="noopener noreferrer"
                    class="inline-flex items-center gap-0.5 mt-0.5 text-basil hover:underline"
                  >
                    <.icon name="hero-arrow-top-right-on-square" class="w-3 h-3" />
                    {gettext("Open on the page")}
                  </a>
                </div>
                <button
                  type="button"
                  phx-click="delete_note"
                  phx-value-id={note.id}
                  data-confirm={gettext("Remove this note?")}
                  class="shrink-0 text-parchment-dim hover:text-paprika tap-target"
                  aria-label={gettext("Remove note")}
                >
                  <.icon name="hero-trash" class="w-3.5 h-3.5" />
                </button>
              </li>
            </ul>
          </div>

          <details :if={@claims != []} class="border-t border-ink-panel2 pt-3 group/suggested">
            <summary class="list-none [&::-webkit-details-marker]:hidden inline-flex items-center gap-1 cursor-pointer select-none text-xs font-medium text-parchment-dim hover:text-parchment">
              <.icon
                name="hero-chevron-right"
                class="w-3 h-3 transition-transform group-open/suggested:rotate-90"
              />
              {gettext("Suggested notes (%{count})", count: length(@claims))}
            </summary>
            <ul class="space-y-2.5 mt-2">
              <li :for={claim <- @claims} class="text-xs">
                <a
                  :if={claim_anchor(claim)}
                  href={claim_anchor(claim)}
                  class="block text-parchment hover:text-basil"
                >
                  <.claim_prose claim={claim} />
                </a>
                <div :if={is_nil(claim_anchor(claim))} class="text-parchment">
                  <.claim_prose claim={claim} />
                </div>
                <% saved = MapSet.member?(@saved_keys, {@study_id, claim["claim_id"]}) %>
                <button
                  type="button"
                  phx-click="toggle_save"
                  phx-value-claim_id={claim["claim_id"]}
                  aria-pressed={to_string(saved)}
                  class={[
                    "inline-flex items-center gap-0.5 mt-0.5",
                    if(saved, do: "text-basil", else: "text-parchment-dim hover:text-parchment")
                  ]}
                >
                  <.icon
                    name={if saved, do: "hero-bookmark-solid", else: "hero-bookmark"}
                    class="w-3 h-3"
                  />
                  {if saved, do: gettext("Saved"), else: gettext("Save")}
                </button>
              </li>
            </ul>
          </details>
        </div>
      </div>
    </div>
    """
  end

  defp claim_prose(assigns) do
    ~H"""
    <span class="font-medium">{endpoint(@claim, "subject")}</span>
    <span class="text-parchment-dim"> — {@claim["predicate"]} — </span>
    <span class="font-medium">{endpoint(@claim, "object")}</span>
    """
  end

  defp endpoint(claim, side),
    do: claim["#{side}_label"] || claim["#{side}_name"] || claim["#{side}_text"]

  # Same-page scroll anchor to the claim's first evidence paragraph (the inline
  # <mark> highlight lives there); nil when the claim carries no paragraph.
  defp claim_anchor(%{"evidence" => [%{"paragraph_id" => pid} | _]}) when is_binary(pid),
    do: "#par-#{pid}"

  defp claim_anchor(_), do: nil

  # Same-page scroll anchor to the paragraph a note marked; nil for notes with
  # no captured paragraph.
  defp note_anchor(%{paragraph_id: pid}) when is_binary(pid), do: "#par-#{pid}"
  defp note_anchor(_), do: nil

  # ── Highlighting ───────────────────────────────────────────────────────────

  # A paragraph's text split into an ordered list of segments:
  #   {:text, string} | {:mark, string, css_class}
  # from the paragraph-relative claim spans (polarity-tinted) unioned with the
  # nutritionist's own note spans (accent-tinted). Overlaps merged, out-of-range
  # dropped. Offsets are codepoint-based; we slice the text directly.
  defp segments(paragraph, spans_by_paragraph, note_spans_by_paragraph) do
    text = paragraph["text"] || ""
    len = String.length(text)
    pid = paragraph["paragraph_id"]

    claim_spans =
      spans_by_paragraph
      |> Map.get(pid, [])
      |> Enum.map(&{clamp(&1.start, len), clamp(&1.end, len), mark_class(&1.polarity)})

    note_spans =
      note_spans_by_paragraph
      |> Map.get(pid, [])
      |> Enum.map(fn {s, e} -> {clamp(s, len), clamp(e, len), note_mark_class()} end)

    (claim_spans ++ note_spans)
    |> Enum.reject(fn {s, e, _} -> e <= s end)
    |> merge_spans()
    |> then(&build_segments(text, &1, 0, len, []))
  end

  defp clamp(n, len) when is_integer(n), do: n |> max(0) |> min(len)
  defp clamp(_, _), do: 0

  # Coalesce overlapping/adjacent spans (keep the earlier span's class).
  defp merge_spans(spans) do
    spans
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.reduce([], fn
      span, [] ->
        [span]

      {s, e, _class}, [{ps, pe, pclass} | rest] when s <= pe ->
        [{ps, max(pe, e), pclass} | rest]

      span, acc ->
        [span | acc]
    end)
    |> Enum.reverse()
  end

  defp build_segments(text, [], cursor, len, acc) do
    acc = if cursor < len, do: [{:text, slice(text, cursor, len)} | acc], else: acc
    Enum.reverse(acc)
  end

  defp build_segments(text, [{s, e, class} | rest], cursor, len, acc) do
    acc = if s > cursor, do: [{:text, slice(text, cursor, s)} | acc], else: acc
    acc = [{:mark, slice(text, s, e), class} | acc]
    build_segments(text, rest, e, len, acc)
  end

  defp slice(text, start, stop), do: String.slice(text, start, stop - start)

  defp mark_class("negative"), do: "bg-paprika/30"
  defp mark_class(_), do: "bg-basil/30"

  # The nutritionist's own note highlights — a distinct accent tint so they read
  # apart from the polarity-coloured claim spans.
  defp note_mark_class, do: "bg-accent-400/30"

  @doc """
  `paragraph_id => [{start, end}]` codepoint spans for the custom notes that
  marked a passage of this paper, by re-locating each stored quote in its
  paragraph (whitespace-tolerant — the quote was whitespace-collapsed at save
  time, the paragraph text keeps its original spacing).
  """
  def note_spans_by_paragraph(notes, sections) do
    texts = paragraph_texts(sections)

    notes
    |> Enum.filter(&((&1.kind == "custom" and &1.paragraph_id) && &1.quoted_text))
    |> Enum.reduce(%{}, fn note, acc ->
      with text when is_binary(text) <- Map.get(texts, note.paragraph_id),
           {s, e} <- locate(text, note.quoted_text) do
        Map.update(acc, note.paragraph_id, [{s, e}], &[{s, e} | &1])
      else
        _ -> acc
      end
    end)
  end

  @doc """
  Give each note whose passage was marked somewhere else (the browser extension,
  on PubMed or the journal's page — a quote, but no paragraph of ours) the
  paragraph of this full text that holds the quote, when one does. Only the
  structs in memory change, so the reader highlights the passage and the note
  links to it like a note marked here. Nothing is stored.
  """
  @abstract_paragraph "abstract"

  attr(:text, :string, required: true)
  attr(:notes, :list, default: [])
  attr(:note_mode, :boolean, default: false)

  @doc """
  A paper's abstract, markable like the full text: in note mode a selected
  passage becomes the note's quote (the `NoteSelection` hook), and the passages
  of the nutritionist's notes are highlighted — wherever they were marked (here,
  or on PubMed with the browser extension).
  """
  def abstract(assigns) do
    spans =
      for %{kind: "custom", quoted_text: quote} when is_binary(quote) <- assigns.notes,
          span = locate(assigns.text, quote),
          do: span

    paragraph = %{"paragraph_id" => @abstract_paragraph, "text" => assigns.text}

    assigns =
      assign(assigns, :segments, segments(paragraph, %{}, %{@abstract_paragraph => spans}))

    ~H"""
    <div
      id="reader-abstract"
      phx-hook="NoteSelection"
      data-note-mode={to_string(@note_mode)}
      class={[
        "transition-all",
        @note_mode &&
          "cursor-text [&_*]:cursor-text ring-2 ring-basil/30 rounded-lg -mx-2 px-2 py-1"
      ]}
    >
      <%!-- One line, no formatting: the paragraph keeps its own line breaks
      (whitespace-pre-line), so template whitespace would show as blank lines. --%>
      <p
        id="par-abstract"
        class="text-sm text-parchment-dim leading-relaxed whitespace-pre-line scroll-mt-20"
        phx-no-format
      ><%= for segment <- @segments do %><mark :if={elem(segment, 0) == :mark} class={["rounded px-0.5 text-parchment", elem(segment, 2)]}>{elem(segment, 1)}</mark><span :if={elem(segment, 0) == :text}>{elem(segment, 1)}</span><% end %></p>
    </div>
    """
  end

  @doc """
  For a paper shown as its abstract only: the notes whose passage is in the
  abstract get the abstract's anchor (in memory), so each links to it.
  """
  def place_in_abstract(notes, abstract) when is_binary(abstract) do
    Enum.map(notes, fn
      %{kind: "custom", quoted_text: quote} = note when is_binary(quote) ->
        if locate(abstract, quote), do: %{note | paragraph_id: @abstract_paragraph}, else: note

      note ->
        note
    end)
  end

  def place_in_abstract(notes, _abstract), do: notes

  def place_notes(notes, []), do: notes

  def place_notes(notes, sections) do
    paragraphs =
      for section <- sections,
          p <- section["paragraphs"] || [],
          do: {p["paragraph_id"], p["text"]}

    Enum.map(notes, fn
      %{kind: "custom", paragraph_id: nil, quoted_text: quote} = note when is_binary(quote) ->
        case Enum.find(paragraphs, fn {_id, text} -> is_binary(text) and locate(text, quote) end) do
          {paragraph_id, _text} -> %{note | paragraph_id: paragraph_id}
          nil -> note
        end

      note ->
        note
    end)
  end

  defp paragraph_texts(sections) do
    for section <- sections, p <- section["paragraphs"] || [], into: %{} do
      {p["paragraph_id"], p["text"] || ""}
    end
  end

  # Codepoint {start, end} of `quote` within `text`, matching across any run of
  # whitespace; nil when absent. Regex returns byte offsets → convert to codepoints
  # so the slice offsets line up with `build_segments`.
  defp locate(text, quote) do
    pattern =
      quote
      |> String.trim()
      |> String.split(~r/\s+/, trim: true)
      |> Enum.map(&Regex.escape/1)
      |> Enum.join("\\s+")

    with true <- pattern != "",
         [{byte_start, byte_len} | _] <- Regex.run(~r/#{pattern}/u, text, return: :index) do
      start = text |> binary_part(0, byte_start) |> String.length()
      matched = binary_part(text, byte_start, byte_len)
      {start, start + String.length(matched)}
    else
      _ -> nil
    end
  end

  # ── Section headings ───────────────────────────────────────────────────────
  # The authors' numbering ("2.1. …") drives the visual hierarchy: subsections are
  # indented and set quieter, with the number emphasized as a spine. Europe PMC
  # papers carry an explicit nesting `level` instead (titles are unnumbered).

  defp raw_section_title(%{"title" => t, "index" => i}) when t in [nil, ""],
    do: gettext("Section %{number}", number: (i || 0) + 1)

  defp raw_section_title(%{"title" => t}) when is_binary(t) and t != "", do: t
  defp raw_section_title(_), do: gettext("Section")

  # {number_string | nil, label} parsed off the heading text.
  defp section_parts(section) do
    case Regex.run(~r/^\s*(\d+(?:\.\d+)*)\.?\s+(.*\S)\s*$/, raw_section_title(section)) do
      [_, number, rest] -> {number, rest}
      _ -> {nil, raw_section_title(section)}
    end
  end

  defp section_number(section), do: elem(section_parts(section), 0)
  defp section_label(section), do: elem(section_parts(section), 1)

  # A subsection is any heading numbered with a dot ("2.1", "3.4.2"), or one
  # nested below the top level.
  defp subsection?(%{"level" => level}) when is_integer(level) and level > 1, do: true

  defp subsection?(section) do
    case section_number(section) do
      nil -> false
      number -> String.contains?(number, ".")
    end
  end

  defp subsection_indent(section), do: if(subsection?(section), do: "ml-4 md:ml-6", else: "")

  # ── Header helpers ─────────────────────────────────────────────────────────

  @doc "A study's title, or \"Untitled\"."
  def title(%{title: t}) when is_binary(t) and t != "", do: t
  def title(_), do: gettext("Untitled")

  @doc "The PubMed page of a study (integer pmid)."
  def pubmed_url(%{pmid: pmid}) when is_integer(pmid),
    do: "https://pubmed.ncbi.nlm.nih.gov/#{pmid}/"

  def pubmed_url(_), do: "https://pubmed.ncbi.nlm.nih.gov/"

  @doc "A study's journal, or nil."
  def journal(%{journal: j}) when is_binary(j) and j != "", do: j
  def journal(_), do: nil

  @doc "First two authors, then \"et al.\"."
  def authors_line(%{authors: authors}) when is_list(authors) and authors != [] do
    case authors do
      [a] -> a
      [a, b] -> "#{a}, #{b}"
      [a, b | _] -> "#{a}, #{b}, et al."
    end
  end

  def authors_line(_), do: nil
end
