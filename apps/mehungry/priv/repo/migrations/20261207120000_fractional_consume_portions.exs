defmodule Mehungry.Repo.Migrations.FractionalConsumePortions do
  use Ecto.Migration

  # A nutritionist's most common instruction is half a portion, so how much of a
  # recipe is eaten at a meal may be fractional (0.5, 1.5) — on the planned meal
  # and on the "I ate this" consumption rows that copy it. How much is cooked
  # stays a whole number.
  @tables [:history_recipe_user_meals, :history_consume_recipe_user_meals]

  def up do
    for table <- @tables do
      alter table(table) do
        modify :consume_portions, :float
      end
    end
  end

  def down do
    for table <- @tables do
      execute "UPDATE #{table} SET consume_portions = round(consume_portions)"

      alter table(table) do
        modify :consume_portions, :integer
      end
    end
  end
end
