defmodule Mehungry.Repo.Migrations.AddStrengthToClientFoodNotes do
  use Ecto.Migration

  # An "avoid" food note is hard (enforced like an allergy) or soft (the AI
  # avoids it, hand edits warn) — worklist 8-G. Nil for limits and notes.
  def change do
    alter table(:client_food_preference_notes) do
      add :strength, :string
    end
  end
end
