defmodule Mehungry.Repo.Migrations.CreateNutritionistPlanDrafts do
  use Ecto.Migration

  # An AI meal-plan draft a nutritionist generated for a client. It stays here,
  # invisible to the client, until the nutritionist approves it onto the client's
  # calendar or discards it.
  def change do
    create table(:nutritionist_plan_drafts) do
      add :professional_id, references(:users, on_delete: :delete_all), null: false
      add :client_id, references(:users, on_delete: :delete_all), null: false
      add :start_date, :date, null: false
      add :mode, :string, null: false, default: "fill_gaps"
      add :entries, {:array, :map}, null: false, default: []
      add :summary, :text
      add :status, :string, null: false, default: "pending"
      add :approved_at, :utc_datetime
      add :meals_created, :integer

      timestamps()
    end

    create index(:nutritionist_plan_drafts, [:client_id])

    # At most one draft awaiting review per nutritionist + client.
    create unique_index(:nutritionist_plan_drafts, [:professional_id, :client_id],
             where: "status = 'pending'",
             name: :nutritionist_plan_drafts_one_pending
           )
  end
end
