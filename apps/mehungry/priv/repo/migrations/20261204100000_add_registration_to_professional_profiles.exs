defmodule Mehungry.Repo.Migrations.AddRegistrationToProfessionalProfiles do
  use Ecto.Migration

  # The professional register a nutritionist says they are on (HCPC, CORU, BDA,
  # AfN, …) and their number on it. Self-declared: nothing here is verified.
  def change do
    alter table(:professional_profiles) do
      add :registration_body, :string
      add :registration_number, :string
    end
  end
end
