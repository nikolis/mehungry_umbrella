defmodule Mehungry.Professionals.SavedPaperCondition do
  @moduledoc "Tags a nutritionist's saved paper with an existing `Health.Condition`."

  use Ecto.Schema

  import Ecto.Changeset

  alias Mehungry.Health.Condition
  alias Mehungry.Professionals.SavedPaper

  schema "research_saved_paper_conditions" do
    belongs_to :saved_paper, SavedPaper
    belongs_to :condition, Condition

    timestamps()
  end

  @doc false
  def changeset(link, attrs) do
    link
    |> cast(attrs, [:saved_paper_id, :condition_id])
    |> validate_required([:saved_paper_id, :condition_id])
    |> foreign_key_constraint(:saved_paper_id)
    |> foreign_key_constraint(:condition_id)
    |> unique_constraint([:saved_paper_id, :condition_id],
      name: :research_saved_paper_conditions_unique_index
    )
  end
end
