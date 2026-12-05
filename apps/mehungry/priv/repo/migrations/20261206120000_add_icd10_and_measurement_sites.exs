defmodule Mehungry.Repo.Migrations.AddIcd10AndMeasurementSites do
  use Ecto.Migration

  # Worklist P2-06 (clinical conditions and measurements):
  #   * conditions.icd10_code — the WHO ICD-10 code shown beside a condition;
  #   * consultation_notes.arm_cm / thigh_cm / calf_cm — standard circumference
  #     sites (mid-upper arm, thigh, calf). Hip is the existing glutes_cm (the
  #     same WHO site: the widest part of the buttocks), relabelled in the UI.
  def change do
    alter table(:conditions) do
      add :icd10_code, :string
    end

    alter table(:consultation_notes) do
      add :arm_cm, :float
      add :thigh_cm, :float
      add :calf_cm, :float
    end
  end
end
