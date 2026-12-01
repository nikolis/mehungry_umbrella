defmodule MehungryWeb.RecipeSeo do
  @moduledoc """
  Shared SEO builders for recipe-detail pages.

  Every route that renders a single recipe (`/browse/:id`, `/home/:id`,
  `/show_recipe/:id`, …) canonicalizes to `/browse/:id`, but each should still
  emit the same rich meta description + schema.org `Recipe` JSON-LD so the page
  is self-describing if a crawler lands on it directly. That logic lives here
  once and is called from each LiveView rather than copied per surface.

  `assign/2` is the one-call entry point: it sets `:page_title`,
  `:page_seo_data` (→ canonical `/browse/:id`), `:page_description`, and
  `:recipe_jsonld`, which `head.html.heex` reads off `@conn.assigns` on the
  disconnected render.
  """

  use Gettext, backend: MehungryWeb.Gettext

  import Phoenix.Component, only: [assign: 3]

  @doc """
  Assigns the full recipe SEO bundle (title, seo data, description, JSON-LD)
  onto the socket for a given recipe.
  """
  def assign(socket, recipe) do
    title = gettext("%{title} — Instructions and Nutrition Facts", title: recipe.title)

    socket
    |> assign(:page_title, title)
    |> assign(:page_seo_data, %{
      title: title,
      img: recipe.image_url,
      id: Integer.to_string(recipe.id)
    })
    |> assign(:page_description, description(recipe))
    |> assign(:recipe_jsonld, jsonld(recipe, socket.assigns[:locale]))
    |> assign(:noindex, without_ingredients?(recipe))
  end

  @doc """
  True when a recipe's ingredients are loaded and there are none. Such a page
  has no ingredient list (and no `recipeIngredient`, which Google requires for
  Recipe rich results), so it is `noindex` and left out of the sitemap. This
  happened to AI-bot recipes saved without ingredients in Aug 2026. Always
  assigned (true or false) so a recipe patched in after a noindex search view
  doesn't inherit that flag.
  """
  def without_ingredients?(%{recipe_ingredients: ris}) when is_list(ris), do: ris == []
  def without_ingredients?(_), do: false

  @doc """
  A meta-description string for a recipe: its own description (or title) plus
  servings / cook-time, suffixed with the brand tag.
  """
  def description(recipe) do
    base =
      if is_binary(recipe.description) and String.length(recipe.description) > 10 and
           not hashtag_dump?(recipe.description) do
        String.slice(recipe.description, 0, 140)
      else
        # Many bot-authored recipes store their hashtag line as the description
        # ("#MushroomRisotto #RisottoRecipe #Cheese …"). That's keyword spam as a
        # meta snippet (and a poor AI-citation string), so fall back to a clean
        # constructed sentence. The hashtags still feed `keywords` in the JSON-LD.
        gettext("%{title} recipe", title: recipe.title)
      end

    extras = []

    extras =
      if recipe.servings && recipe.servings > 0,
        do: [servings_text(recipe.servings) | extras],
        else: extras

    extras =
      if recipe.cooking_time_lower_limit && recipe.cooking_time_lower_limit > 0,
        do: [gettext("ready in %{minutes} min", minutes: recipe.cooking_time_lower_limit) | extras],
        else: extras

    suffix = if extras != [], do: " — " <> Enum.join(Enum.reverse(extras), ", "), else: ""
    base <> suffix <> ". " <> gettext("Full nutrition facts on M3Hungry.")
  end

  defp servings_text(servings),
    do: ngettext("%{count} serving", "%{count} servings", servings)

  @doc """
  A schema.org graph for a recipe page: the `Recipe` (for Google rich results)
  plus a `BreadcrumbList` (Recipes › title). Only emits fields backed by real
  data (never fabricated numbers). URLs are the locale-prefixed canonical form.
  """
  def jsonld(recipe, locale \\ nil) do
    url = MehungryWeb.SeoUrls.url(locale, "/browse/#{recipe.id}")

    breadcrumb = %{
      "@type" => "BreadcrumbList",
      "itemListElement" => [
        %{
          "@type" => "ListItem",
          "position" => 1,
          "name" => gettext("Recipes"),
          "item" => MehungryWeb.SeoUrls.url(locale, "/browse")
        },
        %{"@type" => "ListItem", "position" => 2, "name" => recipe.title, "item" => url}
      ]
    }

    %{
      "@context" => "https://schema.org",
      "@graph" => [recipe_node(recipe, url, locale), breadcrumb]
    }
  end

  defp recipe_node(recipe, url, locale) do
    base = %{
      "@type" => "Recipe",
      "@id" => url <> "#recipe",
      "name" => recipe.title,
      "url" => url,
      "publisher" => MehungryWeb.SeoUrls.organization_ref(),
      # Reuse the cleaned meta description (prose, never a raw hashtag dump) so
      # the rich-result snippet and AI-citation text are a real sentence.
      "description" => description(recipe)
    }

    base =
      case absolute_image(recipe.image_url) do
        nil -> base
        url -> Map.put(base, "image", url)
      end

    base =
      if recipe.cooking_time_lower_limit && recipe.cooking_time_lower_limit > 0 do
        Map.put(base, "cookTime", "PT#{recipe.cooking_time_lower_limit}M")
      else
        base
      end

    base =
      if recipe.preperation_time_lower_limit && recipe.preperation_time_lower_limit > 0 do
        Map.put(base, "prepTime", "PT#{recipe.preperation_time_lower_limit}M")
      else
        base
      end

    base =
      if recipe.servings && recipe.servings > 0 do
        Map.put(base, "recipeYield", servings_text(recipe.servings))
      else
        base
      end

    # totalTime — prep + cook when both known (Google asks for it explicitly).
    base =
      case total_time_minutes(recipe) do
        nil -> base
        minutes -> Map.put(base, "totalTime", "PT#{minutes}M")
      end

    # datePublished — helps Google judge freshness; derived from the row's insert.
    base =
      case recipe.inserted_at do
        %NaiveDateTime{} = dt -> Map.put(base, "datePublished", NaiveDateTime.to_iso8601(dt))
        %DateTime{} = dt -> Map.put(base, "datePublished", DateTime.to_iso8601(dt))
        _ -> base
      end

    # nutrition — a NutritionInformation block from the recipe's own USDA-backed
    # totals (the thing the app is built on), expressed per serving. Only emitted
    # when we actually have calories, so we never assert fabricated numbers.
    base =
      case jsonld_nutrition(recipe) do
        nil -> base
        nutrition -> Map.put(base, "nutrition", nutrition)
      end

    # author — the same person the page names under "Recipe by". An imported
    # recipe's credited author (free text) comes first; otherwise the recipe's
    # owner, labelled exactly as the page labels them and linked to their
    # profile. The M3Hungry Organization is used only when there is no owner at
    # all (Google flags a Recipe with no author).
    base = Map.put(base, "author", jsonld_author(recipe, locale))

    # recipeCuisine — note the schema field is the misspelled `cousine`.
    base =
      if is_binary(recipe.cousine) and String.trim(recipe.cousine) != "" do
        Map.put(base, "recipeCuisine", String.trim(recipe.cousine))
      else
        base
      end

    # recipeIngredient — one free-text line per ingredient ("2 cup Flour").
    base =
      case jsonld_ingredients(recipe) do
        [] -> base
        lines -> Map.put(base, "recipeIngredient", lines)
      end

    # keywords — comma-separated hashtag titles.
    base =
      case jsonld_keywords(recipe) do
        nil -> base
        keywords -> Map.put(base, "keywords", keywords)
      end

    case recipe.steps do
      steps when is_list(steps) and steps != [] ->
        instructions =
          steps
          |> Enum.with_index(1)
          |> Enum.map(fn {step, position} ->
            # `name` is a per-step field Google flags as missing; use the step
            # title, falling back to "Step N" so every HowToStep is named.
            name =
              if is_binary(step.title) and String.trim(step.title) != "",
                do: String.trim(step.title),
                else: gettext("Step %{n}", n: position)

            %{
              "@type" => "HowToStep",
              "name" => name,
              "text" => step.description || step.title || name
            }
          end)

        Map.put(base, "recipeInstructions", instructions)

      _ ->
        base
    end
  end

  # True when a recipe's description field is really a hashtag line (bot recipes
  # often store "#MushroomRisotto #RisottoRecipe #Cheese …" there) rather than
  # prose — i.e. it starts with "#" or is mostly #-prefixed tokens.
  defp hashtag_dump?(text) when is_binary(text) do
    trimmed = String.trim(text)
    tokens = String.split(trimmed, ~r/\s+/, trim: true)

    cond do
      trimmed == "" -> false
      String.starts_with?(trimmed, "#") -> true
      tokens == [] -> false
      true -> Enum.count(tokens, &String.starts_with?(&1, "#")) / length(tokens) >= 0.6
    end
  end

  # An image_url is only usable for OG/JSON-LD/`<img>` if it's an absolute
  # http(s) URL. A stored object key or a "recipe_images/tmp/…" path left by a
  # half-failed upload would resolve against the page path and 404, so we treat
  # it as absent (callers fall back to the default OG card / a placeholder).
  @doc false
  def absolute_image(url) when is_binary(url) do
    if String.starts_with?(url, "http"), do: url, else: nil
  end

  def absolute_image(_), do: nil

  defp total_time_minutes(recipe), do: Mehungry.Food.total_time_minutes(recipe)

  # schema.org NutritionInformation from the recipe's stored (whole-recipe) USDA
  # totals, divided to a per-serving basis. `recipe.nutrients` is the aggregate
  # tree `Mehungry.NutrientUtils.macro_summary/1` already consumes everywhere
  # else (calendar, share cards), so we reuse it rather than recompute. Returns
  # nil when there's no energy value — we only publish real numbers.
  defp jsonld_nutrition(recipe) do
    nutrients = recipe.nutrients

    if is_map(nutrients) and map_size(nutrients) > 0 do
      summary = Mehungry.NutrientUtils.macro_summary(nutrients)

      servings =
        if is_integer(recipe.servings) and recipe.servings > 0, do: recipe.servings, else: 1

      if summary.energy_kcal > 0 do
        per = fn value -> value / servings end

        %{
          "@type" => "NutritionInformation",
          "servingSize" => "1 serving",
          "calories" => "#{round(per.(summary.energy_kcal))} kcal",
          "proteinContent" => "#{Float.round(per.(summary.protein_g), 1)} g",
          "fatContent" => "#{Float.round(per.(summary.fat_g), 1)} g",
          "saturatedFatContent" => "#{Float.round(per.(summary.saturated_fat_g), 1)} g",
          "carbohydrateContent" => "#{Float.round(per.(summary.carbs_g), 1)} g",
          "sugarContent" => "#{Float.round(per.(summary.sugars_g), 1)} g",
          "fiberContent" => "#{Float.round(per.(summary.fiber_g), 1)} g",
          "sodiumContent" => "#{round(per.(summary.sodium_mg))} mg"
        }
      end
    end
  end

  defp jsonld_author(recipe, locale) do
    cond do
      is_binary(recipe.author) and String.trim(recipe.author) != "" ->
        %{"@type" => "Person", "name" => String.trim(recipe.author)}

      match?(%{id: _}, recipe.user) ->
        %{
          "@type" => "Person",
          "name" => MehungryWeb.UserDisplay.display_name(recipe.user),
          "url" =>
            MehungryWeb.SeoUrls.url(locale, MehungryWeb.UserDisplay.profile_path(recipe.user))
        }

      true ->
        MehungryWeb.SeoUrls.organization_ref()
    end
  end

  defp jsonld_ingredients(recipe) do
    case recipe.recipe_ingredients do
      ingredients when is_list(ingredients) ->
        ingredients
        |> Enum.map(&jsonld_ingredient_line/1)
        |> Enum.reject(&is_nil/1)

      _ ->
        []
    end
  end

  defp jsonld_ingredient_line(recipe_ingredient) do
    name =
      case recipe_ingredient.ingredient do
        %{name: n} when is_binary(n) -> n |> Mehungry.Utils.remove_parenthesis() |> String.trim()
        _ -> nil
      end

    if name && name != "" do
      qty = jsonld_quantity(recipe_ingredient.quantity)
      unit = Mehungry.Food.RecipeIngredient.unit_label(recipe_ingredient)

      [qty, unit, name]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join(" ")
    end
  end

  defp jsonld_quantity(nil), do: nil

  defp jsonld_quantity(quantity) when is_float(quantity) do
    if quantity == Float.round(quantity),
      do: quantity |> trunc() |> Integer.to_string(),
      else: Float.to_string(quantity)
  end

  defp jsonld_quantity(quantity), do: to_string(quantity)

  defp jsonld_keywords(recipe) do
    case recipe.recipe_hashtags do
      hashtags when is_list(hashtags) ->
        titles =
          hashtags
          |> Enum.map(fn
            %{hashtag: %{title: t}} when is_binary(t) -> String.trim(t)
            _ -> nil
          end)
          |> Enum.reject(&(&1 in [nil, ""]))

        case titles do
          [] -> nil
          list -> Enum.join(list, ", ")
        end

      _ ->
        nil
    end
  end
end
