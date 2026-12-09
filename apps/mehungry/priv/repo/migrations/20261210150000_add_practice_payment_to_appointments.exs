defmodule Mehungry.Repo.Migrations.AddPracticePaymentToAppointments do
  @moduledoc """
  Worklist 6-F: a payment taken at the practice (cash / card / transfer, or no
  charge) recorded on the session itself. Earnings counted only Stripe, so with
  online payments off it always showed €0.
  """
  use Ecto.Migration

  def change do
    alter table(:professional_appointments) do
      add :practice_amount_cents, :integer
      add :practice_payment_method, :string
      # UTC, like the other timestamps on this table. Nil = not paid yet.
      add :practice_paid_at, :naive_datetime
    end

    create index(:professional_appointments, [:professional_id, :practice_paid_at])
  end
end
