defmodule Mehungry.Repo.Migrations.AddNutritionistTrialUsedAtToUserSubscriptions do
  use Ecto.Migration

  # Stamped the first time a user activates the nutritionist ("pro") tier through
  # Stripe, so the 30-day free month is granted once per user, ever.
  def change do
    alter table(:user_subscriptions) do
      add :nutritionist_trial_used_at, :naive_datetime
    end
  end
end
