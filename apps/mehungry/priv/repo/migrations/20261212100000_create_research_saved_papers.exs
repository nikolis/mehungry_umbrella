defmodule Mehungry.Repo.Migrations.CreateResearchSavedPapers do
  use Ecto.Migration

  # A nutritionist's library of PubMed papers (any paper, found by title or PMID),
  # optionally tagged with conditions. Licence and full text stay per paper on
  # `study_full_texts`; this only records who saved what.
  def change do
    create table(:research_saved_papers) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :study_id, references(:scientific_studies, on_delete: :delete_all), null: false

      timestamps()
    end

    create unique_index(:research_saved_papers, [:user_id, :study_id],
             name: :research_saved_papers_user_study_index
           )

    create index(:research_saved_papers, [:study_id])

    create table(:research_saved_paper_conditions) do
      add :saved_paper_id, references(:research_saved_papers, on_delete: :delete_all), null: false

      add :condition_id, references(:conditions, on_delete: :delete_all), null: false

      timestamps()
    end

    create unique_index(:research_saved_paper_conditions, [:saved_paper_id, :condition_id],
             name: :research_saved_paper_conditions_unique_index
           )

    create index(:research_saved_paper_conditions, [:condition_id])
  end
end
