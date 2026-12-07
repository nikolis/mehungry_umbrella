defmodule Mehungry.Repo.Migrations.AddMealGroupIdToUserMeals do
  use Ecto.Migration

  # Meals a nutritionist put on several days of a week as one group ("Chicken
  # Salad, Lunch, Mon Wed Fri"). The group has no row of its own: its meals
  # share this id, and its slot, week and days are read from them.
  def change do
    alter table(:history_user_meals) do
      add :meal_group_id, :uuid
    end

    create index(:history_user_meals, [:meal_group_id])
  end
end
