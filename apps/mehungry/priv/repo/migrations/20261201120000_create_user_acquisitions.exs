defmodule Mehungry.Repo.Migrations.CreateUserAcquisitions do
  use Ecto.Migration

  # First-touch marketing attribution, written once at sign-up (see
  # Mehungry.Accounts.Acquisition). One row per user, removed with the user.
  # UTM labels + landing path + referrer host are campaign data; ad click ids
  # (gclid/gbraid/wbraid/fbclid) are only stored when the visitor accepted
  # cookies at sign-up time.
  def change do
    create table(:user_acquisitions) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :signup_method, :string, null: false
      add :utm_source, :string
      add :utm_medium, :string
      add :utm_campaign, :string
      add :utm_term, :string
      add :utm_content, :string
      add :gclid, :string
      add :gbraid, :string
      add :wbraid, :string
      add :fbclid, :string
      add :landing_path, :string
      add :referrer_host, :string
      add :first_seen_at, :utc_datetime

      timestamps()
    end

    create unique_index(:user_acquisitions, [:user_id])
    create index(:user_acquisitions, [:utm_source, :utm_campaign])
    create index(:user_acquisitions, [:inserted_at])
  end
end
