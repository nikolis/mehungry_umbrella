defmodule Mehungry.Repo.Migrations.AddMacroTargetsToClientIntakes do
  use Ecto.Migration

  # The nutritionist's macro split for a client, as % of energy, beside
  # `target_kcal` (outside review C-8). Nullable, no default: old code running
  # against the new schema ignores the columns.
  def change do
    alter table(:client_intakes) do
      add :target_protein_pct, :integer
      add :target_carbs_pct, :integer
      add :target_fat_pct, :integer
    end
  end
end
