defmodule Mehungry.Repo.Migrations.GreekExchangeMeasures do
  use Ecto.Migration

  # Worklist 7-C, the standard exchange list's existing rows (practice
  # overrides live in exchange_food_overrides and are left alone):
  #   * milk group at household portions — a pot (200 g) of yogurt, a glass
  #     (250 ml) of milk or kefir — instead of 12 g carbohydrate;
  #   * Greek measures in cups dropped (the list then shows grams), except raw
  #     leafy vegetables, where "1 φλιτζάνι" is the convention (5-G);
  #   * 2% milk named as Greek milk is sold.
  # Foods new to the starter list (strained yogurt, lactose-free milk) come with
  # "Load starter list" on /professional/exchange-foods.
  def up do
    execute("""
    UPDATE exchange_foods AS f
    SET portion_g = 200, measure_en = '1 pot', measure_el = '1 κεσεδάκι', updated_at = now()
    FROM ingredients AS i
    WHERE i.id = f.ingredient_id AND f."group" = 'milk' AND i.name ILIKE 'Yogurt,%'
    """)

    execute("""
    UPDATE exchange_foods AS f
    SET portion_g = 250, measure_en = '1 glass', measure_el = '1 ποτήρι',
        updated_at = now()
    FROM ingredients AS i
    WHERE i.id = f.ingredient_id AND f."group" = 'milk'
      AND (i.name ILIKE 'Milk,%' OR i.name ILIKE 'Kefir%')
    """)

    execute("""
    UPDATE exchange_foods AS f SET measure_el = NULL, updated_at = now()
    FROM ingredients AS i
    WHERE i.id = f.ingredient_id AND f.measure_el ILIKE '%φλιτζ%'
      AND NOT (f."group" = 'vegetables'
               AND (i.name ILIKE 'Spinach, raw%' OR i.name ILIKE 'Lettuce,%raw%'
                    OR i.name ILIKE 'Arugula, raw%' OR i.name ILIKE 'Kale, raw%'))
    """)

    execute("""
    UPDATE exchange_foods SET name_el = 'Γάλα ημιαποβουτυρωμένο', updated_at = now()
    WHERE "group" = 'milk' AND name_el = 'Γάλα 2%'
    """)
  end

  def down, do: :ok
end
