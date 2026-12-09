defmodule Mehungry.Repo.Migrations.AddAllergyDismissedToProfessionalClients do
  use Ecto.Migration

  # Worklist 6-A: allergy suggestions the nutritionist dismissed on the client
  # file ("allergen:nuts", "entry:<text>"), so a wrong inference stops being
  # suggested and enforced.
  def change do
    alter table(:professional_clients) do
      add :allergy_dismissed, {:array, :string}, null: false, default: []
    end
  end
end
