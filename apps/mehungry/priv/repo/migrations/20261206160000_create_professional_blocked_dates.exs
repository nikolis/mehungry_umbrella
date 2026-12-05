defmodule Mehungry.Repo.Migrations.CreateProfessionalBlockedDates do
  use Ecto.Migration

  # P2-08 — a nutritionist's own days off (holidays, leave, a conference): no
  # slots are offered on any date in [starts_on, ends_on]. Public holidays are
  # computed (`Professionals.Holidays`), not stored here.
  def change do
    create table(:professional_blocked_dates) do
      add :professional_id, references(:users, on_delete: :delete_all), null: false
      add :starts_on, :date, null: false
      add :ends_on, :date, null: false
      add :reason, :string

      timestamps()
    end

    create index(:professional_blocked_dates, [:professional_id, :ends_on])

    create constraint(:professional_blocked_dates, :ends_on_not_before_starts_on,
             check: "ends_on >= starts_on"
           )
  end
end
