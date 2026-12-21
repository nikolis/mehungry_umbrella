defmodule Mehungry.Repo.Migrations.AddFollowUpReminders do
  use Ecto.Migration

  # Follow-up reminders (outside review D-7): three settings a nutritionist turns
  # on, and the stamps that make each reminder go out once. Nullable columns and
  # one boolean with a default only, so code that does not know them keeps
  # working during a rolling deploy.
  def change do
    alter table(:professional_profiles) do
      # Hours after a session to remind about its visit note; nil = off.
      add :note_reminder_hours, :integer
      # Days without logging before a client is nudged; nil = off.
      add :logging_nudge_days, :integer
      add :quiet_digest_enabled, :boolean, default: false, null: false
      add :quiet_digest_sent_at, :utc_datetime
    end

    alter table(:professional_appointments) do
      add :note_reminder_sent_at, :utc_datetime
    end

    alter table(:tutor_client_assignments) do
      add :logging_nudge_sent_at, :utc_datetime
    end
  end
end
