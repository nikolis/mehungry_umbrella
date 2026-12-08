defmodule MehungryWeb.Api.V1.RecipeAdaptJSON do
  @moduledoc "Serializes a `Food.MacroAdapter` adaptation (spec §4, Adapt a recipe to macros)."

  def adaptation(a) do
    %{
      recipe_id: a.recipe_id,
      servings: a.servings,
      target: %{
        kcal: round(a.target.kcal),
        protein_pct: round(a.target.protein_pct),
        carbs_pct: round(a.target.carbs_pct),
        fat_pct: round(a.target.fat_pct)
      },
      target_macros: macros(a.target_macros),
      original: macros(a.original),
      adapted: macros(a.adapted),
      fit: Atom.to_string(a.fit),
      notes: Enum.map(a.notes, &Atom.to_string/1),
      ingredients: Enum.map(a.ingredients, &ingredient/1)
    }
  end

  defp macros(m) do
    %{energy_kcal: m.kcal, protein_g: m.protein_g, carbs_g: m.carbs_g, fat_g: m.fat_g}
  end

  defp ingredient(i) do
    %{
      recipe_ingredient_id: i.recipe_ingredient_id,
      ingredient_id: i.ingredient_id,
      name: i.name,
      unit: i.unit,
      component_name: i.component_name,
      old_quantity: i.old_quantity,
      new_quantity: i.new_quantity,
      factor: i.factor,
      old_grams_per_serving: i.old_grams_per_serving,
      new_grams_per_serving: i.new_grams_per_serving,
      adjustable: i.adjustable,
      locked: i.locked,
      changed: i.changed
    }
  end
end
