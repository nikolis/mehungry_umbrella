defmodule Mehungry.Repo.Migrations.CreateNutritionistSentPlans do
  use Ecto.Migration

  # Plan history (outside review D-5): a copy of the week a nutritionist sent to
  # a client, taken when it is sent (an approved draft, or "Send to client").
  # Additive only — code that does not know the table or the new draft column
  # keeps working (it just writes no history).
  def change do
    create table(:nutritionist_sent_plans) do
      add :professional_id, references(:users, on_delete: :delete_all), null: false
      add :client_id, references(:users, on_delete: :delete_all), null: false
      # The Monday of the week that was sent.
      add :start_date, :date, null: false
      add :sent_at, :utc_datetime, null: false
      # "draft" (an approved draft) | "calendar" ("Send to client").
      add :source, :string, null: false
      add :plan_draft_id, references(:nutritionist_plan_drafts, on_delete: :nilify_all)
      add :meals_count, :integer, null: false, default: 0
      add :entries, {:array, :map}, null: false, default: []

      timestamps()
    end

    create index(:nutritionist_sent_plans, [:professional_id, :client_id, :sent_at])
    create index(:nutritionist_sent_plans, [:client_id])

    # A draft made by reopening a sent week (not written by the AI).
    alter table(:nutritionist_plan_drafts) do
      add :reopened_from_id, references(:nutritionist_sent_plans, on_delete: :nilify_all)
    end
  end
end
