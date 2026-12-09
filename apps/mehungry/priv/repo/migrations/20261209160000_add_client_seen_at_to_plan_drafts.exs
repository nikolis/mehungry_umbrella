defmodule Mehungry.Repo.Migrations.AddClientSeenAtToPlanDrafts do
  use Ecto.Migration

  # Worklist 5-J: when the client first opened the week of an approved draft
  # on their calendar (web or app) — "Sent … · Seen …" on the nutritionist's
  # Plan.
  def change do
    alter table(:nutritionist_plan_drafts) do
      add :client_seen_at, :utc_datetime
    end
  end
end
