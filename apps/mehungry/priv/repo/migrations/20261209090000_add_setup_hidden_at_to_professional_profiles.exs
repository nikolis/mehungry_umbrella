defmodule Mehungry.Repo.Migrations.AddSetupHiddenAtToProfessionalProfiles do
  use Ecto.Migration

  # Worklist 5-E: when the nutritionist hid the "Set up your practice" card on
  # Today; it then shows as one line.
  def change do
    alter table(:professional_profiles) do
      add :setup_hidden_at, :utc_datetime
    end
  end
end
