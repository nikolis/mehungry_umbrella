defmodule Mehungry.Repo.Migrations.CreateProfessionalClientPackages do
  use Ecto.Migration

  # A package a client bought from a nutritionist, and the sessions counted
  # against it (outside review C-4). New table + one nullable column: old code
  # running against the new schema ignores both. No backfill — packages paid
  # before this are added by hand on the client file.
  def change do
    create table(:professional_client_packages) do
      add :professional_id, references(:users, on_delete: :delete_all), null: false
      add :client_id, references(:users, on_delete: :delete_all), null: false
      add :professional_service_id, references(:professional_services, on_delete: :nilify_all)
      # The session whose payment bought the package; nil = added by hand.
      add :appointment_id, references(:professional_appointments, on_delete: :delete_all)
      add :name, :string, null: false
      add :sessions_total, :integer, null: false

      timestamps()
    end

    create constraint(:professional_client_packages, :sessions_total_positive,
             check: "sessions_total > 0"
           )

    create index(:professional_client_packages, [:professional_id, :client_id])

    create unique_index(:professional_client_packages, [:appointment_id],
             where: "appointment_id IS NOT NULL"
           )

    alter table(:professional_appointments) do
      add :client_package_id,
          references(:professional_client_packages, on_delete: :nilify_all)
    end

    create index(:professional_appointments, [:client_package_id])
  end
end
