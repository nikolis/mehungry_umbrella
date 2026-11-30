defmodule Mehungry.Repo.Migrations.CreateNutritionistWaitlistEntries do
  use Ecto.Migration

  # People asking to be matched with a nutritionist while the public directory
  # has nobody for them (see Mehungry.NutritionistWaitlist). `topics` is health
  # data (GDPR Art. 9) collected on explicit consent — the consent version and
  # timestamp are stored per row, and rows expire after 12 months.
  def change do
    create table(:nutritionist_waitlist_entries) do
      add :email, :string, null: false
      add :canonical_email, :string, null: false
      add :unsubscribe_token, :string, null: false
      add :city, :string
      add :online_ok, :boolean, null: false, default: false
      add :locale, :string, null: false, default: "en"
      add :topics, {:array, :string}, null: false, default: []
      add :note, :text
      add :consent_version, :string, null: false
      add :consent_given_at, :utc_datetime, null: false
      add :source, :string
      add :status, :string, null: false, default: "waiting"
      add :contacted_at, :utc_datetime

      timestamps()
    end

    create unique_index(:nutritionist_waitlist_entries, [:canonical_email])
    create unique_index(:nutritionist_waitlist_entries, [:unsubscribe_token])
    create index(:nutritionist_waitlist_entries, [:status])
  end
end
