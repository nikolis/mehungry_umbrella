defmodule Mehungry.Food.Recipes do
  @moduledoc """
  Recipe CRUD, listing/pagination, per-user recipe queries and counts,
  nutrition enrichment on save, and the recipes cache.
  """

  import Ecto.Query, warn: false
  require Logger

  alias Mehungry.Repo
  alias Mehungry.Hashtag

  alias Mehungry.Food.{
    Categories,
    DietClassifier,
    NutritionTags,
    Localization,
    NutrientClaims,
    Recipe,
    RecipeHashtag,
    RecipeSocialGraphic,
    Step,
    WeeklyPlanGraphic
  }

  # The recipes cache predates this module: entries are keyed under
  # `Mehungry.Food` and RecipePutNutrientsWorker invalidates with that same
  # key, so the namespace must stay `Mehungry.Food` — not `__MODULE__`.
  @cache_key_ns Mehungry.Food

  @doc """
  A recipe's total time in minutes: preparation + cooking (the `*_lower_limit`
  fields the recipe form edits), or nil when neither is set. The one definition
  the meal planner's time rules, the recipe search filter
  (`RecipeVectorSearch` `:max_total_minutes`) and the SEO JSON-LD share.
  """
  def total_time_minutes(recipe) do
    case int_or_zero(Map.get(recipe, :preperation_time_lower_limit)) +
           int_or_zero(Map.get(recipe, :cooking_time_lower_limit)) do
      0 -> nil
      total -> total
    end
  end

  defp int_or_zero(n) when is_integer(n) and n > 0, do: n
  defp int_or_zero(_), do: 0

  def get_recipe_no_caching!(id) do
    {id, _} =
      if(is_integer(id)) do
        {id, nil}
      else
        Integer.parse(id)
      end

    Repo.get(Recipe, id)
    |> Repo.preload([
      [recipe_ingredients: [:measurement_unit, :ingredient, :ingredient_portion]],
      :user,
      recipe_hashtags: [:hashtag],
      comments: [:user, votes: [:user], comment_answers: [:user, votes: [:user]]]
    ])
  end

  @doc """
  Whether `user` (nil for a visitor) may see `recipe`.

  A public recipe is visible to everyone. A private one only to its owner, to
  the admin, to the owner's recipe partners (`Accounts.RecipePartners`), and to a person who has it on their own calendar — a nutritionist
  can plan one of their private recipes into a client's week, and the client
  must be able to open it.

  This is the one visibility rule for every surface that shows a single recipe
  (web pages and `/api/v1`). It runs after the fetch, so the cached recipe stays
  the same for every viewer.
  """
  def can_view_recipe?(nil, _user), do: false

  def can_view_recipe?(%{private: true} = recipe, %{id: user_id} = user)
      when not is_nil(user_id) do
    recipe.user_id == user_id or Mehungry.Accounts.admin?(user) or
      Mehungry.Accounts.RecipePartners.partner?(recipe.user_id, user_id) or
      on_calendar?(recipe.id, user_id) or meal_copy_of_my_client?(recipe, user_id)
  end

  def can_view_recipe?(%{private: true}, _user), do: false
  def can_view_recipe?(_recipe, _user), do: true

  # A copy the nutritionist adapted for a client's meal (`meal_only`) stays
  # visible to that client's current nutritionist.
  defp meal_copy_of_my_client?(%{meal_only: true, user_id: client_id}, user_id)
       when not is_nil(client_id),
       do: not is_nil(Mehungry.Professionals.get_assignment(user_id, client_id))

  defp meal_copy_of_my_client?(_recipe, _user_id), do: false

  defp on_calendar?(recipe_id, user_id) do
    from(rum in Mehungry.History.RecipeUserMeal,
      join: um in assoc(rum, :user_meal),
      where: rum.recipe_id == ^recipe_id and um.user_id == ^user_id
    )
    |> Repo.exists?()
  end

  @doc """
  Narrows a recipe query to public recipes. Every listing that other people can
  see (browse, search, the feed, someone else's profile) goes through this.
  """
  def public_only(query) do
    from(r in query, where: coalesce(r.private, false) == false)
  end

  @doc """
  Leaves out recipes that exist only for one calendar meal (`meal_only` — a
  nutritionist's macro-adapted copy for a client, see `Food.MacroAdapter`).
  Every list of someone's own recipes goes through this.
  """
  def listable(query) do
    from(r in query, where: r.meal_only == false)
  end

  def get_recipe!(id) do
    if is_nil(id) do
      nil
    else
      {id, _} =
        if(is_integer(id)) do
          {id, nil}
        else
          Integer.parse(id)
        end

      result =
        case Cachex.get(:recipes_cache, {@cache_key_ns, id}) do
          {:ok, nil} ->
            Logger.warning("Getting recipe " <> Integer.to_string(id) <> " from Database")

            recipe =
              Repo.get(Recipe, id)
              |> Repo.preload([
                [recipe_ingredients: [:measurement_unit, :ingredient, :ingredient_portion]],
                :user,
                [recipe_hashtags: :hashtag]
              ])

            if(not is_nil(recipe)) do
              Cachex.put(:recipes_cache, {@cache_key_ns, recipe.id}, recipe)
              recipe
            end

          {:ok, %Recipe{} = recipe} ->
            Logger.info("Getting recipe " <> Integer.to_string(id) <> " from Cache")

            recipe
        end

      if is_nil(result) do
        result
      else
        Localization.translate_recipe_if_needed(result)
      end
    end
  end

  # Localize a single recipe to `language_name` (a content locale, e.g. "el").
  # Two independent overlays:
  #   * recipe-level — title/description/steps from a `RecipeTranslation`, applied
  #     only when one exists for the locale;
  #   * ingredient-level — ingredient/category/unit names, applied to EVERY
  #     ingredient that has a translation (decoupled from the recipe-level
  #     translation so recipes that were never fully translated still get Greek
  #     ingredient names). Non-dropping: untranslated names fall back to English.
  def get_recipe!(id, language_name) do
    recipe = get_recipe!(id)

    if recipe && language_name do
      translation =
        Map.get(Localization.load_recipe_translations_map([recipe.id], language_name), recipe.id)

      recipe
      |> Localization.apply_recipe_translation(translation)
      |> Localization.localize_recipe_ingredients(language_name)
    else
      recipe
    end
  end

  def delete_recipe(id) do
    Repo.get!(Recipe, id)
    |> delete_recipe_record()
  end

  @doc """
  Deletes a recipe only when it belongs to `user`. Owner-scoped so a forged id
  in a LiveView event can't delete another user's recipe (mirrors
  `delete_user_ingredient`/`delete-meal-plan`). Returns `{:error, :not_found}`
  when the recipe is missing or not owned by the user.
  """
  def delete_user_recipe(%{id: user_id}, id) do
    case Repo.get_by(Recipe, id: id, user_id: user_id) do
      nil -> {:error, :not_found}
      recipe -> delete_recipe_record(recipe)
    end
  end

  defp delete_recipe_record(%Recipe{} = recipe) do
    recipe = Repo.preload(recipe, [:recipe_ingredients])
    id = recipe.id

    result =
      Repo.transaction(fn ->
        # Tables whose FK to recipes is on_delete: :nothing/:restrict (unlike the
        # cascading ones) — a recipe referenced by any of them raises
        # Ecto.ConstraintError on Repo.delete and is left undeletable (the
        # symptom: recipes that have been added to a calendar/meal plan, liked,
        # rated, or annotated won't delete). They all die with the recipe, so
        # clear them first.
        Repo.delete_all(from(r in "ratings", where: r.recipe_id == ^id))
        Repo.delete_all(from(r in "likes", where: r.recipe_id == ^id))
        Repo.delete_all(from(r in "meals", where: r.recipe_id == ^id))
        Repo.delete_all(from(r in "annotations", where: r.recipe_id == ^id))
        Repo.delete_all(from(r in "ai_bot_recipes", where: r.recipe_id == ^id))

        # Basket items are a user's shopping-list entries, not part of the
        # recipe: keep the item, just drop the now-dangling recipe provenance.
        Repo.update_all(
          from(b in "basket_items", where: b.recipe_id == ^id),
          set: [recipe_id: nil]
        )

        Enum.each(recipe.recipe_ingredients, &Repo.delete!/1)

        Repo.delete!(recipe)
      end)

    # Object-storage delete is network I/O — do it after the DB transaction
    # commits so we don't hold a connection open across the HTTP call.
    with {:ok, _} <- result,
         false <- image_shared?(recipe.image_url) do
      Mehungry.Storage.delete_by_url(recipe.image_url)
    end

    result
  end

  # An adapted copy (Food.MacroAdapter) uses its original's photo, so a photo
  # may belong to several recipes: delete the stored file only when no other
  # recipe still shows it. Runs after the delete, so the recipe itself is gone.
  defp image_shared?(url) when is_binary(url) and url != "" do
    Repo.exists?(from(r in Recipe, where: r.image_url == ^url or r.detail_image_url == ^url))
  end

  defp image_shared?(_url), do: false

  @doc """
  Drops a recipe from the per-node `:recipes_cache`, for writes that bypass
  `update_recipe` (e.g. a bulk `private` flip). Other cluster nodes keep their
  copy until it is evicted or the node restarts, since Cachex is per node.
  """
  def invalidate_recipe_cache(recipe_id) do
    Cachex.del(:recipes_cache, {@cache_key_ns, recipe_id})
    :ok
  end

  @doc """
  Ecto query selecting the ids of recipes that have zero linked ingredients
  (no `RecipeIngredient` rows). Shared by the count/list/delete helpers below so
  they all agree on what "empty" means.
  """
  def recipe_ids_without_ingredients_query do
    with_ingredients =
      from(ri in Mehungry.Food.RecipeIngredient, select: ri.recipe_id, distinct: true)

    from(r in Recipe, where: r.id not in subquery(with_ingredients), select: r.id)
  end

  @doc "Number of recipes that have no linked ingredients."
  def count_recipes_without_ingredients do
    from(r in Recipe, where: r.id in subquery(recipe_ids_without_ingredients_query()))
    |> Repo.aggregate(:count)
  end

  @doc """
  Up to `:limit` (default 3) public recipes that carry a non-empty `nutrients`
  map, in random order — the landing page's meal-planning demo chart needs
  nutrients, not images. Optionally scoped to a single author via `:user_id`.
  """
  def list_recipes_with_nutrients(opts \\ []) do
    limit = Keyword.get(opts, :limit, 3)

    query =
      from(r in Recipe,
        where: (is_nil(r.private) or not r.private) and fragment("? <> '{}'::jsonb", r.nutrients),
        order_by: fragment("RANDOM()"),
        limit: ^limit
      )

    query =
      case Keyword.fetch(opts, :user_id) do
        {:ok, user_id} -> from(r in query, where: r.user_id == ^user_id)
        :error -> query
      end

    Repo.all(query)
  end

  @doc "Lists recipes with no linked ingredients (for admin preview)."
  def list_recipes_without_ingredients do
    from(r in Recipe,
      where: r.id in subquery(recipe_ids_without_ingredients_query()),
      order_by: [desc: r.inserted_at]
    )
    |> Repo.all()
    |> Repo.preload(:user)
  end

  @doc """
  Lists recipes that do not state a positive servings count (for the admin
  recipes page). Their per-serving figures are hidden on cards and the feed —
  see `Mehungry.Food.NutrientClaims.servings_known?/1` — until a count is set.
  Newest first, capped at `limit` (default 200).
  """
  def list_recipes_without_servings(limit \\ 200) do
    from(r in Recipe,
      where: is_nil(r.servings) or r.servings <= 0,
      order_by: [desc: r.inserted_at],
      limit: ^limit
    )
    |> Repo.all()
    |> Repo.preload(:user)
  end

  @doc """
  Searches recipes for the admin recipes tab. A blank `term` returns the most
  recent recipes; otherwise matches `title` case-insensitively. Also accepts a
  bare integer id. Preloads the owner and annotates each row with an
  `ingredient_count` so the admin can see what a delete would take with it.
  Capped at `limit` (default 50) rows.
  """
  def search_recipes_for_admin(term, limit \\ 50) when is_binary(term) do
    term = String.trim(term)

    base =
      from(r in Recipe,
        order_by: [desc: r.inserted_at],
        limit: ^limit
      )

    query =
      case {term, Integer.parse(term)} do
        {"", _} ->
          base

        {_, {id, ""}} ->
          from(r in base, where: r.id == ^id or ilike(r.title, ^"%#{term}%"))

        _ ->
          from(r in base, where: ilike(r.title, ^"%#{term}%"))
      end

    recipes = query |> Repo.all() |> Repo.preload(:user)

    counts =
      from(ri in Mehungry.Food.RecipeIngredient,
        where: ri.recipe_id in ^Enum.map(recipes, & &1.id),
        group_by: ri.recipe_id,
        select: {ri.recipe_id, count(ri.id)}
      )
      |> Repo.all()
      |> Map.new()

    Enum.map(recipes, fn r -> Map.put(r, :ingredient_count, Map.get(counts, r.id, 0)) end)
  end

  @doc """
  Deletes every recipe that has zero linked ingredients along with all of its
  dependent rows, in a single transaction. Mirrors the cascade in
  `Ingredients.delete_ingredients_without_nutrients/0` so foreign-key
  constraints are satisfied. Returns `{:ok, deleted_count}`.
  """
  def delete_recipes_without_ingredients do
    recipe_ids_q = recipe_ids_without_ingredients_query()

    comment_ids_q =
      from(c in Mehungry.Posts.Comment,
        where: c.recipe_id in subquery(recipe_ids_q),
        select: c.id
      )

    comment_answer_ids_q =
      from(ca in Mehungry.Posts.CommentAnswer,
        where: ca.comment_id in subquery(comment_ids_q),
        select: ca.id
      )

    post_ids_q =
      from(p in Mehungry.Posts.Post, where: p.recipe_id in subquery(recipe_ids_q), select: p.id)

    Repo.transaction(fn ->
      from(cav in Mehungry.Posts.CommentAnswerVote,
        where: cav.comment_answer_id in subquery(comment_answer_ids_q)
      )
      |> Repo.delete_all()

      from(cv in Mehungry.Posts.CommentVote, where: cv.comment_id in subquery(comment_ids_q))
      |> Repo.delete_all()

      from(ca in Mehungry.Posts.CommentAnswer, where: ca.comment_id in subquery(comment_ids_q))
      |> Repo.delete_all()

      from(pv in Mehungry.Posts.PostUpvote, where: pv.post_id in subquery(post_ids_q))
      |> Repo.delete_all()

      from(pv in Mehungry.Posts.PostDownvote, where: pv.post_id in subquery(post_ids_q))
      |> Repo.delete_all()

      from(c in Mehungry.Posts.Comment, where: c.recipe_id in subquery(recipe_ids_q))
      |> Repo.delete_all()

      from(p in Mehungry.Posts.Post, where: p.recipe_id in subquery(recipe_ids_q))
      |> Repo.delete_all()

      from(l in Mehungry.Food.Like, where: l.recipe_id in subquery(recipe_ids_q))
      |> Repo.delete_all()

      from(r in "ratings", where: r.recipe_id in subquery(recipe_ids_q))
      |> Repo.delete_all()

      from(ur in Mehungry.Accounts.UserRecipe, where: ur.recipe_id in subquery(recipe_ids_q))
      |> Repo.delete_all()

      from(m in Mehungry.Plans.Meal, where: m.recipe_id in subquery(recipe_ids_q))
      |> Repo.delete_all()

      from(bi in Mehungry.Inventory.BasketItem, where: bi.recipe_id in subquery(recipe_ids_q))
      |> Repo.delete_all()

      from(a in Mehungry.Food.Annotation, where: a.recipe_id in subquery(recipe_ids_q))
      |> Repo.delete_all()

      from(rh in Mehungry.Food.RecipeHashtag, where: rh.recipe_id in subquery(recipe_ids_q))
      |> Repo.delete_all()

      from(ab in Mehungry.AI.Bot.AiBotRecipe, where: ab.recipe_id in subquery(recipe_ids_q))
      |> Repo.delete_all()

      {recipe_count, _} =
        from(r in Recipe, where: r.id in subquery(recipe_ids_q))
        |> Repo.delete_all()

      recipe_count
    end)
  end

  @doc """
  Deletes the given recipes and **all** of their dependent rows in one
  transaction. Unlike `delete_recipes_without_ingredients/0`, this also removes
  `recipe_ingredients` (and `recipe_posts`/`recipe_translations`/
  `history_recipe_user_meals`), so it is safe for recipes that still have
  ingredients — used when a recipe is collateral of a junk measurement-unit
  purge (see `Mehungry.Food.Measurements.purge_junk_measurement_unit/1`).
  Returns `{:ok, deleted_recipe_count}`.
  """
  def delete_recipes_by_ids([]), do: {:ok, 0}

  def delete_recipes_by_ids(recipe_ids) when is_list(recipe_ids) do
    comment_ids =
      from(c in Mehungry.Posts.Comment, where: c.recipe_id in ^recipe_ids, select: c.id)
      |> Repo.all()

    comment_answer_ids =
      from(ca in Mehungry.Posts.CommentAnswer,
        where: ca.comment_id in ^comment_ids,
        select: ca.id
      )
      |> Repo.all()

    post_ids =
      from(p in Mehungry.Posts.Post, where: p.recipe_id in ^recipe_ids, select: p.id)
      |> Repo.all()

    Repo.transaction(fn ->
      from(cav in Mehungry.Posts.CommentAnswerVote,
        where: cav.comment_answer_id in ^comment_answer_ids
      )
      |> Repo.delete_all()

      from(cv in Mehungry.Posts.CommentVote, where: cv.comment_id in ^comment_ids)
      |> Repo.delete_all()

      from(ca in Mehungry.Posts.CommentAnswer, where: ca.comment_id in ^comment_ids)
      |> Repo.delete_all()

      from(pv in Mehungry.Posts.PostUpvote, where: pv.post_id in ^post_ids)
      |> Repo.delete_all()

      from(pv in Mehungry.Posts.PostDownvote, where: pv.post_id in ^post_ids)
      |> Repo.delete_all()

      from(c in Mehungry.Posts.Comment, where: c.recipe_id in ^recipe_ids) |> Repo.delete_all()
      from(p in Mehungry.Posts.Post, where: p.recipe_id in ^recipe_ids) |> Repo.delete_all()
      from(l in Mehungry.Food.Like, where: l.recipe_id in ^recipe_ids) |> Repo.delete_all()
      from(r in "ratings", where: r.recipe_id in ^recipe_ids) |> Repo.delete_all()

      from(ur in Mehungry.Accounts.UserRecipe, where: ur.recipe_id in ^recipe_ids)
      |> Repo.delete_all()

      from(m in Mehungry.Plans.Meal, where: m.recipe_id in ^recipe_ids) |> Repo.delete_all()

      from(bi in Mehungry.Inventory.BasketItem, where: bi.recipe_id in ^recipe_ids)
      |> Repo.delete_all()

      from(a in Mehungry.Food.Annotation, where: a.recipe_id in ^recipe_ids) |> Repo.delete_all()

      from(rh in Mehungry.Food.RecipeHashtag, where: rh.recipe_id in ^recipe_ids)
      |> Repo.delete_all()

      from(ab in Mehungry.AI.Bot.AiBotRecipe, where: ab.recipe_id in ^recipe_ids)
      |> Repo.delete_all()

      from(ri in Mehungry.Food.RecipeIngredient, where: ri.recipe_id in ^recipe_ids)
      |> Repo.delete_all()

      # Schemaless sources for the remaining recipe-referencing tables.
      from(rp in "recipe_posts", where: rp.recipe_id in ^recipe_ids) |> Repo.delete_all()
      from(rt in "recipe_translations", where: rt.recipe_id in ^recipe_ids) |> Repo.delete_all()

      from(hr in "history_recipe_user_meals", where: hr.recipe_id in ^recipe_ids)
      |> Repo.delete_all()

      {recipe_count, _} =
        from(r in Recipe, where: r.id in ^recipe_ids) |> Repo.delete_all()

      recipe_count
    end)
  end

  def change_recipe(recipe, attrs \\ %{}) do
    Recipe.changeset(recipe, attrs)
  end

  def change_step(%Step{} = step, attrs \\ %{}) do
    Step.changeset(step, attrs)
  end

  @doc """
  Returns a `%{user_id => created_recipe_count}` map for every user who has
  created at least one recipe. Used to filter/annotate the admin users listing
  without an N+1 query per user.
  """
  def recipe_counts_by_user_id do
    from(rec in Recipe,
      where: not is_nil(rec.user_id),
      group_by: rec.user_id,
      select: {rec.user_id, count(rec.id)}
    )
    |> listable()
    |> Repo.all()
    |> Map.new()
  end

  def count_user_created_recipes(nil), do: nil

  def count_user_created_recipes(user_id) do
    from(rec in Recipe,
      where: rec.user_id == ^user_id,
      select: count(rec.id)
    )
    |> listable()
    |> Repo.one()
  end

  @doc """
  Counts the owner's "Created" tab: their recipes plus their recipe partners'
  (`Mehungry.Accounts.RecipePartners`).
  """
  def count_shared_created_recipes(nil), do: nil

  def count_shared_created_recipes(user_id) do
    ids = Mehungry.Accounts.RecipePartners.shared_user_ids(user_id)

    from(rec in Recipe, where: rec.user_id in ^ids, select: count(rec.id))
    |> listable()
    |> Repo.one()
  end

  def count_recipes_created_by_user_ids(user_ids) do
    from(rec in Recipe,
      where: rec.user_id in ^user_ids,
      group_by: rec.user_id,
      select: {rec.user_id, count(rec.id)}
    )
    |> listable()
    |> Repo.all()
    |> Map.new()
  end

  def count_recipes do
    Repo.aggregate(Recipe, :count)
  end

  @doc "Counts recipes carrying the given provenance `source` (e.g. \"myplate\")."
  def count_recipes_by_source(source) when is_binary(source) do
    Repo.aggregate(from(r in Recipe, where: r.source == ^source), :count)
  end

  @doc "All recipe ids with the given provenance `source`."
  def recipe_ids_by_source(source) when is_binary(source) do
    Repo.all(from r in Recipe, where: r.source == ^source, select: r.id)
  end

  @doc """
  Group-deletes every recipe with the given provenance `source` (and all their
  references), via `delete_recipes_by_ids/1`. Returns `{:ok, count}`.
  """
  def delete_recipes_by_source(source) when is_binary(source) do
    source |> recipe_ids_by_source() |> delete_recipes_by_ids()
  end

  def count_recipes_missing_embeddings do
    Repo.aggregate(from(r in Recipe, where: is_nil(r.embedding)), :count)
  end

  def list_recipe_ids do
    Repo.all(from r in Recipe, select: r.id)
  end

  @doc """
  Query for recipes carrying a given nutrient-claim badge (see
  `Food.NutrientClaims`), e.g. `recipes_with_badge("Iron")` → recipes **high in**
  iron. `level` is `"high"` (default) or `"source"`.

  Returns an `Ecto.Query` so callers can compose further (pagination, ordering,
  preloads). Matches against the persisted `recipes.badges` jsonb array.
  """
  def recipes_with_badge(label, level \\ "high") do
    from r in Recipe,
      where:
        fragment(
          "EXISTS (SELECT 1 FROM unnest(?) AS b WHERE b->>'nutrient' = ? AND b->>'level' = ?)",
          r.badges,
          ^label,
          ^level
        )
  end

  @doc """
  Public, crawlable listing for a nutrient-claim badge — the
  `/search/nutrient/:slug` browse surface. Mirrors
  `IngredientQueries.search_hashtag1/1`: returns `{query, {recipes, cursor_after}}`
  where `query` is the composable badge query (stored in the LiveView for
  load-more) and the second element is the first cursor page.

  Unlike the hashtag/ingredient searches, this **excludes private and image-less
  recipes** — it is an indexable public page, so it must not surface a private
  recipe or a card with no image. `level` defaults to `"high"` (the only tier the
  UI exposes).
  """
  def search_recipes_by_badge(label, level \\ "high", language_name \\ nil) do
    query =
      from r in recipes_with_badge(label, level),
        where: not is_nil(r.image_url) and (is_nil(r.private) or r.private == false)

    {query, list_recipes(query, language_name)}
  end

  # The recipes a person can pick for a meal: public ones and their own. It used
  # to load every recipe, other people's private ones included (titles, photos
  # and macros shown in the picker).
  def list_user_recipes_for_selection(user) do
    user_id =
      case user do
        %{id: id} -> id
        id when is_integer(id) -> id
        _ -> nil
      end

    query =
      case user_id do
        nil ->
          where(listable(Recipe), [r], coalesce(r.private, false) == false)

        id ->
          # Their own and their recipe partners' private recipes too (the same
          # people `can_view_recipe?/2` lets them see).
          owners = Mehungry.Accounts.RecipePartners.shared_user_ids(id)

          where(
            listable(Recipe),
            [r],
            coalesce(r.private, false) == false or r.user_id in ^owners
          )
      end

    query
    |> Repo.all()
    |> Repo.preload([:recipe_ingredients, :user])
    |> Enum.map(&Localization.translate_recipe_if_needed/1)
  end

  @doc """
  The recipes with these ids, loaded like `list_user_recipes_for_selection/1`
  but **including `meal_only` copies**. The meal dialog adds these to its picker
  so a meal that uses an adapted copy still shows (and keeps) that recipe.
  """
  def list_recipes_for_selection_by_ids([]), do: []

  def list_recipes_for_selection_by_ids(ids) when is_list(ids) do
    from(r in Recipe, where: r.id in ^ids)
    |> Repo.all()
    |> Repo.preload([:recipe_ingredients, :user])
    |> Enum.map(&Localization.translate_recipe_if_needed/1)
  end

  def list_recipes(%Ecto.Query{} = query), do: list_recipes(query, nil)

  def list_recipes(cursor_after), do: list_recipes(cursor_after, nil, nil)

  def list_recipes(%Ecto.Query{} = query, language_name) do
    %{entries: entries, metadata: metadata} =
      Repo.paginate(
        query,
        cursor_fields: [{:inserted_at, :asc}, {:id, :asc}],
        limit: 10
      )

    cursor_after = metadata.after
    results = Repo.preload(entries, [:user, :user_recipes])
    {Localization.localize_recipes(results, language_name), cursor_after}
  end

  def list_recipes(cursor_after, query), do: list_recipes(cursor_after, query, nil)

  def list_recipes(cursor_after, query, language_name) do
    query =
      case query do
        nil -> from recipe in Recipe, where: not is_nil(recipe.image_url)
        _ -> query
      end

    # Browse and search are public listings: private recipes never appear.
    %{entries: entries, metadata: metadata} =
      Repo.paginate(
        public_only(query),
        after: cursor_after,
        cursor_fields: [{:inserted_at, :asc}, {:id, :asc}],
        limit: 10
      )

    cursor_after = metadata.after
    results = Repo.preload(entries, [:user])
    {Localization.localize_recipes(results, language_name), cursor_after}
  end

  @doc """
  Offset-paginated listing for an already-ordered `Recipe` query. Unlike the
  cursor-based `list_recipes/3`, this preserves the query's own `order_by`
  (e.g. a condition-prioritized ordering that can't be expressed as cursor
  fields), returning page `page` (1-based) of `per_page` localized recipes.
  """
  def list_recipes_page(%Ecto.Query{} = query, page, per_page, language_name \\ nil)
      when is_integer(page) and page >= 1 and is_integer(per_page) and per_page >= 1 do
    offset = (page - 1) * per_page

    from(r in public_only(query), limit: ^per_page, offset: ^offset)
    |> Repo.all()
    |> Repo.preload([:user])
    |> Localization.localize_recipes(language_name)
  end

  def list_user_recipes(user_id) do
    query = from recipe in Recipe, where: recipe.user_id == ^user_id
    results = Repo.all(listable(query))
    results = Repo.preload(results, [:recipe_ingredients, :user])

    result =
      Enum.map(results, fn rec ->
        Localization.translate_recipe_if_needed(rec)
      end)

    result
  end

  @doc """
  Given a candidate list of recipe ids, returns the subset (a `MapSet`) whose
  recipe carries the diet hashtag for `diet_mode` (`:vegan | :vegetarian`) — the
  same `#vegan`/`#vegetarian` tags `DietClassifier` attaches from the
  ingredients and the browse/home feeds filter on. `:pescatarian` keeps recipes
  tagged `#pescatarian` **or** `#vegetarian`. For any other `diet_mode`
  (e.g. `nil`) returns the input ids unchanged (no diet filter applies).

  Deterministic diet enforcement: a vegan plan draws only from recipes tagged
  vegan, catching category-level foods (chicken, salmon) that the literal
  `avoid_foods` substring filter misses.
  """
  def recipe_ids_with_diet_tag(recipe_ids, diet_mode)
      when diet_mode in [:vegan, :vegetarian, :pescatarian] and is_list(recipe_ids) do
    # A pescatarian eats everything a vegetarian does, plus fish — and the
    # `#pescatarian` tag itself is only put on recipes that contain fish.
    tags =
      case diet_mode do
        :pescatarian -> ["pescatarian", "vegetarian"]
        mode -> [Atom.to_string(mode)]
      end

    from(r in Recipe,
      join: rh in assoc(r, :recipe_hashtags),
      join: h in assoc(rh, :hashtag),
      where: r.id in ^recipe_ids and h.title in ^tags,
      select: r.id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  def recipe_ids_with_diet_tag(recipe_ids, _diet_mode) when is_list(recipe_ids),
    do: MapSet.new(recipe_ids)

  @doc """
  Given a candidate list of recipe ids, returns the subset (a `MapSet`) whose
  recipe carries **every** hashtag title in `titles` (titles without a leading
  `#`, as stored — the same form `recipe_ids_with_diet_tag/2` and the recipe
  description regex use). An empty `titles` list applies no filter and returns
  the input ids unchanged.

  The general preparation-/style-tag gate behind blueprint `required_hashtags`
  (e.g. `["raw"]` for the Raw Vegan / Raw Vegetarian diet patterns), enforced in
  the meal-plan agents' recipe search on top of the vegan/vegetarian diet filter.
  """
  def recipe_ids_with_all_hashtags(recipe_ids, []) when is_list(recipe_ids),
    do: MapSet.new(recipe_ids)

  def recipe_ids_with_all_hashtags(recipe_ids, titles)
      when is_list(recipe_ids) and is_list(titles) do
    needed = length(titles)

    from(r in Recipe,
      join: rh in assoc(r, :recipe_hashtags),
      join: h in assoc(rh, :hashtag),
      where: r.id in ^recipe_ids and h.title in ^titles,
      group_by: r.id,
      having: count(fragment("DISTINCT ?", h.title)) == ^needed,
      select: r.id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  @doc """
  The subset of `recipe_ids` that are **pescatarian-safe**: every ingredient is
  categorized and none falls in a meat/poultry category (fish & seafood allowed,
  per `Categories.diet_category_ids(:pescatarian)`).

  Pescatarian has no precomputed `#pescatarian` hashtag the way vegan/vegetarian
  do (a pescatarian recipe is "vegetarian ∪ fish-only", not a single positive
  tag), so this is computed on the fly over the candidate set — the **inverse**
  of `recipe_ids_with_diet_tag/2`: drop recipes that *contain* an excluded
  category rather than keep ones that carry a tag. Conservative on unknowns like
  `DietClassifier`: a recipe with an uncategorized ingredient (or no ingredients)
  is dropped, since we can't prove it's meat-free.
  """
  def pescatarian_recipe_ids(recipe_ids) when is_list(recipe_ids) do
    excluded = MapSet.new(Categories.diet_category_ids(:pescatarian))

    from(r in Recipe,
      join: ri in assoc(r, :recipe_ingredients),
      join: i in assoc(ri, :ingredient),
      where: r.id in ^recipe_ids,
      select: {r.id, i.category_id}
    )
    |> Repo.all()
    |> Enum.group_by(fn {rid, _} -> rid end, fn {_, cat_id} -> cat_id end)
    |> Enum.filter(fn {_rid, cat_ids} ->
      Enum.all?(cat_ids, &(not is_nil(&1))) and
        MapSet.disjoint?(MapSet.new(cat_ids), excluded)
    end)
    |> Enum.map(fn {rid, _} -> rid end)
    |> MapSet.new()
  end

  @doc """
  Given a candidate list of recipe ids, returns the subset (a `MapSet`) whose
  recipe **contains** any of `ingredient_ids`. The ingredient-composition check
  the meal-plan agents use to drop recipes holding a food a client must avoid —
  exact by id, so it catches what a title substring never could.
  """
  def recipe_ids_containing_ingredients(recipe_ids, ingredient_ids)
      when is_list(recipe_ids) and is_list(ingredient_ids) do
    if recipe_ids == [] or ingredient_ids == [] do
      MapSet.new()
    else
      from(r in Recipe,
        join: ri in assoc(r, :recipe_ingredients),
        where: r.id in ^recipe_ids and ri.ingredient_id in ^ingredient_ids,
        distinct: true,
        select: r.id
      )
      |> Repo.all()
      |> MapSet.new()
    end
  end

  @doc """
  The names of the ingredients in each of `recipe_ids`:
  `%{recipe_id => [ingredient name]}`. Recipes without ingredients are absent.
  Used to check a dish's composition against a client's allergens.
  """
  def ingredient_names_by_recipe([]), do: %{}

  def ingredient_names_by_recipe(recipe_ids) when is_list(recipe_ids) do
    from(ri in Mehungry.Food.RecipeIngredient,
      join: i in assoc(ri, :ingredient),
      where: ri.recipe_id in ^recipe_ids,
      distinct: true,
      select: {ri.recipe_id, i.name}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  Builds a recipe changeset with the **full save-time validation** applied: the
  schema `Recipe.changeset/2` plus the ingredient unit/portion check that
  `create_recipe/1` and `update_recipe/2` enforce before writing.

  The create-recipe form runs this on every `validate` so its "ready to save"
  indicator reflects what saving actually requires — the portion check is
  otherwise invisible until the user presses Save. DB-only constraints (e.g. the
  unique title) still surface only at insert/update time.
  """
  def validation_changeset(recipe, attrs) do
    recipe
    |> Recipe.changeset(attrs)
    |> validate_ingredient_units_in_changeset()
  end

  @doc """
  Deletes the macro-adapted copies among `recipe_ids` that exist for one meal
  only (`meal_only`, owned by `owner_id`) and that no calendar meal uses any
  more — after the meal or draft item they were made for moved on (re-adapted,
  removed, discarded, skipped). Callers leave out ids a pending draft still
  uses. Returns how many were deleted.
  """
  def delete_unused_meal_copies([], _owner_id), do: 0

  def delete_unused_meal_copies(recipe_ids, owner_id) when is_list(recipe_ids) do
    # A copy is still in use when a calendar meal, a saved blueprint meal
    # (whose row would be cascade-deleted with it) or one of the owner's
    # published plans refers to it.
    in_published = published_plan_recipe_ids(owner_id)

    from(r in Recipe,
      as: :r,
      where:
        r.id in ^Enum.uniq(recipe_ids) and r.meal_only == true and r.user_id == ^owner_id and
          r.id not in ^in_published,
      where:
        not exists(
          from rum in Mehungry.History.RecipeUserMeal,
            where: rum.recipe_id == parent_as(:r).id
        ),
      where:
        not exists(
          from bpm in "meal_blueprint_plan_meals",
            where: bpm.recipe_id == parent_as(:r).id,
            select: 1
        ),
      select: r.id
    )
    |> Repo.all()
    # Already gone (deleted by another path meanwhile) is fine.
    |> Enum.each(fn id ->
      case Repo.get(Recipe, id) do
        %Recipe{} = recipe -> delete_recipe_record(recipe)
        nil -> :ok
      end
    end)

    :ok
  end

  defp published_plan_recipe_ids(owner_id) do
    from(p in "published_meal_plans", where: p.user_id == ^owner_id, select: p.days)
    |> Repo.all()
    |> List.flatten()
    |> Enum.flat_map(&(Map.get(&1, "meals") || []))
    |> Enum.flat_map(&(Map.get(&1, "items") || []))
    |> Enum.map(& &1["recipe_id"])
    |> Enum.filter(&is_integer/1)
  end

  def create_recipe(attrs \\ %{}, opts \\ []) do
    recipe_hashtags = get_recipe_hashtags(attrs)
    attrs = Mehungry.Utils.put_map(attrs, :recipe_hashtags, recipe_hashtags)

    changeset =
      validation_changeset(%Recipe{}, attrs)
      |> validate_title_unique()
      |> put_detected_language()

    result =
      if changeset.valid? do
        Repo.insert(changeset)
      else
        Logger.warning("Trying to save with errors #{inspect(changeset.errors)} ")
        {:error, changeset}
      end

    case result do
      {:ok, %Recipe{} = recipe} ->
        # Reconcile hashtags on every create path (manual, AI, bot): reconnect
        # the description's #tags and auto-attach #vegan/#vegetarian when the
        # recipe qualifies. Additive and idempotent — see ensure_recipe_hashtags/1.
        ensure_recipe_hashtags(recipe.id)

        %{recipe_id: recipe.id}
        |> Mehungry.RecipePutNutrientsWorker.new()
        |> Oban.insert()

        if Keyword.get(opts, :derived_copy, false),
          # A macro-adapted copy (`MacroAdapter.save_adapted_copy/4`): a rescale
          # of a recipe that already went through all of the below. No paid AI
          # work (roles, embedding, translations, recipe-filter judge, cover
          # image) for a private copy — and no "recipe filter failed" notice to
          # a client who never wrote it.
          do: {:ok, recipe},
          else: after_create(recipe, attrs)

      _ ->
        result
    end
  end

  defp after_create(recipe, attrs) do
    # Classify the new recipe's meal roles (main / side / meze …) for the
    # meal planner — see Food.MealRoleAssignments.
    Mehungry.Food.MealRoleAssignments.maybe_classify_on_save(recipe.id)

    Mehungry.ObanWorkers.RecipeEmbeddingWorker.enqueue(recipe.id)

    # Auto-translate the fresh recipe into every supported locale it isn't
    # already authored in (English ↔ Greek) so a recipe has coverage in
    # both languages the moment it's created. The drafts land as "ai_draft"
    # until a human verifies them in the translation hub.
    enqueue_auto_translations(recipe)

    # The recipe filter: an entry that is not really a recipe is kept
    # private and gets no cover image. It also owns the AI cover-image
    # enqueue (only for a recipe saved without an image, and only once the
    # recipe passes) — see Food.RecipeQuality.
    {:ok, Mehungry.Food.RecipeQuality.check_after_save(recipe, attrs, :create)}
  end

  # Enqueue an AI translation job for each supported locale that differs from the
  # recipe's own source language (`language_name`). With two locales this is a
  # single en→el or el→en job; driven off `Locale.locales/0` so it scales if more
  # are added. A recipe with no `language_name` is treated as English (source).
  defp enqueue_auto_translations(%Recipe{} = recipe) do
    source_locale = Mehungry.Languages.Locale.locale_of(recipe.language_name)

    for target <- Mehungry.Languages.Locale.locales(), target != source_locale do
      Mehungry.ObanWorkers.RecipeTranslationWorker.enqueue(
        recipe.id,
        Mehungry.Languages.Locale.write_code(target)
      )
    end

    :ok
  end

  # Sets the recipe's source language from the text the author typed (title,
  # description, steps) instead of trusting the tag the caller sent, which is
  # only the UI/profile language. The submitted tag is kept when the text is too
  # short to judge, and when it already names the detected locale (so a legacy
  # "Gr" tag is not rewritten to "el"). See Mehungry.Languages.Detection.
  defp put_detected_language(%Ecto.Changeset{valid?: false} = changeset), do: changeset

  defp put_detected_language(changeset) do
    recipe = Ecto.Changeset.apply_changes(changeset)
    detected = Mehungry.Languages.Detection.recipe_locale(recipe)

    cond do
      is_nil(detected) ->
        changeset

      detected == Mehungry.Languages.Locale.locale_of(recipe.language_name) ->
        changeset

      true ->
        Ecto.Changeset.put_change(changeset, :language_name, source_language_code(detected))
    end
  end

  @doc """
  The `languages.name` code a recipe written in `locale` is tagged with: the
  legacy `"En"` for English, the ISO code otherwise (the codes the recipe form
  has always written). Makes sure the `languages` row exists.
  """
  def source_language_code("en"), do: "En"

  def source_language_code(locale) do
    Mehungry.Languages.ensure_language(locale)
    locale
  end

  @doc """
  Deletes a recipe's translation rows in `locale`. A translation into the
  recipe's own source language is never shown as a translation and only
  inflates coverage, so it is removed when the source language is corrected.
  Returns the number of rows deleted.
  """
  def delete_recipe_translations_in(recipe_id, locale) do
    codes = Mehungry.Languages.Locale.data_codes(locale)

    {count, _} =
      from(t in Mehungry.AI.Bot.RecipeTranslation,
        where: t.recipe_id == ^recipe_id and t.language_name in ^codes
      )
      |> Repo.delete_all()

    count
  end

  # An edit that changes the language the recipe is written in leaves the old
  # translation pointing the wrong way: drop the row in the new source language
  # and queue a translation into the other locale(s).
  defp retranslate_if_source_language_changed(%Recipe{} = before, %Recipe{} = recipe) do
    old_locale = Mehungry.Languages.Locale.locale_of(before.language_name)
    new_locale = Mehungry.Languages.Locale.locale_of(recipe.language_name)

    if old_locale != new_locale do
      delete_recipe_translations_in(recipe.id, new_locale)
      enqueue_auto_translations(recipe)
    end

    :ok
  end

  @doc """
  Queues an AI translation of the recipe into every locale other than its own
  source language.
  """
  def enqueue_recipe_translations(%Recipe{} = recipe), do: enqueue_auto_translations(recipe)

  def update_recipe(%Recipe{} = recipe_origin, attrs \\ %{}) do
    recipe_hashtags = get_recipe_hashtags(attrs)

    attrs = Mehungry.Utils.put_map(attrs, :recipe_hashtags, recipe_hashtags)

    changeset =
      validation_changeset(recipe_origin, attrs)
      |> validate_title_unique()
      |> put_detected_language()

    result =
      if changeset.valid? do
        Repo.update(changeset)
      else
        {:error, changeset}
      end

    case result do
      {:ok, %Recipe{} = recipe} ->
        # Reconcile hashtags after the update lands: reconnect description #tags
        # and refresh #vegan/#vegetarian (additive) — see ensure_recipe_hashtags/1.
        ensure_recipe_hashtags(recipe.id)

        %{
          recipe_id: recipe.id
        }
        |> Mehungry.RecipePutNutrientsWorker.new()
        |> Oban.insert()

        Mehungry.ObanWorkers.RecipeEmbeddingWorker.enqueue(recipe.id)
        # Re-classify meal roles unless an admin already reviewed them.
        Mehungry.Food.MealRoleAssignments.maybe_classify_on_save(recipe.id)
        # Drop the cache entry rather than caching the just-updated struct: the
        # reconcile above may have attached new hashtag rows not on `recipe`, so
        # let the next read reload the full, current recipe.
        Cachex.del(:recipes_cache, {@cache_key_ns, recipe.id})

        retranslate_if_source_language_changed(recipe_origin, recipe)

        case Map.get(attrs, "image_url") do
          nil ->
            :ok

          _image_url ->
            %{
              recipe_id: recipe.id,
              origin_url: recipe_origin.image_url,
              new_url: recipe.image_url
            }
            |> Mehungry.RecipeCreationWorker.new()
            |> Oban.insert()
        end

        # Re-run the recipe filter on the edited recipe (Food.RecipeQuality): a
        # failed recipe stays private until it passes, a passing one that now
        # fails goes private.
        {:ok, Mehungry.Food.RecipeQuality.check_after_save(recipe, attrs, :update)}

      {:error, changeset} ->
        Logger.warning("Trying to save with errors #{inspect(changeset.errors)} ")
        result
    end
  end

  def create_post_from_recipe(%Recipe{} = recipe) do
    Mehungry.Posts.create_post(recipe)
  end

  def put_nutrient_info(%Ecto.Changeset{valid?: true} = changeset, attrs) do
    start = System.monotonic_time()

    {primary_size, nutrients, coverage} =
      Mehungry.Food.NutrientCalculation.calculate_recipe_nutrition_value_with_coverage(attrs)

    if Enum.empty?(nutrients) do
      duration =
        (System.monotonic_time() - start) |> System.convert_time_unit(:native, :millisecond)

      Logger.warning("nutrition calculation(empty): #{duration}ms for recipe")

      # Clear any stale claims — a recipe that lost its nutrition can't keep a
      # "High in Iron" badge.
      changeset
      |> Ecto.Changeset.put_change(:badges, [])
      |> Ecto.Changeset.put_change(:nutrient_coverage, coverage * 1.0)
    else
      nutrients =
        nutrients
        |> Enum.map(fn x -> Map.new([{x.name, x}]) end)
        |> Enum.reduce(&Map.merge/2)

      duration =
        (System.monotonic_time() - start)
        |> System.convert_time_unit(:native, :millisecond)

      Logger.warning("nutrition calculation: #{duration}ms for recipe")

      changeset
      |> Ecto.Changeset.put_change(:nutrients, nutrients)
      |> Ecto.Changeset.put_change(:primary_nutrients_size, primary_size)
      |> Ecto.Changeset.put_change(:badges, compute_badges(nutrients, attrs, coverage))
      # Kept so the nutrition hashtags (Food.NutritionTags) can apply the same
      # coverage floor later, from the stored recipe alone.
      |> Ecto.Changeset.put_change(:nutrient_coverage, coverage * 1.0)
    end
  end

  # Per-serving nutrient-claim badges (see Food.NutrientClaims). `nutrients` here
  # is the freshly-built **atom-keyed** tree; NutrientClaims/`find_nutrient` read
  # the **string-keyed** JSONB shape, so round-trip through JSON first — this is
  # exactly what Ecto persists and reloads, so stored badges match a derive-on-
  # read of the same recipe. `coverage` is the recipe's mass-weighted
  # nutrient-data coverage ratio; NutrientClaims suppresses all badges below its
  # floor so a recipe built mostly from data-less ingredients can't over-claim.
  defp compute_badges(nutrients, attrs, coverage) do
    servings = Map.get(attrs, :servings) || Map.get(attrs, "servings")

    nutrients
    |> Jason.encode!()
    |> Jason.decode!()
    |> NutrientClaims.badges_for_storage(servings, coverage: coverage)
  end

  # Checks that every new/modified recipe ingredient has a resolvable
  # unit-to-gram mapping and adds a user-visible changeset error for each
  # missing IngredientPortion.  Called in both create_recipe and update_recipe
  # so the user receives the error immediately rather than silently getting
  # wrong nutrition values later.
  # Application-level uniqueness for a user's recipe titles. The DB `title_user_index`
  # is not created (see the create_recipes migration), so the schema's
  # `unique_constraint` never fires; this query-based check enforces it at save
  # time with a friendly, field-level message. Excludes the recipe itself on update.
  # (Small race window under concurrent submits — acceptable for this surface.)
  defp validate_title_unique(changeset) do
    user_id = Ecto.Changeset.get_field(changeset, :user_id)
    title = Ecto.Changeset.get_field(changeset, :title)
    current_id = Ecto.Changeset.get_field(changeset, :id)

    if is_nil(user_id) or is_nil(title) or title == "" do
      changeset
    else
      query = from(r in Recipe, where: r.user_id == ^user_id and r.title == ^title)
      query = if current_id, do: from(r in query, where: r.id != ^current_id), else: query

      if Repo.exists?(query) do
        Ecto.Changeset.add_error(
          changeset,
          :title,
          "you already have a recipe with this title"
        )
      else
        changeset
      end
    end
  end

  defp validate_ingredient_units_in_changeset(changeset) do
    ri_changesets = Ecto.Changeset.get_change(changeset, :recipe_ingredients) || []

    ingredient_params =
      ri_changesets
      |> Enum.reject(fn cs -> cs.action == :delete end)
      # Only validate rows the user actually touched: brand-new rows, or existing
      # rows whose unit/ingredient selection changed. Legacy rows are re-submitted
      # unchanged by the edit form and may predate their IngredientPortion (see
      # Mehungry.ReconcileRecipeIngredientPortions) — flagging those would make an
      # old recipe unsaveable even when the edit doesn't touch the offending row.
      |> Enum.filter(&unit_selection_touched?/1)
      |> Enum.map(fn cs ->
        %{
          ingredient_id: Ecto.Changeset.get_field(cs, :ingredient_id),
          measurement_unit_id: Ecto.Changeset.get_field(cs, :measurement_unit_id)
        }
      end)
      |> Enum.reject(fn p -> is_nil(p.ingredient_id) or is_nil(p.measurement_unit_id) end)

    case Mehungry.Food.NutrientCalculation.validate_ingredient_units(ingredient_params) do
      :ok ->
        changeset

      {:error, missing} ->
        Enum.reduce(missing, changeset, fn %{ingredient_name: name, unit_name: unit}, cs ->
          Ecto.Changeset.add_error(
            cs,
            :recipe_ingredients,
            "Ingredient '#{name}' has no portion defined for unit '#{unit}'. " <>
              "Add it in the ingredient editor or choose a different unit."
          )
        end)
    end
  end

  # A row is worth validating when it is new (no persisted id) or when this save
  # actually changes what unit/ingredient it resolves to. `unit_selection` is the
  # form's picker; `measurement_unit_id`/`ingredient_portion_id`/`ingredient_id`
  # cover non-form callers.
  defp unit_selection_touched?(%Ecto.Changeset{data: %{id: nil}}), do: true

  defp unit_selection_touched?(%Ecto.Changeset{} = cs) do
    Enum.any?(
      [:unit_selection, :measurement_unit_id, :ingredient_portion_id, :ingredient_id],
      &Map.has_key?(cs.changes, &1)
    )
  end

  defp get_recipe_hashtags(attrs) do
    case is_nil(attrs["description"]) do
      true ->
        case is_nil(attrs[:description]) do
          true ->
            []

          false ->
            get_hashtags_string(attrs[:description])
        end

      false ->
        get_hashtags_string(attrs["description"])
    end
  end

  # Match a `#` followed by one or more letters/numbers/underscore/hyphen. This
  # keeps surrounding punctuation (`#vegan,`, `(#dinner)`) and any whitespace from
  # ending up in the tag title, and is Unicode-aware so non-Latin tags (Greek,
  # etc.) survive. A bare `#` with no word chars matches nothing.
  @hashtag_regex ~r/#([\p{L}\p{N}_-]+)/u

  defp get_hashtags_string(the_string) do
    @hashtag_regex
    |> Regex.scan(the_string, capture: :all_but_first)
    |> Enum.map(fn [title] -> title end)
    |> Enum.uniq()
    |> Enum.map(fn title ->
      case Mehungry.Hashtag.get_hashtag_by_title(title) do
        nil -> %{hashtag: %{title: title}}
        existing -> %{"hashtag_id" => existing.id}
      end
    end)
  end

  @doc """
  Ensures a recipe is connected to every hashtag it should have. This is the one
  shared reconciliation routine behind manual/AI/bot creation and the admin
  reconciliation sweep, so those paths can never diverge.

  It is idempotent, and additive **except for diet claims the ingredients
  contradict** (a `#vegetarian` on a recipe with anchovies): those are never
  linked, are unlinked if already present, and are removed from the description —
  see `Mehungry.Food.DietClassifier`. It computes the desired title set as the
  union of

    * the `#tags` parsed out of the recipe's `description` (reconnect), and
    * the diet tags `Mehungry.Food.DietClassifier` derives from the recipe's
      ingredient categories (`#vegan`/`#vegetarian`),

  then get-or-creates each desired `Hashtag` and inserts a `RecipeHashtag` join
  row for any title not already linked. Apart from contradicted diet claims it
  never deletes join rows, and it never deletes hashtags — stale tags are left to
  be reclaimed (deleting a recipe leaves its hashtags alone). Returns `{:ok, added_count}`, or `{:error, :not_found}` if the recipe
  is gone.

  Accepts a `%Recipe{}` or an id.
  """
  def ensure_recipe_hashtags(%Recipe{id: id}), do: ensure_recipe_hashtags(id)

  def ensure_recipe_hashtags(recipe_id) do
    case Repo.get(Recipe, recipe_id) do
      nil ->
        {:error, :not_found}

      recipe ->
        recipe
        |> Repo.preload(recipe_hashtags: [:hashtag], recipe_ingredients: [ingredient: :category])
        |> reconcile_hashtags()
    end
  end

  defp reconcile_hashtags(recipe) do
    description_titles = parse_hashtag_titles(recipe.description)
    # The tags the recipe earns: diet from its ingredients, nutrition from its
    # numbers. Both are also the only way to hold those tags (see `unearned`).
    diet_titles = DietClassifier.classify(recipe) ++ NutritionTags.for_recipe(recipe)

    linked =
      recipe.recipe_hashtags
      |> Enum.filter(fn rh -> rh.hashtag && rh.hashtag.title end)
      |> Enum.map(fn rh -> {rh.id, rh.hashtag.title} end)

    # Diet and nutrition claims (#vegetarian, #dairy-free, #high-protein, …) the
    # recipe has not earned. They are not linked, are unlinked if a past save
    # linked them, and are taken out of the description — see DietClassifier and
    # NutritionTags, "claims are earned".
    claimed = description_titles ++ Enum.map(linked, &elem(&1, 1))

    unearned =
      MapSet.new(
        DietClassifier.unearned_claims(recipe, claimed) ++
          NutritionTags.unearned_claims(recipe, claimed)
      )

    removed = retract_unearned_claims(recipe, linked, unearned)

    existing =
      linked
      |> Enum.map(&elem(&1, 1))
      |> Enum.reject(&MapSet.member?(unearned, &1))
      |> MapSet.new()

    added =
      (description_titles ++ diet_titles)
      |> Enum.uniq()
      |> Enum.reject(&(MapSet.member?(existing, &1) or MapSet.member?(unearned, &1)))
      |> Enum.count(fn title -> link_hashtag(recipe.id, title) == :ok end)

    if removed, do: invalidate_recipe_cache(recipe.id)

    {:ok, added}
  end

  # Unlinks the unearned diet hashtags and strips them from the description.
  # Returns whether anything changed.
  defp retract_unearned_claims(recipe, linked, unearned) do
    if MapSet.size(unearned) == 0 do
      false
    else
      link_ids = for {id, title} <- linked, MapSet.member?(unearned, title), do: id

      if link_ids != [],
        do: Repo.delete_all(from rh in RecipeHashtag, where: rh.id in ^link_ids)

      description = strip_hashtags(recipe.description, unearned)

      if description != recipe.description do
        Repo.update_all(from(r in Recipe, where: r.id == ^recipe.id),
          set: [description: description]
        )
      end

      Logger.warning(
        "Recipe #{recipe.id}: removed diet/nutrition tags it has not earned: " <>
          Enum.join(unearned, ", ")
      )

      true
    end
  end

  # Removes each `#title` (whole tag only, with the whitespace before it) from a
  # description.
  defp strip_hashtags(nil, _titles), do: nil

  defp strip_hashtags(description, titles) do
    Enum.reduce(titles, description, fn title, acc ->
      Regex.replace(~r/[ \t]*##{Regex.escape(title)}(?![\p{L}\p{N}_-])/ui, acc, "")
    end)
  end

  # Bare titles parsed out of the description (no DB lookup), same regex/dedup as
  # get_hashtags_string/1 but without the create-or-reuse mapping.
  defp parse_hashtag_titles(nil), do: []

  defp parse_hashtag_titles(description) do
    @hashtag_regex
    |> Regex.scan(description, capture: :all_but_first)
    |> Enum.map(fn [title] -> title end)
    |> Enum.uniq()
  end

  defp link_hashtag(recipe_id, title) do
    hashtag = get_or_create_hashtag(title)

    %RecipeHashtag{}
    |> RecipeHashtag.changeset(%{"recipe_id" => recipe_id, "hashtag_id" => hashtag.id})
    |> Repo.insert()
    |> case do
      {:ok, _} -> :ok
      {:error, _changeset} -> :noop
    end
  end

  defp get_or_create_hashtag(title) do
    case Hashtag.get_hashtag_by_title(title) do
      nil ->
        %Hashtag{}
        |> Hashtag.changeset(%{title: title})
        |> Repo.insert()
        |> case do
          {:ok, hashtag} -> hashtag
          # Lost a race to a concurrent insert — the unique(:title) constraint
          # fired; re-read the row the other writer created.
          {:error, _changeset} -> Hashtag.get_hashtag_by_title(title)
        end

      existing ->
        existing
    end
  end

  # ── Recipe social graphics (insight share cards) ───────────────────────────

  @doc "Persist a generated insight graphic row for a recipe."
  def create_recipe_social_graphic(attrs) do
    %RecipeSocialGraphic{}
    |> RecipeSocialGraphic.changeset(attrs)
    |> Repo.insert()
  end

  @doc "Persist a generated shareable weekly-plan card row for a user."
  def create_weekly_plan_graphic(attrs) do
    %WeeklyPlanGraphic{}
    |> WeeklyPlanGraphic.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  The most recently generated weekly-plan card for a user's week, or `nil`. Lets
  the share UI show the existing card instead of forcing a regenerate.
  """
  def latest_weekly_plan_graphic(user_id, %Date{} = week_start) do
    Repo.one(
      from(g in WeeklyPlanGraphic,
        where: g.user_id == ^user_id and g.week_start == ^week_start,
        order_by: [desc: g.id],
        limit: 1
      )
    )
  end

  @doc "The most recently generated insight graphic for a recipe, or `nil`."
  def latest_recipe_social_graphic(recipe_id) do
    Repo.one(
      from(g in RecipeSocialGraphic,
        where: g.recipe_id == ^recipe_id,
        order_by: [desc: g.id],
        limit: 1
      )
    )
  end

  @doc """
  The ids of the `recipes` whose newest insight graphic was made from their
  current cover (`share_image_options/1`'s `graphic_current?`) — in one query.
  """
  def current_social_graphic_ids(recipes) do
    covers =
      for %{id: id, image_url: url} <- recipes,
          is_binary(url) and url != "",
          into: %{},
          do: {id, url}

    if covers == %{} do
      MapSet.new()
    else
      ids = Map.keys(covers)

      from(g in RecipeSocialGraphic,
        where: g.recipe_id in ^ids,
        distinct: g.recipe_id,
        order_by: [asc: g.recipe_id, desc: g.id],
        select: {g.recipe_id, g.source_image_url}
      )
      |> Repo.all()
      |> Enum.filter(fn {id, source} -> covers[id] == source end)
      |> MapSet.new(fn {id, _source} -> id end)
    end
  end

  @doc """
  The images a recipe can be posted with: its cover photo and, when one was
  generated, the newest insight graphic.

      %{cover: url | nil, graphic: url | nil, graphic_current?: boolean, default: :cover | :graphic}

  `graphic_current?` is true only when the graphic is known to be built from the
  recipe's current cover; a graphic made from an earlier cover (or before the
  source was recorded) is still offered but never the default — otherwise a
  replaced cover would keep going out with its old photo.
  """
  def share_image_options(%Recipe{} = recipe) do
    cover = if recipe.image_url in [nil, ""], do: nil, else: recipe.image_url

    {graphic, current?} =
      case latest_recipe_social_graphic(recipe.id) do
        %RecipeSocialGraphic{image_url: url, source_image_url: source}
        when is_binary(url) and url != "" ->
          {url, not is_nil(cover) and source == cover}

        _ ->
          {nil, false}
      end

    default = if (graphic && current?) || (is_nil(cover) and graphic), do: :graphic, else: :cover
    %{cover: cover, graphic: graphic, graphic_current?: current?, default: default}
  end

  @doc """
  Returns the recipe with `image_url` set to the image it should be posted with:
  `:graphic` (the newest insight graphic), `:cover` (the recipe's own photo), or
  `:auto` — the graphic only when it was built from the current cover
  (`share_image_options/1`).
  """
  def recipe_with_share_image(%Recipe{} = recipe, choice \\ :auto) do
    %{recipe | image_url: share_image_url(recipe, share_image_options(recipe), choice)}
  end

  @doc """
  The URL of the image `choice` (`:graphic`, `:cover` or `:auto`) stands for,
  given the recipe's already-loaded `share_image_options/1` — no query. The one
  rule behind `recipe_with_share_image/2` and the share dialog's preview.
  """
  def share_image_url(%Recipe{} = recipe, options, choice) do
    choice = if choice == :auto, do: options.default, else: choice

    case {choice, options} do
      {:graphic, %{graphic: url}} when is_binary(url) -> url
      _ -> recipe.image_url
    end
  end
end
