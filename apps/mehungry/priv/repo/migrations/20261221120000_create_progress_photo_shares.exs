defmodule Mehungry.Repo.Migrations.CreateProgressPhotoShares do
  use Ecto.Migration

  # Progress photos a client chose to share with their nutritionist (outside
  # review D-4): one row per photo and nutritionist. A new table only, so code
  # that does not know it keeps working during a rolling deploy.
  def change do
    create table(:progress_photo_shares) do
      add :progress_photo_id, references(:progress_photos, on_delete: :delete_all), null: false
      add :professional_id, references(:users, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false

      timestamps(updated_at: false, type: :utc_datetime)
    end

    create unique_index(:progress_photo_shares, [:progress_photo_id, :professional_id])
    create index(:progress_photo_shares, [:user_id])
    create index(:progress_photo_shares, [:professional_id, :user_id])
  end
end
