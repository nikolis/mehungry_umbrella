defmodule Mehungry.Repo.Migrations.AddBloodPressureToConsultationNotes do
  use Ecto.Migration

  # Worklist 6-H: blood pressure on the visit form and in the progress trend.
  def change do
    alter table(:consultation_notes) do
      add :bp_systolic, :integer
      add :bp_diastolic, :integer
    end
  end
end
