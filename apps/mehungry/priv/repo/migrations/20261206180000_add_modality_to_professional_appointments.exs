defmodule Mehungry.Repo.Migrations.AddModalityToProfessionalAppointments do
  use Ecto.Migration

  # P2-09 — whether an appointment is in person (at the office) or online (a
  # video call). Nullable: older rows are read as online when they carry a
  # meeting link (`Appointment.modality/1`).
  def change do
    alter table(:professional_appointments) do
      add(:modality, :string)
    end
  end
end
