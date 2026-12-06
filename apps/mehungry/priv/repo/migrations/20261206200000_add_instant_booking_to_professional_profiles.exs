defmodule Mehungry.Repo.Migrations.AddInstantBookingToProfessionalProfiles do
  use Ecto.Migration

  # Worklist Phase 4 (7): a returning client's free booking can be confirmed
  # straight away, when the nutritionist turns this on. Off by default.
  def change do
    alter table(:professional_profiles) do
      add(:instant_booking_returning, :boolean, null: false, default: false)
    end
  end
end
