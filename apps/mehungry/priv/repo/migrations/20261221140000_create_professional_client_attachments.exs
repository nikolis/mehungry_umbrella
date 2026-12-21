defmodule Mehungry.Repo.Migrations.CreateProfessionalClientAttachments do
  use Ecto.Migration

  # Documents a nutritionist attaches to a client file (outside review D-1):
  # lab results, referrals and other PDFs or images, kept in the private
  # bucket. A new table only, so code that does not know it keeps working
  # during a rolling deploy.
  def change do
    create table(:professional_client_attachments) do
      add :professional_client_id,
          references(:professional_clients, on_delete: :delete_all),
          null: false

      add :professional_id, references(:users, on_delete: :delete_all), null: false
      add :title, :string, null: false
      add :kind, :string, null: false, default: "other"
      add :document_date, :date
      # A private-bucket key, never a URL.
      add :storage_key, :string, null: false
      add :content_type, :string, null: false
      add :byte_size, :integer, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:professional_client_attachments, [:professional_client_id, :inserted_at])
    create index(:professional_client_attachments, [:professional_id])
    create unique_index(:professional_client_attachments, [:storage_key])
  end
end
