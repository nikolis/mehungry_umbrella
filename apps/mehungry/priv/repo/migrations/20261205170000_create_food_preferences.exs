defmodule Mehungry.Repo.Migrations.CreateFoodPreferences do
  use Ecto.Migration

  # Food preferences, allergens, fasting and kitchen, asked at onboarding and
  # editable on the profile; read by the AI meal planners and shown to a
  # connected nutritionist. See docs/features/food_preferences.md.
  def change do
    # The admin-curated list of foods people mark (love / willing to try / never).
    create table(:preference_foods) do
      add :group, :string, null: false
      add :label_en, :string, null: false
      add :label_el, :string, null: false
      add :emoji, :string
      add :ingredient_id, references(:ingredients, on_delete: :nilify_all)
      # Words (EN + EL stems) a "never" removes from plans, matched at word starts.
      add :match_terms, {:array, :string}, null: false, default: []
      add :position, :integer, null: false, default: 0
      add :active, :boolean, null: false, default: true

      timestamps()
    end

    create index(:preference_foods, [:group, :position])

    # One row per food a person marked; "fine" is the absence of a row.
    create table(:user_food_preferences) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :preference_food_id, references(:preference_foods, on_delete: :delete_all), null: false
      add :level, :string, null: false

      timestamps()
    end

    create unique_index(:user_food_preferences, [:user_id, :preference_food_id])

    alter table(:user_profiles) do
      add :allergens, {:array, :string}, null: false, default: []
      add :intolerances, {:array, :string}, null: false, default: []
      add :intolerance_note, :string
      add :fasting, :string, null: false, default: "none"
      add :cooking_time, :string
      add :budget, :string
      add :who_cooks, :string
      # Set the first time the person saves any of the above (nil = never filled).
      add :food_preferences_updated_at, :utc_datetime
    end

    # A nutritionist's own limits / notes on a client's food preferences. Never
    # the client's data: the client's answers are read-only to the nutritionist.
    create table(:client_food_preference_notes) do
      add :professional_client_id, references(:professional_clients, on_delete: :delete_all),
        null: false

      add :professional_id, references(:users, on_delete: :delete_all), null: false
      add :preference_food_id, references(:preference_foods, on_delete: :nilify_all)
      add :kind, :string, null: false, default: "note"
      add :text, :string

      timestamps()
    end

    create index(:client_food_preference_notes, [:professional_client_id])
  end
end
