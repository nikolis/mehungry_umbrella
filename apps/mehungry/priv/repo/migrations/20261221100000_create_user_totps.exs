defmodule Mehungry.Repo.Migrations.CreateUserTotps do
  use Ecto.Migration

  # Two-step login (outside review D-9): one authenticator-app secret per user.
  # A new table only, so code that does not know it keeps working during a
  # rolling deploy. Two-step login is on only once `confirmed_at` is set.
  def change do
    create table(:user_totps) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :secret, :binary, null: false
      add :confirmed_at, :utc_datetime
      add :last_used_at, :utc_datetime
      # [%{id, hashed_code, used_at}] — SHA-256 of each one-time recovery code.
      add :recovery_codes, :jsonb, null: false, default: "[]"

      timestamps(type: :utc_datetime)
    end

    create unique_index(:user_totps, [:user_id])
  end
end
