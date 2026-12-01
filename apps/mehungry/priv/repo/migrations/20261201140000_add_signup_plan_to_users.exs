defmodule Mehungry.Repo.Migrations.AddSignupPlanToUsers do
  use Ecto.Migration

  # The plan a visitor signed up for ("pro" from /register?plan=pro). Held on
  # the user so the intent survives confirming the email in another browser;
  # cleared on the first sign-in.
  def change do
    alter table(:users) do
      add :signup_plan, :string
    end
  end
end
