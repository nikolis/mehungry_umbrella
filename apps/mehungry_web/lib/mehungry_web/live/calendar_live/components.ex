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
    />
    """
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
  def recipe_picker(recipes) do
    {
      Enum.map(recipes, &{Integer.to_string(&1.id), &1.title}),
      Map.new(recipes, fn r ->
        {Integer.to_string(r.id),
         %{image_url: r.list_image_url || r.image_url, subtitle: recipe_subtitle(r)}}
      end)
    }
  end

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
