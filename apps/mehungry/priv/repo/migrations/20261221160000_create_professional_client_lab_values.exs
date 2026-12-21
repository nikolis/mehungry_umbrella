defmodule Mehungry.Repo.Migrations.CreateProfessionalClientLabValues do
  use Ecto.Migration

  # Structured lab values on a client file (outside review D-2): one row per
  # reading (marker, value, unit, date), optionally tied to a visit. A new table
  # only, so code that does not know it keeps working during a rolling deploy.
  # No unique key: a client with gestational diabetes can have several glucose
  # readings on one day.
  def change do
    create table(:professional_client_lab_values) do
      add :professional_client_id,
          references(:professional_clients, on_delete: :delete_all),
          null: false

      add :professional_id, references(:users, on_delete: :delete_all), null: false

      add :consultation_note_id,
          references(:consultation_notes, on_delete: :nilify_all)

      add :marker, :string, null: false
      add :value, :float, null: false
      # Set by the server from the marker, never from the form.
      add :unit, :string, null: false
      add :measured_on, :date, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:professional_client_lab_values, [
             :professional_client_id,
             :marker,
             :measured_on
           ])

    create index(:professional_client_lab_values, [:professional_id])
    create index(:professional_client_lab_values, [:consultation_note_id])
  end
end
