defmodule Mehungry.Repo.Migrations.CreateReferenceDishRecipes do
  @moduledoc """
  Worklist 6-B: one row per dish of the reference list
  (`priv/reference_dishes/greek.json`) — the recipe generated from its
  reference page and where it stands (generating → pending_review →
  approved / rejected, or failed).
  """
  use Ecto.Migration

  def change do
    create table(:reference_dish_recipes) do
      add :dish_key, :string, null: false
      add :group, :string, null: false
      add :reference_url, :text, null: false
      add :status, :string, null: false, default: "generating"
      add :error, :text
      add :recipe_id, references(:recipes, on_delete: :nilify_all)
      add :source_title, :string
      add :source_ingredients, {:array, :text}, null: false, default: []
      add :check_issues, {:array, :string}, null: false, default: []
      add :reviewed_by_id, references(:users, on_delete: :nilify_all)
      add :reviewed_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:reference_dish_recipes, [:dish_key])
  end
end
