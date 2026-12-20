defmodule Mehungry.Repo.Migrations.AddLogoUrlToProfessionalProfiles do
  use Ecto.Migration

  # The practice logo printed on the letterhead (outside review C-10).
  # Nullable, no default: old code running against the new schema ignores it.
  def change do
    alter table(:professional_profiles) do
      add :logo_url, :string
    end
  end
end
