defmodule Mehungry.Repo.Migrations.AddSwapToHistoryIngredientUserMeals do
  use Ecto.Migration

  # Client swaps (outside review D-11): a food the nutritionist planned that the
  # client swapped for an equivalent from the exchange lists keeps what was
  # planned. Two nullable columns only, so code that does not know them keeps
  # working during a rolling deploy.
  def change do
    alter table(:history_ingredient_user_meals) do
      add :swapped_from, :map
      add :swapped_at, :naive_datetime
    end
  end
end
