defmodule Mehungry.Repo.Migrations.AddCancellationPolicy do
  use Ecto.Migration

  # Outside review D-12: each nutritionist picks one of a fixed set of
  # cancellation rules; a booking keeps the hours it was made under.
  # Additive only, safe for a rolling deploy: old code ignores the columns, a
  # profile it inserts gets the default, and an appointment it inserts has no
  # snapshot and so follows the platform rule (what that code displayed).
  def change do
    alter table(:professional_profiles) do
      add :cancellation_policy, :string, null: false, default: "standard"
    end

    alter table(:professional_appointments) do
      add :cancel_full_refund_hours, :integer
      add :cancel_half_refund_hours, :integer
    end
  end
end
