defmodule Mehungry.Repo.Migrations.AddNutrientLimitsToProfessionalClients do
  use Ecto.Migration

  # Per-client daily nutrient limits for a renal plan (worklist 8-G):
  # protein g/kg range, sodium / potassium / phosphorus mg. Entered by the
  # nutritionist; see Professionals.NutrientLimits.
  def change do
    alter table(:professional_clients) do
      add :nutrient_limits, :map, default: %{}, null: false
    end
  end
end
