defmodule Mehungry.Repo.Migrations.AddArchiveFieldsToProfessionalClients do
  use Ecto.Migration

  # Past clients (worklist P2-04): when a nutritionist and client disconnect, the
  # nutritionist keeps the file read-only. `archived_at` records when that
  # happened; `deletion_requested_at` when the client asked for it to be deleted.
  def change do
    alter table(:professional_clients) do
      add :archived_at, :utc_datetime
      add :deletion_requested_at, :utc_datetime
    end
  end
end
