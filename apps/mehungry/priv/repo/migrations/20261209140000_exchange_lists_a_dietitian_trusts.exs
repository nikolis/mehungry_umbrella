defmodule Mehungry.Repo.Migrations.ExchangeListsADietitianTrusts do
  use Ecto.Migration

  # Worklist 5-G.
  #   * exchange_food_overrides — a practice's own portion / measure for a food
  #     ("reset to standard" deletes the row);
  #   * professional_clients.exchange_meals — the day's exchanges split per meal;
  #   * the standard list's conventional portions: cheese as a meat exchange is
  #     30 g, raw leafy vegetables are 1 cup raw (not their carbohydrate), two
  #     walnut halves were half an exchange.
  def up do
    create table(:exchange_food_overrides) do
      add :professional_id, references(:users, on_delete: :delete_all), null: false
      add :exchange_food_id, references(:exchange_foods, on_delete: :delete_all), null: false
      add :portion_g, :float
      add :measure_en, :string
      add :measure_el, :string

      timestamps()
    end

    create unique_index(:exchange_food_overrides, [:professional_id, :exchange_food_id])

    alter table(:professional_clients) do
      add :exchange_meals, :map, null: false, default: %{}
    end

    flush()

    execute("""
    UPDATE exchange_foods AS f SET portion_g = 30, updated_at = now()
    FROM ingredients AS i
    WHERE i.id = f.ingredient_id AND f."group" IN ('meat_medium', 'meat_high')
      AND i.name ILIKE 'Cheese,%' AND i.name NOT ILIKE '%cottage%' AND i.name NOT ILIKE '%ricotta%'
    """)

    for {pattern, grams} <- [
          {"Spinach, raw%", 30},
          {"Arugula, raw%", 20},
          {"Kale, raw%", 20},
          {"Lettuce,%raw%", 50}
        ] do
      execute("""
      UPDATE exchange_foods AS f
      SET portion_g = #{grams}, measure_en = '1 cup', measure_el = '1 φλιτζάνι', updated_at = now()
      FROM ingredients AS i
      WHERE i.id = f.ingredient_id AND f."group" = 'vegetables' AND i.name ILIKE '#{pattern}'
      """)
    end

    execute("""
    UPDATE exchange_foods AS f SET measure_en = '4 halves', measure_el = '4 μισά', updated_at = now()
    FROM ingredients AS i
    WHERE i.id = f.ingredient_id AND f."group" = 'fat' AND i.name ILIKE 'Nuts, walnuts%'
      AND f.measure_en = '2 halves'
    """)
  end

  def down do
    alter table(:professional_clients) do
      remove :exchange_meals
    end

    drop table(:exchange_food_overrides)
  end
end
