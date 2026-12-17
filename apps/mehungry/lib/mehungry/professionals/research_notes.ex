defmodule Mehungry.Professionals.ResearchNotes do
  @moduledoc """
  Per-nutritionist research notes — the persistence behind the research search's
  **Suggested notes** (see `docs/features/professionals/research_notes.md`).

  A note is owned by a single nutritionist `User` and is either a **saved
  suggestion** (`kind: "suggested"`, carrying provenance into a `StudyAnalysis`
  claim) or a **custom** free-text note. Every write is scoped to the owning
  `user_id` — the web layer passes the authenticated user, never a client value.
  Saved suggestions are idempotent/toggleable, keyed on `(user_id, study_id,
  claim_id)`.
  """

  import Ecto.Query, warn: false

  alias Mehungry.Repo
  alias Mehungry.Professionals.{ResearchNote, SavedPapers}

  # Caps shared by every surface that writes a note on a paper (the in-app paper
  # page and the research browser extension).
  @max_note_length 4000
  @max_passage_length 2000
  @max_context_length 200
  @max_url_length 2000

  def max_note_length, do: @max_note_length
  def max_passage_length, do: @max_passage_length

  @doc """
  Build the `save_suggested/2` attrs snapshot from a `StudyAnalysis` claim map
  (the jsonb shape) — the body (rendered prose) + the reader deep-link anchors +
  verbatim evidence, captured so they survive later re-analysis. Shared by every
  surface that offers a Save (the condition results card + the reader widget).
  """
  def suggested_attrs_from_claim(condition_id, study_id, claim) do
    %{
      condition_id: condition_id,
      study_id: study_id,
      claim_id: claim["claim_id"],
      body: claim_body(claim),
      section_id: evidence_field(claim, "section_id"),
      paragraph_id: evidence_field(claim, "paragraph_id"),
      quoted_text: evidence_field(claim, "quoted_text")
    }
  end

  @doc """
  Build the `save_suggested/2` attrs snapshot from a biomed-fact-miner
  `ConditionMinedFact` (the new claim source). The distilled `fact.text` is the
  body; `fact.fact_id` fills the provenance `claim_id`; the verbatim `quote` is
  captured only when present (it already is `nil` for non-presentable sources, so
  a "free claim" saves its distilled text + a source link, never a quote). There
  are no reader anchors — the miner carries no full-text outline — so `section_id`
  / `paragraph_id` stay `nil` and "My notes" falls back to the PubMed link.
  """
  def suggested_attrs_from_fact(condition_id, study_id, %{} = fact) do
    %{
      condition_id: condition_id,
      study_id: study_id,
      claim_id: fact_field(fact, :fact_id),
      body: fact_field(fact, :text),
      section_id: nil,
      paragraph_id: nil,
      quoted_text: fact_field(fact, :quote)
    }
  end

  # The fact is a `%ConditionMinedFact{}` struct — read with struct access.
  defp fact_field(fact, key), do: Map.get(fact, key)

  defp claim_body(claim) do
    "#{endpoint(claim, "subject")} — #{claim["predicate"]} — #{endpoint(claim, "object")} (#{claim["polarity"]})"
  end

  defp endpoint(claim, side),
    do: claim["#{side}_label"] || claim["#{side}_name"] || claim["#{side}_text"]

  defp evidence_field(%{"evidence" => [first | _]}, key) when is_map(first), do: first[key]
  defp evidence_field(_, _), do: nil

  @doc """
  Save a suggested note (idempotent). `attrs` carries the claim snapshot
  (`study_id`, `claim_id`, `body`, `section_id`, `paragraph_id`, `quoted_text`)
  and the `condition_id` context. Re-saving the same claim returns the existing
  row instead of erroring on the unique index.
  """
  def save_suggested(user_id, attrs) do
    attrs = attrs |> stringify() |> Map.merge(%{"user_id" => user_id, "kind" => "suggested"})

    case get_suggested(user_id, attrs["study_id"], attrs["claim_id"]) do
      %ResearchNote{} = existing -> {:ok, existing}
      nil -> %ResearchNote{} |> ResearchNote.changeset(attrs) |> Repo.insert()
    end
  end

  @doc "Create a custom (free-text) note owned by `user_id`."
  def create_custom(user_id, attrs) do
    attrs = attrs |> stringify() |> Map.merge(%{"user_id" => user_id, "kind" => "custom"})
    %ResearchNote{} |> ResearchNote.changeset(attrs) |> Repo.insert()
  end

  @doc """
  Write the nutritionist's own note on a paper — the one path behind the in-app
  paper page and the research browser extension.

  `attrs` (atom keys): `:body` (required), and optionally the marked passage
  `:quoted_text` with its in-app anchors `:section_id` / `:paragraph_id`, or
  `:details` (see `page_anchor_details/1`) for a passage marked on an outside
  page. The note is trimmed and capped, filed under the paper's condition when
  the paper is tagged with exactly one, and **writing a note keeps the paper**:
  it is saved to the library when it was not.

  `{:ok, note} | {:error, :blank} | {:error, changeset}`.
  """
  def create_paper_note(user_id, study_id, attrs) do
    body = attrs |> Map.get(:body) |> clean_text(@max_note_length)

    if is_nil(body) do
      {:error, :blank}
    else
      saved = SavedPapers.get(user_id, study_id)

      with {:ok, note} <-
             create_custom(user_id, %{
               study_id: study_id,
               condition_id: single_condition_id(saved),
               body: body,
               quoted_text: attrs |> Map.get(:quoted_text) |> clean_text(@max_passage_length),
               section_id: Map.get(attrs, :section_id),
               paragraph_id: Map.get(attrs, :paragraph_id),
               details: Map.get(attrs, :details) || %{}
             }) do
        if is_nil(saved), do: SavedPapers.save(user_id, study_id)
        {:ok, note}
      end
    end
  end

  # A note written while the paper is tagged with exactly one condition is filed
  # under it (so it also shows in "My notes" for that condition).
  defp single_condition_id(%{conditions: [%{id: id}]}), do: id
  defp single_condition_id(_), do: nil

  @doc """
  The `details` of a note whose passage was marked on an outside page (the
  research browser extension): where it was (`"page_url"`, http/https only) and
  the text just before and after the passage (`"prefix"` / `"suffix"`), which
  lets the extension find the same passage again when a quote occurs twice.
  """
  def page_anchor_details(attrs) when is_map(attrs) do
    %{"source" => "extension"}
    |> put_present("page_url", clean_url(attrs[:page_url]))
    |> put_present("prefix", clean_text(attrs[:prefix], @max_context_length))
    |> put_present("suffix", clean_text(attrs[:suffix], @max_context_length))
  end

  @doc "The outside page a note's passage was marked on, or nil."
  def page_url(%ResearchNote{details: %{"page_url" => url}}) when is_binary(url),
    do: clean_url(url)

  def page_url(_note), do: nil

  @doc """
  Change the text of one of the user's notes.
  `{:ok, note} | {:error, :not_found | :blank}`.
  """
  def update_note_body(user_id, id, body) do
    case {get_note(user_id, id), clean_text(body, @max_note_length)} do
      {nil, _} -> {:error, :not_found}
      {_note, nil} -> {:error, :blank}
      {note, body} -> note |> ResearchNote.changeset(%{body: body}) |> Repo.update()
    end
  end

  defp put_present(map, _key, nil), do: map
  defp put_present(map, key, value), do: Map.put(map, key, value)

  defp clean_text(text, max) when is_binary(text) do
    case text |> String.trim() |> String.slice(0, max) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp clean_text(_text, _max), do: nil

  defp clean_url(url) when is_binary(url) and byte_size(url) <= @max_url_length do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host} when scheme in ["http", "https"] and is_binary(host) ->
        url

      _ ->
        nil
    end
  end

  defp clean_url(_url), do: nil

  @doc "Remove a saved suggestion by its source claim (the card's Save toggle)."
  def delete_suggested(user_id, study_id, claim_id) do
    {count, _} =
      ResearchNote
      |> where(user_id: ^user_id, study_id: ^study_id, claim_id: ^claim_id, kind: "suggested")
      |> Repo.delete_all()

    {:ok, count}
  end

  @doc "Delete one of the user's notes by id (ownership-scoped)."
  def delete_note(user_id, id) do
    {count, _} = ResearchNote |> where(user_id: ^user_id, id: ^id) |> Repo.delete_all()
    {:ok, count}
  end

  @doc "All of a user's notes, newest first, with condition + study preloaded."
  def list_for_user(user_id) do
    ResearchNote
    |> where(user_id: ^user_id)
    |> order_by([n], desc: n.inserted_at)
    |> preload([:condition, :study])
    |> Repo.all()
  end

  @doc "A user's notes for one study, newest first (both suggested + custom)."
  def list_for_user_and_study(user_id, study_id) do
    ResearchNote
    |> where(user_id: ^user_id, study_id: ^study_id)
    |> order_by([n], desc: n.inserted_at)
    |> Repo.all()
  end

  @doc "A user's notes for one condition, newest first (condition + study preloaded)."
  def list_for_user_and_condition(user_id, condition_id) do
    ResearchNote
    |> where(user_id: ^user_id, condition_id: ^condition_id)
    |> order_by([n], desc: n.inserted_at)
    |> preload([:condition, :study])
    |> Repo.all()
  end

  @doc """
  A user's notes for a client's conditions (worklist P2-10), as a map of
  `condition_id => notes` (newest first, study preloaded). Conditions with no
  notes are absent from the map. Only the owner's notes are ever returned.
  """
  def list_for_user_and_conditions(_user_id, []), do: %{}

  def list_for_user_and_conditions(user_id, condition_ids) when is_list(condition_ids) do
    ResearchNote
    |> where([n], n.user_id == ^user_id and n.condition_id in ^condition_ids)
    |> order_by([n], desc: n.inserted_at, desc: n.id)
    |> preload(:study)
    |> Repo.all()
    |> Enum.group_by(& &1.condition_id)
  end

  @doc "One of the user's notes by id, or nil (ownership-scoped)."
  def get_note(user_id, id) do
    case Integer.parse(to_string(id)) do
      {int, ""} -> Repo.get_by(ResearchNote, id: int, user_id: user_id)
      _ -> nil
    end
  end

  @doc """
  The `{study_id, claim_id}` pairs the user has already saved under `condition_id`
  — a `MapSet` so a results card can cheaply show per-claim "Saved" state.
  """
  def saved_claim_keys(user_id, condition_id) do
    ResearchNote
    |> where(user_id: ^user_id, condition_id: ^condition_id, kind: "suggested")
    |> select([n], {n.study_id, n.claim_id})
    |> Repo.all()
    |> MapSet.new()
  end

  defp get_suggested(_user_id, nil, _claim_id), do: nil
  defp get_suggested(_user_id, _study_id, nil), do: nil

  defp get_suggested(user_id, study_id, claim_id) do
    Repo.get_by(ResearchNote,
      user_id: user_id,
      study_id: study_id,
      claim_id: claim_id,
      kind: "suggested"
    )
  end

  defp stringify(attrs) do
    Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
  end
end
