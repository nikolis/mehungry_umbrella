defmodule Mehungry.AI.Bot do
  import Ecto.Query

  alias Mehungry.Repo
  alias Mehungry.Posts

  alias Mehungry.AI.Bot.{
    AiBotConfig,
    AiBotRecipe,
    Persona,
    RecipeOrder,
    RecipeSetup,
    RecipeSetupIngredient,
    RecipeTranslation,
    SocialMediaPostLog,
    WeekConfig,
    DayConfig
  }

  # ── Config ──────────────────────────────────────────────────────────────────

  def list_bot_configs do
    AiBotConfig
    |> order_by([c], desc: c.year, desc: c.month)
    |> preload(:bot_user)
    |> Repo.all()
  end

  @setup_preload [:persona, :condition, seed_ingredients: :ingredient]

  def get_bot_config!(id) do
    Repo.get!(AiBotConfig, id)
    |> Repo.preload([:bot_user, :condition, recipe_setup: @setup_preload])
  end

  def get_active_config_for_month(month, year) do
    AiBotConfig
    |> where([c], c.month == ^month and c.year == ^year and c.active == true)
    |> preload([:bot_user, :condition, recipe_setup: ^@setup_preload])
    |> Repo.one()
  end

  def create_bot_config(attrs \\ %{}) do
    %AiBotConfig{}
    |> AiBotConfig.changeset(attrs)
    |> Repo.insert()
  end

  def update_bot_config(%AiBotConfig{} = config, attrs) do
    config
    |> AiBotConfig.changeset(attrs)
    |> Repo.update()
  end

  def delete_bot_config(%AiBotConfig{} = config), do: Repo.delete(config)

  def change_bot_config(%AiBotConfig{} = config, attrs \\ %{}) do
    AiBotConfig.changeset(config, attrs)
  end

  # ── Bot Recipes ──────────────────────────────────────────────────────────────

  def list_pending_recipes do
    list_bot_recipes("pending_review")
  end

  def list_bot_recipes("all") do
    AiBotRecipe
    |> order_by([r], asc: r.scheduled_date, asc: r.meal_type)
    |> preload([:recipe, :bot_config])
    |> Repo.all()
  end

  def list_bot_recipes(status) do
    AiBotRecipe
    |> where([r], r.status == ^status)
    |> order_by([r], asc: r.scheduled_date, asc: r.meal_type)
    |> preload([:recipe, :bot_config])
    |> Repo.all()
  end

  def count_pending_reviews do
    AiBotRecipe
    |> where([r], r.status == "pending_review")
    |> Repo.aggregate(:count)
  end

  def list_recipes_for_date(date) do
    AiBotRecipe
    |> where([r], r.scheduled_date == ^date)
    |> order_by([r], r.meal_type)
    |> preload([:recipe, :bot_config, :social_media_post_logs])
    |> Repo.all()
  end

  def get_bot_recipe!(id) do
    AiBotRecipe
    |> Repo.get!(id)
    |> Repo.preload([
      :bot_config,
      :recipe_order,
      recipe: [
        recipe_ingredients: [:ingredient, :measurement_unit, :ingredient_portion],
        recipe_hashtags: []
      ]
    ])
  end

  @doc """
  The bot user that owns a recipe's social posts: from its calendar `bot_config`,
  or its ad-hoc `recipe_order` when there is no config (order recipes carry
  `bot_config_id: nil`). Requires `:bot_config`/`:recipe_order` to be preloaded;
  returns nil when neither is present.
  """
  def owner_bot_user_id(%AiBotRecipe{} = bot_recipe) do
    case bot_recipe.bot_config do
      %AiBotConfig{bot_user_id: id} when not is_nil(id) ->
        id

      _ ->
        case bot_recipe.recipe_order do
          %RecipeOrder{bot_user_id: id} when not is_nil(id) -> id
          _ -> nil
        end
    end
  end

  def list_untracked_bot_recipes(bot_user_id) do
    tracked_ids =
      AiBotRecipe
      |> select([r], r.recipe_id)
      |> Repo.all()

    Mehungry.Food.Recipe
    |> where([r], r.user_id == ^bot_user_id and r.id not in ^tracked_ids)
    |> order_by([r], asc: r.inserted_at)
    |> Repo.all()
  end

  def import_single_recipe(recipe_id, %AiBotConfig{} = config, scheduled_date) do
    meal_types = AiBotConfig.meal_types()

    existing_meal_types =
      AiBotRecipe
      |> where([r], r.bot_config_id == ^config.id and r.scheduled_date == ^scheduled_date)
      |> select([r], r.meal_type)
      |> Repo.all()

    meal_type =
      Enum.find(meal_types, "lunch", fn mt -> mt not in existing_meal_types end)

    create_bot_recipe(%{
      recipe_id: recipe_id,
      bot_config_id: config.id,
      meal_type: meal_type,
      scheduled_date: scheduled_date,
      status: "pending_review"
    })
  end

  def dismiss_untracked_recipe(recipe_id, %AiBotConfig{} = config) do
    create_bot_recipe(%{
      recipe_id: recipe_id,
      bot_config_id: config.id,
      meal_type: "lunch",
      scheduled_date: Date.utc_today(),
      status: "rejected"
    })
  end

  def bot_recipe_exists?(bot_config_id, meal_type, scheduled_date) do
    AiBotRecipe
    |> where(
      [r],
      r.bot_config_id == ^bot_config_id and r.meal_type == ^meal_type and
        r.scheduled_date == ^scheduled_date
    )
    |> Repo.exists?()
  end

  def create_bot_recipe(attrs \\ %{}) do
    %AiBotRecipe{}
    |> AiBotRecipe.changeset(attrs)
    |> Repo.insert()
  end

  def approve_recipe(%AiBotRecipe{} = bot_recipe) do
    with {:ok, updated} <-
           bot_recipe
           |> AiBotRecipe.changeset(%{status: "approved"})
           |> Repo.update() do
      :ok = set_recipe_private(bot_recipe.recipe_id, false)
      recipe = Repo.get!(Mehungry.Food.Recipe, bot_recipe.recipe_id)
      ensure_posts_for_recipe(recipe)
      {:ok, updated}
    end
  end

  defp ensure_posts_for_recipe(recipe) do
    unless Posts.post_exists_for?(recipe.id, nil) do
      Posts.create_post(recipe)
    end

    recipe.id
    |> list_translations_for_recipe()
    |> Enum.each(fn translation ->
      unless Posts.post_exists_for?(recipe.id, translation.language_name) do
        Posts.create_post_for_translation(recipe, translation)
      end
    end)
  end

  @doc """
  Rejects a bot recipe **and takes it off the site**. Bot recipes are saved
  public at generation (before review), so a status-only reject used to leave
  rejected recipes browsable and in the sitemap. Making the recipe private
  hides it from browse, search, the feed and the sitemap. The row is kept, so
  the rejection stays auditable and an approval can still re-publish it.
  """
  def reject_recipe(%AiBotRecipe{} = bot_recipe) do
    Repo.transaction(fn ->
      with {:ok, updated} <-
             bot_recipe |> AiBotRecipe.changeset(%{status: "rejected"}) |> Repo.update(),
           :ok <- set_recipe_private(bot_recipe.recipe_id, true) do
        updated
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp set_recipe_private(nil, _private), do: :ok

  defp set_recipe_private(recipe_id, private) do
    from(r in Mehungry.Food.Recipe, where: r.id == ^recipe_id)
    |> Repo.update_all(set: [private: private])

    Mehungry.Food.Recipes.invalidate_recipe_cache(recipe_id)
    :ok
  end

  def mark_published(%AiBotRecipe{} = bot_recipe) do
    bot_recipe
    |> AiBotRecipe.changeset(%{status: "published"})
    |> Repo.update()
  end

  # ── Week Configs ─────────────────────────────────────────────────────────────

  def week_number_of_month(%Date{day: day}), do: div(day - 1, 7) + 1

  def list_week_configs(bot_config_id) do
    WeekConfig
    |> where([w], w.bot_config_id == ^bot_config_id)
    |> order_by([w], w.week_number)
    |> Repo.all()
  end

  def get_week_config(bot_config_id, week_number) do
    WeekConfig
    |> where([w], w.bot_config_id == ^bot_config_id and w.week_number == ^week_number)
    |> Repo.one()
  end

  def upsert_week_config(attrs) do
    bot_config_id = attrs[:bot_config_id] || attrs["bot_config_id"]
    week_number = attrs[:week_number] || attrs["week_number"]
    existing = get_week_config(bot_config_id, week_number)

    case existing do
      nil ->
        %WeekConfig{}
        |> WeekConfig.changeset(attrs)
        |> Repo.insert()

      wc ->
        wc
        |> WeekConfig.changeset(attrs)
        |> Repo.update()
    end
  end

  def delete_week_config(%WeekConfig{} = wc), do: Repo.delete(wc)

  # ── Day Configs ───────────────────────────────────────────────────────────────

  def list_day_configs(bot_config_id) do
    DayConfig
    |> where([d], d.bot_config_id == ^bot_config_id)
    |> order_by([d], d.date)
    |> Repo.all()
  end

  def get_day_config(bot_config_id, date) do
    DayConfig
    |> where([d], d.bot_config_id == ^bot_config_id and d.date == ^date)
    |> Repo.one()
  end

  def upsert_day_config(attrs) do
    bot_config_id = attrs[:bot_config_id] || attrs["bot_config_id"]
    date = attrs[:date] || attrs["date"]
    existing = get_day_config(bot_config_id, date)

    case existing do
      nil ->
        %DayConfig{}
        |> DayConfig.changeset(attrs)
        |> Repo.insert()

      dc ->
        dc
        |> DayConfig.changeset(attrs)
        |> Repo.update()
    end
  end

  def delete_day_config(%DayConfig{} = dc), do: Repo.delete(dc)

  def get_context_for_date(%AiBotConfig{} = config, date) do
    week_num = week_number_of_month(date)
    week = get_week_config(config.id, week_num)
    day = get_day_config(config.id, date)

    setup =
      resolve_setup([
        day && day.recipe_setup_id,
        week && week.recipe_setup_id,
        config.recipe_setup_id
      ])

    %{
      month_theme: config.theme,
      week_theme: week && week.theme,
      day_focus: day && day.focus_hint,
      setup: setup
    }
  end

  # First non-nil setup id wins (day → week → config), preloaded ready for the
  # brief builder.
  defp resolve_setup(ids) do
    case Enum.find(ids, & &1) do
      nil -> nil
      id -> get_recipe_setup(id)
    end
  end

  # ── Personas ─────────────────────────────────────────────────────────────────

  def list_personas do
    Persona
    |> order_by([p], asc: p.name)
    |> Repo.all()
  end

  def list_active_personas do
    Persona
    |> where([p], p.active == true)
    |> order_by([p], asc: p.name)
    |> Repo.all()
  end

  def get_persona!(id), do: Repo.get!(Persona, id)

  def create_persona(attrs \\ %{}) do
    %Persona{}
    |> Persona.changeset(attrs)
    |> Repo.insert()
  end

  def update_persona(%Persona{} = persona, attrs) do
    persona
    |> Persona.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a persona. Setups that reference it have their `persona_id` nilified
  by the FK (`on_delete: :nilify_all`). Returns `{:error, :referenced}` instead
  of raising if some other constraint still blocks the delete.
  """
  def delete_persona(%Persona{} = persona) do
    Repo.delete(persona)
  rescue
    Ecto.ConstraintError -> {:error, :referenced}
  end

  def change_persona(%Persona{} = persona, attrs \\ %{}) do
    Persona.changeset(persona, attrs)
  end

  # ── Recipe Setups ────────────────────────────────────────────────────────────

  def list_recipe_setups do
    RecipeSetup
    |> order_by([s], asc: s.name)
    |> preload([:persona, :condition])
    |> Repo.all()
  end

  def list_active_recipe_setups do
    RecipeSetup
    |> where([s], s.active == true)
    |> order_by([s], asc: s.name)
    |> preload([:persona, :condition])
    |> Repo.all()
  end

  @doc "Get a fully-preloaded setup, or nil."
  def get_recipe_setup(nil), do: nil

  def get_recipe_setup(id) do
    RecipeSetup
    |> Repo.get(id)
    |> Repo.preload(@setup_preload)
  end

  def get_recipe_setup!(id) do
    RecipeSetup
    |> Repo.get!(id)
    |> Repo.preload(@setup_preload)
  end

  def create_recipe_setup(attrs \\ %{}) do
    %RecipeSetup{}
    |> RecipeSetup.changeset(attrs)
    |> Repo.insert()
  end

  def update_recipe_setup(%RecipeSetup{} = setup, attrs) do
    setup
    |> RecipeSetup.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a setup along with its dependent rows. Seed ingredients and any recipe
  orders cascade (FK `on_delete: :delete_all`); configs/week/day rows that
  reference it are nilified. Returns `{:error, :referenced}` instead of raising
  if a constraint still blocks the delete.
  """
  def delete_recipe_setup(%RecipeSetup{} = setup) do
    Repo.delete(setup)
  rescue
    Ecto.ConstraintError -> {:error, :referenced}
  end

  def change_recipe_setup(%RecipeSetup{} = setup, attrs \\ %{}) do
    RecipeSetup.changeset(setup, attrs)
  end

  # ── Setup seed ingredients ───────────────────────────────────────────────────

  def list_setup_ingredients(recipe_setup_id) do
    RecipeSetupIngredient
    |> where([si], si.recipe_setup_id == ^recipe_setup_id)
    |> preload(:ingredient)
    |> Repo.all()
  end

  def add_setup_ingredient(attrs \\ %{}) do
    %RecipeSetupIngredient{}
    |> RecipeSetupIngredient.changeset(attrs)
    |> Repo.insert(
      on_conflict: :nothing,
      conflict_target: [:recipe_setup_id, :ingredient_id, :role]
    )
  end

  def delete_setup_ingredient(%RecipeSetupIngredient{} = si), do: Repo.delete(si)

  def get_setup_ingredient!(id) do
    RecipeSetupIngredient |> Repo.get!(id) |> Repo.preload(:ingredient)
  end

  @doc """
  Seed a setup's ingredient roles from its linked condition: the condition's
  encouraged ingredients become `primary`, its discouraged ones become `avoid`.
  Existing rows are left untouched (insert is conflict-safe).
  """
  def populate_setup_ingredients_from_condition(%RecipeSetup{condition_id: nil}), do: {:ok, 0}

  def populate_setup_ingredients_from_condition(%RecipeSetup{} = setup) do
    %{encouraged: encouraged, discouraged: discouraged} =
      Mehungry.Health.ingredient_guidance_for_condition(setup.condition_id)

    rows =
      Enum.map(encouraged, &{&1.id, "primary"}) ++ Enum.map(discouraged, &{&1.id, "avoid"})

    count =
      Enum.reduce(rows, 0, fn {ingredient_id, role}, acc ->
        case add_setup_ingredient(%{
               recipe_setup_id: setup.id,
               ingredient_id: ingredient_id,
               role: role
             }) do
          {:ok, %{id: id}} when not is_nil(id) -> acc + 1
          _ -> acc
        end
      end)

    {:ok, count}
  end

  # ── Recipe Orders ────────────────────────────────────────────────────────────

  def list_recipe_orders do
    RecipeOrder
    |> order_by([o], desc: o.inserted_at)
    |> preload([:recipe_setup, :bot_user])
    |> Repo.all()
  end

  def get_recipe_order!(id) do
    RecipeOrder
    |> Repo.get!(id)
    |> Repo.preload(recipe_setup: @setup_preload, bot_user: [])
  end

  def create_recipe_order(attrs \\ %{}) do
    %RecipeOrder{}
    |> RecipeOrder.changeset(attrs)
    |> Repo.insert()
  end

  def update_recipe_order(%RecipeOrder{} = order, attrs) do
    order
    |> RecipeOrder.changeset(attrs)
    |> Repo.update()
  end

  def change_recipe_order(%RecipeOrder{} = order, attrs \\ %{}) do
    RecipeOrder.changeset(order, attrs)
  end

  @doc """
  Deletes a recipe order. Generated `ai_bot_recipes` keep their rows — the FK
  nilifies their `recipe_order_id` (`on_delete: :nilify_all`) so already-produced
  recipes survive in the review queue. Returns `{:error, :referenced}` instead of
  raising if a constraint still blocks the delete.
  """
  def delete_recipe_order(%RecipeOrder{} = order) do
    Repo.delete(order)
  rescue
    Ecto.ConstraintError -> {:error, :referenced}
  end

  def increment_order_completed(%RecipeOrder{} = order) do
    {1, [count]} =
      RecipeOrder
      |> where([o], o.id == ^order.id)
      |> select([o], o.completed_count)
      |> Repo.update_all(inc: [completed_count: 1])

    count
  end

  # ── Brief builder ────────────────────────────────────────────────────────────

  @doc """
  Build the structured creative brief passed to `RecipeAgent.run/2` from a
  resolved setup. Returns `nil` when there is no setup (agent falls back to
  its generic voice). Seed ingredients are grouped by role.
  """
  def build_brief(nil), do: nil

  def build_brief(%RecipeSetup{} = setup) do
    by_role =
      (setup.seed_ingredients || [])
      |> Enum.group_by(& &1.role, &(&1.ingredient && &1.ingredient.name))
      |> Map.new(fn {role, names} -> {role, Enum.reject(names, &is_nil/1)} end)

    [
      cuisine: setup_cuisine(setup),
      persona: setup.persona,
      origin: setup.origin,
      story: setup.story,
      seed_ingredients: by_role
    ]
  end

  @doc """
  The cuisine that should anchor generation for a setup: the explicit `cuisine`
  field when set, otherwise a best-effort derivation from the free-text `origin`
  (last place segment → demonym, e.g. "Rethymno -> Crete -> Greece" → "Greek").
  Returns `nil` when neither yields anything.
  """
  def setup_cuisine(nil), do: nil

  def setup_cuisine(%RecipeSetup{cuisine: c, origin: origin}) do
    case c && String.trim(c) do
      nil -> derive_cuisine(origin)
      "" -> derive_cuisine(origin)
      trimmed -> trimmed
    end
  end

  # Very small heuristic: take the last "place" in an arrow/comma path and map a
  # handful of common country names to their culinary demonym. Anything we don't
  # recognize is returned verbatim so the origin still carries *some* signal.
  # This is intentionally shallow — an admin who cares sets `cuisine` explicitly.
  @country_to_cuisine %{
    "greece" => "Greek",
    "italy" => "Italian",
    "france" => "French",
    "spain" => "Spanish",
    "mexico" => "Mexican",
    "japan" => "Japanese",
    "china" => "Chinese",
    "india" => "Indian",
    "thailand" => "Thai",
    "turkey" => "Turkish",
    "lebanon" => "Lebanese",
    "morocco" => "Moroccan",
    "vietnam" => "Vietnamese",
    "korea" => "Korean",
    "portugal" => "Portuguese"
  }

  def derive_cuisine(nil), do: nil

  def derive_cuisine(origin) when is_binary(origin) do
    last =
      origin
      |> String.split(~r/->|→|,|\//)
      |> List.last()
      |> to_string()
      |> String.trim()

    cond do
      last == "" -> nil
      true -> Map.get(@country_to_cuisine, String.downcase(last), last)
    end
  end

  # ── Translations ─────────────────────────────────────────────────────────────

  def get_recipe_translation(recipe_id, language_name) do
    RecipeTranslation
    |> where([t], t.recipe_id == ^recipe_id and t.language_name == ^language_name)
    |> Repo.one()
  end

  def list_translations_for_recipe(recipe_id) do
    RecipeTranslation
    |> where([t], t.recipe_id == ^recipe_id)
    |> Repo.all()
  end

  def upsert_recipe_translation(attrs) do
    existing =
      get_recipe_translation(
        attrs[:recipe_id] || attrs["recipe_id"],
        attrs[:language_name] || attrs["language_name"]
      )

    case existing do
      nil ->
        %RecipeTranslation{}
        |> RecipeTranslation.changeset(attrs)
        |> Repo.insert()

      translation ->
        translation
        |> RecipeTranslation.changeset(attrs)
        |> Repo.update()
    end
  end

  def change_recipe_translation(%RecipeTranslation{} = translation, attrs \\ %{}) do
    RecipeTranslation.changeset(translation, attrs)
  end

  # ── Post Logs ────────────────────────────────────────────────────────────────

  def create_post_log(attrs \\ %{}) do
    %SocialMediaPostLog{}
    |> SocialMediaPostLog.changeset(attrs)
    |> Repo.insert()
  end

  def list_post_logs_for_bot_recipe(ai_bot_recipe_id) do
    SocialMediaPostLog
    |> where([l], l.ai_bot_recipe_id == ^ai_bot_recipe_id)
    |> order_by([l], l.inserted_at)
    |> Repo.all()
  end

  def platforms_successfully_posted(ai_bot_recipe_id, language_name) do
    SocialMediaPostLog
    |> where(
      [l],
      l.ai_bot_recipe_id == ^ai_bot_recipe_id and l.language_name == ^language_name and
        l.status == "ok"
    )
    |> select([l], l.platform)
    |> distinct(true)
    |> Repo.all()
  end

  def all_languages_published?(ai_bot_recipe_id, languages) do
    logged_langs =
      SocialMediaPostLog
      |> where([l], l.ai_bot_recipe_id == ^ai_bot_recipe_id and l.status in ["ok", "skipped"])
      |> select([l], l.language_name)
      |> Repo.all()

    Enum.all?(languages, &(&1 in logged_langs))
  end
end
