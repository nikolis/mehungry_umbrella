defmodule Mehungry.Repo.Migrations.AddClientChangedAtToUserMeals do
  use Ecto.Migration

  # When the client last changed a meal their nutritionist put on their
  # calendar (worklist 8-D). Nil for every other meal.
  def change do
    alter table(:history_user_meals) do
      add :client_changed_at, :naive_datetime
    end
  end
end
