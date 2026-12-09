defmodule MehungryWeb.CalendarLive.Components do
  use MehungryWeb, :live_component
  import MehungryWeb.CoreComponents

  embed_templates("components/*")

  def recipe_user_meal_render(assigns) do
    assigns = assign(assigns, :deleted, Phoenix.HTML.Form.input_value(assigns.f, :delete) == true)

    ~H"""
    <.recipe_user_meal
      f={assigns.f}
      recipe_ids={assigns.recipe_ids}
      recipes={assigns.recipes}
      recipe_items={assigns.recipe_items}
      recipe_meta={assigns.recipe_meta}
      mode={@mode}
      myself={@myself}
      parent_component={assigns.parent_component}
      deleted={assigns.deleted}
      adapt_meal_id={assigns[:adapt_meal_id]}
    />
    """
  end

  def ingredient_user_meal_render(assigns) do
    assigns = assign(assigns, :deleted, Phoenix.HTML.Form.input_value(assigns.f, :delete) == true)

    ~H"""
    <.ingredient_user_meal
      f={assigns.f}
      recipe_ids={assigns.recipe_ids}
      recipes={assigns.recipes}
      mode={@mode}
      myself={@myself}
      unit_options={@unit_options}
      current_user_id={assigns.current_user_id}
      current_language={Map.get(assigns, :current_language, "en")}
      parent_component={assigns.parent_component}
      deleted={assigns.deleted}
      kcal={Map.get(assigns, :kcal)}
    />
    """
  end

  # A number field with its label above it. The shared `<.input>` floats its
  # label over the box's top edge, where it overlapped the border.
  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :rest, :global, include: ~w(min max step)

  def meal_number_input(assigns) do
    ~H"""
    <label for={@field.id} class="block text-xs text-parchment-dim mb-1">{@label}</label>
    <input
      type="number"
      id={@field.id}
      name={@field.name}
      value={display_number(@field.value)}
      inputmode="decimal"
      class={[
        "w-full px-3 py-2 bg-ink border rounded-lg text-parchment text-sm focus:outline-none focus:border-paprika",
        if(@field.errors != [], do: "border-rose-500", else: "border-line")
      ]}
      {@rest}
    />
    <p
      :for={msg <- Enum.map(@field.errors, &MehungryWeb.CoreComponents.translate_error/1)}
      class="mt-1 text-xs text-rose-500"
    >
      {msg}
    </p>
    """
  end

  # 100.0 → "100", 1.5 → "1.5": quantities are floats in the schema.
  defp display_number(v) when is_float(v) and v == trunc(v), do: Integer.to_string(trunc(v))
  defp display_number(v), do: Phoenix.HTML.Form.normalize_value("number", v)

  # "≈ 389 kcal" for what this row has the person eat: kcal per serving of the
  # chosen recipe × portions eaten. Nil until a recipe and a number are set.
  def eaten_kcal(recipes, recipe_id, portions) do
    with id when id not in [nil, ""] <- recipe_id,
         {id, ""} <- Integer.parse(to_string(id)),
         %{} = recipe <- Enum.find(recipes, &(&1.id == id)),
         kcal when is_number(kcal) <- Mehungry.AI.Agents.MealPlanCore.per_serving_calories(recipe),
         {n, _} <- Float.parse(to_string(portions)),
         true <- n > 0 do
      round(kcal * n)
    else
      _ -> nil
    end
  end

  # Compact one-line summary under a recipe's title in the meal dialog's recipe
  # picker: kcal per serving · total time · servings · cuisine. Each part is
  # dropped when unknown (a missing time is never shown as "0 min").
  def recipe_subtitle(recipe) do
    [recipe_kcal(recipe), recipe_time(recipe), recipe_servings(recipe), recipe_cuisine(recipe)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  # The picker's items and their thumbnails/subtitles, built once per dialog.
  def recipe_picker(recipes, warnings \\ %{}, locale \\ "en") do
    titles = recipe_titles(recipes)
    shown = &(get_in(titles, [&1.id, locale]) || &1.title)

    {
      Enum.map(recipes, &{Integer.to_string(&1.id), shown.(&1)}),
      Map.new(recipes, fn r ->
        {Integer.to_string(r.id),
         %{
           image_url: r.list_image_url || r.image_url,
           subtitle: recipe_subtitle(r),
           macros: recipe_macros(r),
           warning: allergy_warning(Map.get(warnings, r.id), locale),
           # The search also answers to the other language's title (6-B):
           # "φακές" finds "Lentil soup" in an English workspace and back.
           also: [r.title | Map.values(Map.get(titles, r.id, %{}))] -- [shown.(r)]
         }}
      end)
    }
  end

  # recipe id => %{"en" => title, "el" => title} from the stored translations.
  defp recipe_titles([]), do: %{}

  defp recipe_titles(recipes) do
    ids = Enum.map(recipes, & &1.id)

    for locale <- Mehungry.Languages.Locale.locales(),
        {id, translation} <- Mehungry.Food.Localization.load_recipe_translations_map(ids, locale),
        is_binary(translation.title) and translation.title != "",
        reduce: %{} do
      acc ->
        Map.update(
          acc,
          id,
          %{locale => translation.title},
          &Map.put(&1, locale, translation.title)
        )
    end
  end

  # "⚠ Contains: Peanuts, kiwi" for a recipe holding the client's allergies (6-A).
  defp allergy_warning(nil, _locale), do: nil

  defp allergy_warning(codes, locale) do
    names =
      Enum.map_join(codes, ", ", fn code ->
        if code in (Mehungry.Food.Allergens.codes() ++ Mehungry.Food.Allergens.intolerance_codes()),
          do: Mehungry.Food.Allergens.label(code, locale),
          else: code
      end)

    "⚠ " <> gettext("Contains: %{allergens}", allergens: names)
  end

  # "P 14 g · C 6 g · F 8 g per serving": a nutritionist picks by macros, not
  # only by energy. Same numbers as the macro adapter's "Original" column.
  defp recipe_macros(recipe) do
    case Mehungry.Food.MacroAdapter.per_serving_macros(recipe) do
      %{kcal: k} = m when k > 0 -> macro_text(m) <> " " <> gettext("per serving")
      _ -> nil
    end
  end

  @doc """
  "P 14 g · C 6 g · F 8 g" from `%{protein_g, carbs_g, fat_g}` (rounded grams).
  """
  def macro_text(%{protein_g: p, carbs_g: c, fat_g: f}),
    do: gettext("P %{p} g · C %{c} g · F %{f} g", p: round(p), c: round(c), f: round(f))

  defp recipe_kcal(recipe) do
    case Mehungry.AI.Agents.MealPlanCore.per_serving_calories(recipe) do
      nil -> nil
      kcal -> gettext("%{kcal} kcal/serving", kcal: kcal)
    end
  end

  defp recipe_time(recipe) do
    case Mehungry.Food.total_time_minutes(recipe) do
      nil -> nil
      min -> gettext("%{min} min", min: min)
    end
  end

  defp recipe_servings(%{servings: n}) when is_integer(n) and n > 0,
    do: ngettext("1 serving", "%{count} servings", n)

  defp recipe_servings(_), do: nil

  defp recipe_cuisine(%{cousine: c}) when is_binary(c) and c != "", do: c
  defp recipe_cuisine(_), do: nil

  def is_open(action, invocations) do
    case action do
      :new ->
        "is-open"

      _ ->
        if invocations > 1 do
          "is-closing"
        else
          "is-closed"
        end
    end
  end
end
