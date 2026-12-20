defmodule Mehungry.Repo.Migrations.CreateClientFileAccessEvents do
  use Ecto.Migration

  # Access log of a client file (outside review D-8): who opened, changed or
  # exported it, and when. Additive only — code that does not know the table
  # keeps working (it just writes no log).
  #
  # Keyed on the nutritionist ↔ client pair (a file is created lazily, so an
  # "opened" can come before the file exists). No health value, condition or
  # field name is stored: `details` holds at most a visit date or a plan week.
  def change do
    create table(:client_file_access_events) do
      add :professional_id, references(:users, on_delete: :delete_all), null: false
      add :client_id, references(:users, on_delete: :delete_all), null: false
      add :professional_client_id, references(:professional_clients, on_delete: :nilify_all)
      add :actor_id, references(:users, on_delete: :nilify_all)
      # "professional" | "client" | "other", derived when the row is written.
      add :actor_role, :string, null: false
      add :action, :string, null: false
      add :details, :map, null: false, default: %{}
      # The clock hour of an "opened" row (nil for every other action): one row
      # per actor, file, action and hour.
      add :bucket, :utc_datetime

      timestamps(updated_at: false, type: :utc_datetime)
    end

    create index(:client_file_access_events, [:professional_id, :client_id, :id])
    create index(:client_file_access_events, [:inserted_at])

    create unique_index(
             :client_file_access_events,
             [:actor_id, :professional_id, :client_id, :action, :bucket],
             where: "bucket IS NOT NULL",
             name: :client_file_access_events_open_bucket_index
           )
  end
end
