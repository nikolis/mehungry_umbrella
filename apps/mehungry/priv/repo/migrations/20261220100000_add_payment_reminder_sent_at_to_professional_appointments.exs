defmodule Mehungry.Repo.Migrations.AddPaymentReminderSentAtToProfessionalAppointments do
  use Ecto.Migration

  # When the nutritionist last emailed the client a reminder that this session
  # has no payment on record (outside review C-6). Separate from
  # `reminder_sent_at`, which belongs to the 24-hour appointment reminder.
  def change do
    alter table(:professional_appointments) do
      add :payment_reminder_sent_at, :utc_datetime
    end
  end
end
