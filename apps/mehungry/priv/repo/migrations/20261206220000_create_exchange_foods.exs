defmodule Mehungry.Repo.Migrations.CreateExchangeFoods do
  use Ecto.Migration

  # Exchange lists (ισοδύναμα), worklist Phase 4: the foods of each exchange
  # group with the portion that makes one exchange, and each client's daily
  # number of exchanges per group.
  def change do
    create table(:exchange_foods) do
      add(:ingredient_id, references(:ingredients, on_delete: :delete_all), null: false)
      add(:group, :string, null: false)
      add(:portion_g, :float, null: false)
      # A short, client-friendly name ("Lentils, cooked" / "Φακές, βρασμένες");
      # the ingredient's own name is the fallback.
      add(:name_en, :string)
      add(:name_el, :string)
      add(:measure_en, :string)
      add(:measure_el, :string)
      add(:position, :integer, null: false, default: 0)
      timestamps()
    end

    create(unique_index(:exchange_foods, [:ingredient_id, :group]))
    create(index(:exchange_foods, [:group, :position]))

    alter table(:professional_clients) do
      add(:exchange_plan, :map, null: false, default: %{})
    end
  end
end
