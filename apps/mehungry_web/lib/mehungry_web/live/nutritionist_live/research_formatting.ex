defmodule MehungryWeb.NutritionistLive.ResearchFormatting do
  @moduledoc """
  Shared render helpers for the nutritionist research surfaces — the per-condition
  results page (`ResearchCondition`) and the global search landing
  (`ResearchSearch`). Keeps the verification-label styling and the search-term
  highlighting identical across both.
  """
  use MehungryWeb, :html

  @doc "Human label for a fact's verification state (folds the `unverified_*` family)."
  def label_text("verified"), do: gettext("verified")
  def label_text("contradicted"), do: gettext("contradicted")
  def label_text(_unverified), do: gettext("unverified")

  @doc "Colour class for a verification label (status tokens: ok / crit / dim)."
  def label_class("verified"), do: "text-status-ok"
  def label_class("contradicted"), do: "text-status-crit"
  def label_class(_unverified), do: "text-parchment-dim"

  @doc "Icon for a verification label — the state is never told by colour alone."
  def label_icon("verified"), do: "hero-check-badge"
  def label_icon("contradicted"), do: "hero-x-circle"
  def label_icon(_unverified), do: "hero-question-mark-circle"

  @doc """
  True while the nutritionist has no browser connected to the research
  extension — the pages whose paper titles open PubMed then point it out.
  """
  def extension_hint?(user) do
    # Not before the extension can be installed in one click: until the store
    # link is set there is nothing useful to send a nutritionist to.
    is_binary(Application.get_env(:mehungry_web, :browser_extension_store_url)) and
      Mehungry.Accounts.count_extension_tokens(user) == 0
  end

  attr(:show, :boolean, required: true)
  attr(:class, :any, default: "mb-4")

  @doc """
  One line that points out the browser extension, for pages whose paper titles
  open PubMed. Never in the way of the link itself; gone once a browser is
  connected.
  """
  def extension_hint(assigns) do
    ~H"""
    <div
      :if={@show}
      id="research-extension-hint"
      class={[
        "flex flex-wrap items-center gap-x-3 gap-y-2 px-4 py-3 rounded-xl",
        "border border-basil/40 bg-basil/10 text-sm text-parchment",
        @class
      ]}
    >
      <.icon name="hero-puzzle-piece" class="w-5 h-5 shrink-0 text-basil" />
      <span class="flex-1 min-w-[14rem]">
        {gettext("Paper titles open on PubMed. Keep your notes there as you read.")}
      </span>
      <.link
        navigate={~p"/nutritionist/research/extension"}
        class="font-medium text-basil hover:underline whitespace-nowrap"
      >
        {gettext("Get the browser extension")} →
      </.link>
    </div>
    """
  end

  attr(:label, :string, required: true)
  attr(:class, :any, default: nil)

  @doc "A fact's verification state: icon + word in its status colour."
  def verification_label(assigns) do
    ~H"""
    <span class={["inline-flex items-center gap-0.5", label_class(@label), @class]}>
      <.icon name={label_icon(@label)} class="w-3.5 h-3.5 flex-none" />{label_text(@label)}
    </span>
    """
  end

  attr(:saved, :boolean, required: true)
  attr(:rest, :global, include: ~w(phx-value-study_id phx-value-pmid))

  @doc """
  The per-paper Save / Saved toggle on the research lists (`toggle_saved_paper`).
  The page that renders it handles the event.
  """
  def save_paper_button(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="toggle_saved_paper"
      aria-pressed={to_string(@saved)}
      class={[
        "tap-target px-2.5 py-0.5 rounded-md border inline-flex items-center gap-1 font-medium transition",
        if(@saved,
          do: "border-basil bg-basil/15 text-basil hover:bg-basil/25",
          else: "border-basil text-basil hover:bg-basil/10"
        )
      ]}
      {@rest}
    >
      <.icon name={if @saved, do: "hero-bookmark-solid", else: "hero-bookmark"} class="w-3 h-3" />
      {if @saved, do: gettext("Saved"), else: gettext("Save paper")}
    </button>
    """
  end

  @doc "A publication's PubMed URL (falls back to the PubMed home for a missing pmid)."
  def pubmed_url(%{pmid: pmid}) when is_binary(pmid) and pmid != "",
    do: "https://pubmed.ncbi.nlm.nih.gov/#{pmid}/"

  def pubmed_url(_), do: "https://pubmed.ncbi.nlm.nih.gov/"

  @doc "A compact authors byline (first one/two + et al.)."
  def authors_line(authors) when is_list(authors) and authors != [] do
    case authors do
      [a] -> a
      [a, b] -> "#{a}, #{b}"
      [a, b | _] -> "#{a}, #{b}, et al."
    end
  end

  def authors_line(_), do: nil

  @doc """
  Render `text` with the search query's terms wrapped in `<mark>`. With a blank
  query it renders the text verbatim, so it's safe to use on every title/finding
  unconditionally. Segment-based (not raw HTML) so interpolation stays escaped.
  """
  attr(:text, :string, required: true)
  attr(:query, :any, default: nil)

  def highlighted(assigns) do
    assigns = assign(assigns, :segments, highlight_segments(assigns.text, assigns.query))

    ~H"""
    <%= for {kind, seg} <- @segments do %>
      <%= if kind == :hit do %>
        <mark class="bg-basil/30 text-parchment rounded-sm px-0.5">{seg}</mark>
      <% else %>
        {seg}
      <% end %>
    <% end %>
    """
  end

  @doc """
  Split `text` into `[{:plain | :hit, substring}]` against the query's whitespace
  tokens (case-insensitive). Approximate vs the stemmed ts match, but good enough
  to show the nutritionist where their term landed.
  """
  def highlight_segments(text, query) when is_binary(text) do
    terms =
      (query || "")
      |> String.split(~r/\s+/u, trim: true)
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq()

    case terms do
      [] ->
        [{:plain, text}]

      _ ->
        pattern = terms |> Enum.map(&Regex.escape/1) |> Enum.join("|")
        regex = Regex.compile!("(#{pattern})", "iu")

        regex
        |> Regex.split(text, include_captures: true, trim: false)
        |> Enum.reject(&(&1 == ""))
        |> Enum.map(fn piece ->
          if Regex.match?(regex, piece), do: {:hit, piece}, else: {:plain, piece}
        end)
    end
  end

  def highlight_segments(_text, _query), do: [{:plain, ""}]
end
