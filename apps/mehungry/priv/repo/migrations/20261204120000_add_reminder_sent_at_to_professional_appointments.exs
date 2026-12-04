defmodule Mehungry.Repo.Migrations.AddReminderSentAtToProfessionalAppointments do
  use Ecto.Migration

  # When the 24-hour reminder for a confirmed appointment went out (both sides).
  # Nil until sent; cleared when the appointment is moved, so the new time gets
  # its own reminder. See Mehungry.ObanWorkers.AppointmentReminderWorker.
  def change do
    alter table(:professional_appointments) do
      add :reminder_sent_at, :utc_datetime
    end

    create index(:professional_appointments, [:scheduled_at],
             where: "status = 'accepted' AND reminder_sent_at IS NULL",
             name: :professional_appointments_reminder_due_index
           )
  end
end
