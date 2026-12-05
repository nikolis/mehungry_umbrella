defmodule Mehungry.Repo.Migrations.AddDietaryPhaseToProfessionalClients do
  use Ecto.Migration

  # A clinical dietary phase the nutritionist sets on the client file (worklist
  # P2-05): "low_residue" or "low_fodmap"; nil when none applies. AI drafts for
  # the client enforce it (`Mehungry.Professionals.DietaryPhase`).
  def change do
    alter table(:professional_clients) do
      add :dietary_phase, :string
    end
  end
end
