defmodule Mehungry.Repo.Migrations.AddFactRelevance do
  use Ecto.Migration

  # AI classification of mined species facts for the public food pages
  # (`Mehungry.FactMining.Relevance`). The miner keeps every grounded fact a paper
  # asserts — plant genetics, ecology, veterinary findings — and stamps each with the
  # *paper's* study design, so a background sentence from an RCT reads "RCT". These
  # columns record, per fact:
  #   * `diet_relevant`    — about the food as eaten by people (nutrition, composition,
  #                          health effects, food safety)? false → not shown curated.
  #   * `design_supported` — does the paper's study design honestly describe this
  #                          claim? false → the design chip is dropped.
  #   * `relevance_classified_at` — stamped on every attempted fact so a run ends.
  # NULL = not yet classified (shown as before). The run table tracks one admin
  # "Classify research relevance" click (Oban-UI-connected pattern).
  def change do
    alter table(:species_mined_facts) do
      add :diet_relevant, :boolean
      add :design_supported, :boolean
      add :relevance_classified_at, :utc_datetime
    end

    create index(:species_mined_facts, [:foundemental_species_id],
             where: "label = 'verified' AND relevance_classified_at IS NULL",
             name: :species_mined_facts_relevance_pending_idx
           )

    create table(:fact_relevance_runs) do
      add :status, :string, null: false, default: "pending"
      add :processed, :integer, null: false, default: 0
      add :total, :integer, null: false, default: 0
      add :error, :text
      add :started_at, :utc_datetime
      add :completed_at, :utc_datetime

      timestamps()
    end
  end
end
