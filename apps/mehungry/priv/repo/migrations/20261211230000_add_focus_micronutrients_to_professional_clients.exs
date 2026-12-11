defmodule Mehungry.Repo.Migrations.AddFocusMicronutrientsToProfessionalClients do
  use Ecto.Migration

  # The vitamins/minerals the nutritionist watches for this client on the
  # Plan's "Vitamins & minerals" (only these are reported as low). NULL = the
  # default for the client's profile (MicronutrientReference.default_focus/1).
  def change do
    alter table(:professional_clients) do
      add :focus_micronutrients, {:array, :string}
    end
  end
end
