defmodule Mehungry.Repo.Migrations.AddRecipeQualityFilter do
  use Ecto.Migration

  # The recipe filter (Mehungry.Food.RecipeQuality): a saved entry that is not really
  # a recipe is kept private and gets no cover image. `quality_status` holds the
  # verdict (nil = unchecked), `quality_checked_at` stamps every recipe whose verdict
  # is final so an admin sweep always terminates; the run table tracks one
  # "Run recipe filter" click on /professional/recipes (Oban-UI-connected pattern).
  def change do
    alter table(:recipes) do
      add :quality_status, :string
      add :quality_reasons, {:array, :string}, null: false, default: []
      add :quality_note, :text
      add :quality_checked_at, :utc_datetime
    end

    create index(:recipes, [:quality_status])

    create table(:recipe_quality_runs) do
      add :status, :string, null: false, default: "pending"
      add :processed, :integer, null: false, default: 0
      add :failed_count, :integer, null: false, default: 0
      add :total, :integer, null: false, default: 0
      add :error, :text
      add :started_at, :utc_datetime
      add :completed_at, :utc_datetime

      timestamps()
    end
  end
end
