defmodule Mehungry.Professionals.SavedPaper do
  @moduledoc """
  A PubMed paper a nutritionist saved to their research library
  (`research_saved_papers`). Any paper can be saved — found by title or PMID on
  the research page's PubMed tab, or from a condition's mined research.

  Only the bookmark lives here. The paper itself is a shared `ScientificStudy`,
  its licence and (when the licence allows reuse) its full text are the shared
  `StudyFullText`, and the nutritionist's notes are `ResearchNote`s on the same
  study. A saved paper can be tagged with conditions (`SavedPaperCondition`) so it
  shows on the file of a client who has one of them.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Mehungry.Accounts.User
  alias Mehungry.Health.Condition
  alias Mehungry.Literature.ScientificStudy
  alias Mehungry.Professionals.SavedPaperCondition

  schema "research_saved_papers" do
    belongs_to :user, User
    belongs_to :study, ScientificStudy

    has_many :condition_links, SavedPaperCondition, on_replace: :delete
    many_to_many :conditions, Condition, join_through: SavedPaperCondition

    timestamps()
  end

  @doc false
  def changeset(saved_paper, attrs) do
    saved_paper
    |> cast(attrs, [:user_id, :study_id])
    |> validate_required([:user_id, :study_id])
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:study_id)
    |> unique_constraint([:user_id, :study_id], name: :research_saved_papers_user_study_index)
  end
end
