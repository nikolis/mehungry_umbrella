defmodule Mehungry.Repo.Migrations.AddClientRescheduleToProfessionalAppointments do
  use Ecto.Migration

  # A client can move their own upcoming appointment (outside review C-5):
  # how many times they have, and when they last did — the moment the
  # nutritionist's 48-hour answer window restarts from.
  def change do
    alter table(:professional_appointments) do
      add :client_reschedule_count, :integer, null: false, default: 0
      add :client_rescheduled_at, :naive_datetime
    end
  end
end
