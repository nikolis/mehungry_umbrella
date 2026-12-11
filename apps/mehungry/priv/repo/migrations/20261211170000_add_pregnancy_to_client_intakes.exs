defmodule Mehungry.Repo.Migrations.AddPregnancyToClientIntakes do
  use Ecto.Migration

  # The pregnancy record (worklist 8-G): weeks or trimester at the assessment,
  # pre-pregnancy weight, gestational diabetes and breastfeeding.
  def change do
    alter table(:client_intakes) do
      add :pregnancy_weeks, :integer
      add :pregnancy_trimester, :integer
      add :pre_pregnancy_weight_kg, :float
      add :gestational_diabetes, :boolean, default: false, null: false
      add :breastfeeding, :boolean, default: false, null: false
    end
  end
end
