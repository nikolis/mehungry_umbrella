defmodule Mehungry.Repo.Migrations.AddCalendarLookupIndexes do
  @moduledoc """
  Foreign-key indexes the calendar reads lean on but never got.

  - `ingredient_nutrients.ingredient_id` — every ingredient→nutrients preload
    and the calendar's `recipes_missing` check filter on it; without the index
    each lookup scans the USDA-sized table.
  - `history_consume_recipe_user_meals.{recipe_user_meal_id, user_meal_id}` —
    preloaded with every calendar week and checked by `replace_meal_recipe`.

  Built `concurrently` so the tables stay writable during the deploy, and with
  `if_not_exists` in case an index was ever added by hand in production.
  """
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    create_if_not_exists index(:ingredient_nutrients, [:ingredient_id], concurrently: true)

    create_if_not_exists index(:history_consume_recipe_user_meals, [:recipe_user_meal_id],
                           concurrently: true
                         )

    create_if_not_exists index(:history_consume_recipe_user_meals, [:user_meal_id],
                           concurrently: true
                         )
  end
end
