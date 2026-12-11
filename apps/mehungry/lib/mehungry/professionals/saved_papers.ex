defmodule Mehungry.Professionals.SavedPapers do
  @moduledoc """
  A nutritionist's research library: the PubMed papers they saved
  (`Mehungry.Professionals.SavedPaper`) and the conditions they tagged them with.

  Everything is owner-scoped — every function takes the user id and never returns
  or changes another user's rows. Notes on a saved paper are ordinary
  `ResearchNote`s on the same study (`Mehungry.Professionals.ResearchNotes`).
  """

  import Ecto.Query, warn: false

  alias Mehungry.Repo
  alias Mehungry.Professionals.{ResearchNote, SavedPaper, SavedPaperCondition}

  @doc "Save a paper (idempotent): returns the existing row when already saved."
  def save(user_id, study_id) do
    case get(user_id, study_id) do
      %SavedPaper{} = saved ->
        {:ok, saved}

      nil ->
        %SavedPaper{}
        |> SavedPaper.changeset(%{user_id: user_id, study_id: study_id})
        |> Repo.insert(on_conflict: :nothing, conflict_target: [:user_id, :study_id])
        |> case do
          # `on_conflict: :nothing` returns a struct without an id on a race.
          {:ok, %SavedPaper{id: nil}} -> {:ok, get(user_id, study_id)}
          other -> other
        end
    end
  end

  @doc "Remove a paper from the library. The nutritionist's notes on it stay."
  def unsave(user_id, study_id) do
    {count, _} =
      SavedPaper
      |> where(user_id: ^user_id, study_id: ^study_id)
      |> Repo.delete_all()

    {:ok, count}
  end

  @doc "The user's saved row for a study (conditions preloaded), or nil."
  def get(user_id, study_id) do
    SavedPaper
    |> where(user_id: ^user_id, study_id: ^study_id)
    |> preload(:conditions)
    |> Repo.one()
  end

  @doc "Has the user saved this study?"
  def saved?(user_id, study_id) do
    SavedPaper
    |> where(user_id: ^user_id, study_id: ^study_id)
    |> Repo.exists?()
  end

  @doc "The subset of `study_ids` the user has saved, as a `MapSet`."
  def saved_study_ids(_user_id, []), do: MapSet.new()

  def saved_study_ids(user_id, study_ids) when is_list(study_ids) do
    SavedPaper
    |> where([s], s.user_id == ^user_id and s.study_id in ^study_ids)
    |> select([s], s.study_id)
    |> Repo.all()
    |> MapSet.new()
  end

  @doc "The subset of PubMed ids the user has saved, as a `MapSet` (for search results)."
  def saved_pmids(_user_id, []), do: MapSet.new()

  def saved_pmids(user_id, pmids) when is_list(pmids) do
    SavedPaper
    |> join(:inner, [s], st in assoc(s, :study))
    |> where([s, st], s.user_id == ^user_id and st.pmid in ^pmids)
    |> select([_s, st], st.pmid)
    |> Repo.all()
    |> MapSet.new()
  end

  @doc """
  The user's library, newest first, each with `:study` and `:conditions`
  preloaded and a virtual note count under `:note_count`.
  """
  def list_for_user(user_id) do
    note_counts =
      ResearchNote
      |> where([n], n.user_id == ^user_id and not is_nil(n.study_id))
      |> group_by([n], n.study_id)
      |> select([n], {n.study_id, count(n.id)})
      |> Repo.all()
      |> Map.new()

    SavedPaper
    |> where(user_id: ^user_id)
    |> order_by([s], desc: s.inserted_at, desc: s.id)
    |> preload([:study, :conditions])
    |> Repo.all()
    |> Enum.map(&%{saved: &1, note_count: Map.get(note_counts, &1.study_id, 0)})
  end

  @doc """
  Replace the conditions a saved paper is tagged with. Saves the paper first when
  it isn't saved yet (tagging is a way of keeping it). Unknown ids are dropped by
  the foreign key, so only existing conditions are ever linked.
  """
  def set_conditions(user_id, study_id, condition_ids) when is_list(condition_ids) do
    ids =
      condition_ids
      |> Enum.flat_map(fn id ->
        case Integer.parse(to_string(id)) do
          {int, ""} -> [int]
          _ -> []
        end
      end)
      |> Enum.uniq()

    with {:ok, saved} <- save(user_id, study_id) do
      Repo.transaction(fn ->
        SavedPaperCondition
        |> where(saved_paper_id: ^saved.id)
        |> Repo.delete_all()

        now = NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)

        existing =
          Mehungry.Health.Condition
          |> where([c], c.id in ^ids)
          |> select([c], c.id)
          |> Repo.all()

        rows =
          Enum.map(existing, fn cid ->
            %{saved_paper_id: saved.id, condition_id: cid, inserted_at: now, updated_at: now}
          end)

        Repo.insert_all(SavedPaperCondition, rows)
        get(user_id, study_id)
      end)
    end
  end

  @doc """
  The user's saved papers tagged with any of `condition_ids`, as a map of
  `condition_id => [%SavedPaper{study: …}]` (newest first). Conditions with no
  tagged paper are absent. Feeds the client file's research card.
  """
  def list_for_user_and_conditions(_user_id, []), do: %{}

  def list_for_user_and_conditions(user_id, condition_ids) when is_list(condition_ids) do
    SavedPaper
    |> join(:inner, [s], l in SavedPaperCondition, on: l.saved_paper_id == s.id)
    |> where([s, l], s.user_id == ^user_id and l.condition_id in ^condition_ids)
    |> order_by([s], desc: s.inserted_at, desc: s.id)
    |> select([s, l], {l.condition_id, s})
    |> preload([s], :study)
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end
end
