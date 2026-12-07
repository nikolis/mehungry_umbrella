defmodule Mehungry.Repo.Migrations.AddAddedByIdToUserMeals do
  use Ecto.Migration

  # Who put the meal on the calendar: the person themselves or their
  # nutritionist. Lets the nutritionist's client calendar tell what the client
  # logged apart from what was prescribed. Nil for meals that predate it.
  def change do
    alter table(:history_user_meals) do
      add :added_by_id, references(:users, on_delete: :nilify_all)
    end
  end
end
