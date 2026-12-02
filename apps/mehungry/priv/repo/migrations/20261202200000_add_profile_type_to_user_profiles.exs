defmodule Mehungry.Repo.Migrations.AddProfileTypeToUserProfiles do
  use Ecto.Migration

  # "normal" (the default) or "content_creator": the person's own choice of how
  # their profile works for them. A content creator's Created tab is the posting
  # ledger; a normal profile keeps the card grid.
  def change do
    alter table(:user_profiles) do
      add :profile_type, :string, null: false, default: "normal"
    end
  end
end
