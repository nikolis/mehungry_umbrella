defmodule Mehungry.Repo.Migrations.AddAllergiesToProfessionalClients do
  use Ecto.Migration

  # Worklist 5-B: allergies the nutritionist records on the client file — the
  # EU-14 allergens and intolerances (`Food.Allergens` codes) plus free text.
  def change do
    alter table(:professional_clients) do
      add :allergens, {:array, :string}, null: false, default: []
      add :intolerances, {:array, :string}, null: false, default: []
      add :allergy_notes, :text
    end
  end
end
