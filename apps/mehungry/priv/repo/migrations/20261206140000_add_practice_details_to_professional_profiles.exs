defmodule Mehungry.Repo.Migrations.AddPracticeDetailsToProfessionalProfiles do
  use Ecto.Migration

  # P2-07 — a fuller public profile: what the nutritionist helps with (the
  # waitlist's topic vocabulary, so requests can be matched), the languages they
  # consult in, in-person / online, and the credentials a client checks.
  def up do
    alter table(:professional_profiles) do
      add :specialties, {:array, :string}, null: false, default: []
      add :languages, {:array, :string}, null: false, default: []
      add :consults_in_person, :boolean, null: false, default: true
      add :consults_online, :boolean, null: false, default: false
      add :degree, :string
      add :licence_number, :string
    end

    # Cities were typed freely ("athens ", "ATHENS", "Athens"), which split the
    # directory's city filter. Same rule the changeset now applies on save.
    execute """
    UPDATE professional_profiles
       SET city = NULLIF(initcap(regexp_replace(btrim(city), '\\s+', ' ', 'g')), '')
     WHERE city IS NOT NULL
    """
  end

  def down do
    alter table(:professional_profiles) do
      remove :specialties
      remove :languages
      remove :consults_in_person
      remove :consults_online
      remove :degree
      remove :licence_number
    end
  end
end
