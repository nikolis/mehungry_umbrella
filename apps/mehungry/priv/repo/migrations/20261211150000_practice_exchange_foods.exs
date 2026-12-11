defmodule Mehungry.Repo.Migrations.PracticeExchangeFoods do
  use Ecto.Migration

  # A practice adds and removes exchange foods in its own overrides (8-G):
  # a food with a professional_id is that practice's own (seen only on its
  # lists); a hidden override takes a standard food off its lists.
  def change do
    alter table(:exchange_foods) do
      add :professional_id, references(:users, on_delete: :delete_all)
    end

    drop unique_index(:exchange_foods, [:ingredient_id, :group])

    create unique_index(:exchange_foods, [:ingredient_id, :group],
             where: "professional_id IS NULL",
             name: :exchange_foods_standard_unique
           )

    create unique_index(:exchange_foods, [:professional_id, :ingredient_id, :group],
             where: "professional_id IS NOT NULL",
             name: :exchange_foods_practice_unique
           )

    alter table(:exchange_food_overrides) do
      add :hidden, :boolean, default: false, null: false
    end
  end
end
