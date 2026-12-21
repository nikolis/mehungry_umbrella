defmodule MehungryWeb.Router do
  use MehungryWeb, :router
  import Phoenix.LiveDashboard.Router

  import MehungryWeb.UserAuth
  import MehungryWeb.PathPlug
  import MehungryWeb.RouterHelpers

  pipeline :browser do
    plug(:accepts, ["html"])
    plug(:fetch_session)
    plug(MehungryWeb.Plugs.CookieConsent)
    plug(MehungryWeb.Plugs.CaptureAcquisition)
    plug(Plug.CSRFProtection)
    plug(:fetch_live_flash)
    plug(:put_root_layout, {MehungryWeb.LayoutView, :root})
    plug(:protect_from_forgery)
    plug(:put_secure_browser_headers)
    plug(:fetch_path_info)
    plug(:fetch_current_user)
    plug(MehungryWeb.Plugs.SetLocale)
    plug(MehungryWeb.Currency)
    plug(MehungryWeb.Plugs.RedirectProProfile)
    plug(MehungryWeb.Plugs.CanonicalFoodSlug)
  end

  pipeline :admin_browser do
    plug(:accepts, ["html"])
    plug(:fetch_session)
    plug(MehungryWeb.Plugs.CookieConsent)
    plug(:fetch_live_flash)
    plug(:put_root_layout, {MehungryWeb.LayoutView, :admin_root})
    plug(:protect_from_forgery)
    plug(:put_secure_browser_headers)
    plug(:fetch_path_info)
    plug(:fetch_current_user)
  end

  pipeline :require_admin do
    plug(MehungryWeb.Plugs.RequireAdmin)
  end

  pipeline :registration_throttle do
    plug(MehungryWeb.Plugs.RegistrationThrottle)
  end

  pipeline :api do
    plug(:accepts, ["json"])
  end

  pipeline :stripe_webhook do
    plug(:accepts, ["json"])
  end

  # Prometheus scrape endpoint (text exposition format), token-guarded.
  pipeline :metrics do
    plug(MehungryWeb.Plugs.RequireMetricsToken)
  end

  # Shared-secret REST API for external system integrations.
  pipeline :public_api do
    plug(:accepts, ["json"])
    plug(MehungryWeb.Plugs.RequirePublicApiToken)
  end

  # Public (unauthenticated) OpenAPI spec + Swagger UI for the public API.
  pipeline :api_docs do
    plug(:accepts, ["html", "json"])
  end

  # Mobile JSON API (per-user bearer tokens). `:api_v1` is for 🔓 endpoints that
  # optionally personalize for a logged-in caller; `:api_v1_auth` requires a
  # valid token. See docs/implementation/new_dec_specs/mobile_api_spec.md.
  pipeline :api_v1 do
    plug(:accepts, ["json"])
    plug(MehungryWeb.Api.MaybeApiAuthPlug)
    plug(MehungryWeb.Api.V1.SetLocale)
  end

  pipeline :api_v1_auth do
    plug(:accepts, ["json"])
    plug(MehungryWeb.Api.AuthPlug)
    plug(MehungryWeb.Api.V1.SetLocale)
  end

  # The research browser extension (spec §22): its own token, nutritionists only.
  pipeline :api_v1_extension do
    plug(:accepts, ["json"])
    plug(MehungryWeb.Api.ExtensionAuthPlug)
    plug(MehungryWeb.Api.RequireNutritionistPlug)
    plug(MehungryWeb.Api.V1.SetLocale)
  end

  # Nutritionist-only (`"pro"` tier) mobile API surface (spec §14).
  pipeline :api_v1_nutritionist do
    plug(:accepts, ["json"])
    plug(MehungryWeb.Api.AuthPlug)
    plug(MehungryWeb.Api.RequireNutritionistPlug)
    plug(MehungryWeb.Api.V1.SetLocale)
  end

  scope "/api", MehungryWeb.Api do
    pipe_through(:api)

    post("/parser/parse", ParserController, :parse)
  end

  scope "/api/docs", MehungryWeb.Api do
    pipe_through(:api_docs)

    get("/", DocsController, :ui)
    get("/openapi.json", DocsController, :openapi)
  end

  scope "/api", MehungryWeb.Api do
    pipe_through(:public_api)

    get("/foundemental_foods", FoundementalFoodController, :index)
  end

  # ── Mobile API (/api/v1) ────────────────────────────────────────────────
  # Public (🔓) endpoints — optionally personalized when a bearer token is sent.
  scope "/api/v1", MehungryWeb.Api.V1 do
    pipe_through(:api_v1)

    post("/auth/register", SessionController, :register)
    post("/auth/login", SessionController, :login)
    post("/auth/oauth/:provider", SessionController, :oauth)
    post("/auth/two_factor", SessionController, :two_factor)

    get("/preferences/options", PreferencesController, :options)
    get("/users/:id", ProfileController, :show)

    get("/feed", FeedController, :index)
    get("/recipes/:id", RecipeController, :show)
    get("/recipes/:recipe_id/comments", EngagementController, :comments)
    get("/users/:id/recipes", ProfileController, :user_recipes)

    get("/search", SearchController, :index)
    get("/species", SpeciesController, :index)
    get("/species/:slug", SpeciesController, :show)
    get("/species/:slug/research", SpeciesController, :research)
    get("/species/:slug/nutrition", SpeciesController, :nutrition)

    get("/blueprints", BlueprintController, :index)
    get("/blueprints/:slug", BlueprintController, :show)

    # Public nutritionist directory / profile / slots / articles (spec §18).
    # `/nutritionists/:slug` matches one segment; the authenticated
    # `/nutritionists/:professional_id/onboarding` matches two, so they don't
    # collide (the former public, the latter in `:api_v1_auth`).
    get("/nutritionists", NutritionistDirectoryController, :index)
    get("/nutritionists/:slug", NutritionistDirectoryController, :show)
    get("/nutritionists/:slug/slots", NutritionistDirectoryController, :slots)
    get("/nutritionists/:slug/articles", NutritionistDirectoryController, :articles)
    get("/nutritionists/:slug/articles/:article_slug", NutritionistDirectoryController, :article)

    post("/feedback", FeedbackController, :create)
  end

  # Authenticated (🔒) endpoints — valid bearer token required.
  scope "/api/v1", MehungryWeb.Api.V1 do
    pipe_through(:api_v1_auth)

    delete("/auth/logout", SessionController, :delete)

    get("/me", ProfileController, :me)
    delete("/me", ProfileController, :delete)
    put("/me/profile", ProfileController, :update)
    put("/me/language", ProfileController, :language)
    get("/me/connected_accounts", ProfileController, :connected_accounts)
    delete("/me/connected_accounts/:provider", ProfileController, :disconnect)

    get("/me/preferences", PreferencesController, :show)
    put("/me/preferences", PreferencesController, :update)

    get("/me/ingredients", IngredientController, :index)
    post("/me/ingredients", IngredientController, :create)
    put("/me/ingredients/:id", IngredientController, :update)
    delete("/me/ingredients/:id", IngredientController, :delete)

    # Posting one's own recipe to a social network (spec §21).
    get("/recipes/:id/share/:platform", SocialShareController, :show)
    post("/recipes/:id/share/:platform/preview", SocialShareController, :preview)
    post("/recipes/:id/share/:platform", SocialShareController, :create)
    post("/me/social/pinterest/boards", SocialShareController, :create_board)
    put("/me/social/instagram/account", SocialShareController, :select_instagram_account)
    get("/me/social/posts", SocialShareController, :posts)

    # Macro adapter (spec §4, Adapt a recipe to macros): preview, then save as a private copy.
    post("/recipes/:id/adapt", RecipeAdaptController, :create)
    post("/recipes/:id/adapt/save", RecipeAdaptController, :save)

    post("/recipes", RecipeController, :create)
    put("/recipes/:id", RecipeController, :update)
    delete("/recipes/:id", RecipeController, :delete)

    get("/me/recipes", ProfileController, :my_recipes)

    post("/recipes/:recipe_id/like", EngagementController, :like)
    delete("/recipes/:recipe_id/like", EngagementController, :unlike)
    post("/recipes/:recipe_id/save", EngagementController, :save)
    delete("/recipes/:recipe_id/save", EngagementController, :unsave)
    post("/recipes/:recipe_id/comments", EngagementController, :create_comment)
    post("/comments/:comment_id/answers", EngagementController, :create_answer)
    post("/comments/:comment_id/vote", EngagementController, :vote_comment)

    post("/users/:id/follow", FollowController, :follow)
    delete("/users/:id/follow", FollowController, :unfollow)

    # Moderation — report content, block users (spec §20).
    post("/reports", ModerationController, :report)
    post("/users/:id/block", ModerationController, :block)
    delete("/users/:id/block", ModerationController, :unblock)
    get("/me/blocks", ModerationController, :blocks)

    get("/ingredients/search", SearchController, :ingredients)

    get("/meals", MealController, :index)
    get("/meals/day/:date", MealController, :day)
    get("/meals/day/:date/nutrition", MealController, :nutrition)
    post("/meals", MealController, :create)
    put("/meals/:id", MealController, :update)
    delete("/meals/:id", MealController, :delete)
    post("/meals/:id/consume", MealController, :consume)
    post("/meals/plan-with-ai", MealController, :plan_with_ai)
    get("/meals/plan-with-ai/:job_id", MealController, :plan_status)

    get("/basket", BasketController, :show)
    post("/basket/items", BasketController, :add_item)
    put("/basket/items/:id", BasketController, :update_item)
    delete("/basket/items/:id", BasketController, :delete_item)
    post("/basket/import/recipe/:recipe_id", BasketController, :import_recipe)
    post("/basket/import/meal/:meal_id", BasketController, :import_meal)

    # Shared shopping lists (spec §10.1). The `/basket*` routes above also take
    # an optional `basket_id` to target a shared list.
    get("/baskets", BasketController, :index)
    get("/baskets/:id", BasketController, :show)
    get("/baskets/:id/invitations", BasketSharingController, :invitations)
    post("/baskets/:id/invitations", BasketSharingController, :invite)
    delete("/baskets/:id/invitations/:invitation_id", BasketSharingController, :revoke)
    delete("/baskets/:id/members/:user_id", BasketSharingController, :remove_member)
    get("/me/basket-invitations", BasketSharingController, :incoming)
    post("/me/basket-invitations/accept", BasketSharingController, :accept_token)
    post("/me/basket-invitations/:id/accept", BasketSharingController, :accept)
    post("/me/basket-invitations/:id/decline", BasketSharingController, :decline)

    post("/uploads/presign", UploadController, :presign)
    post("/uploads", UploadController, :create)

    get("/subscription", SubscriptionController, :show)
    post("/subscription/checkout", SubscriptionController, :checkout)
    post("/subscription/portal", SubscriptionController, :portal)

    get("/me/invitations", InvitationController, :index)
    post("/me/invitations/:id/accept", InvitationController, :accept)
    post("/me/invitations/:id/decline", InvitationController, :decline)

    # Client-facing "My nutritionist" hub + appointments + onboarding (spec §18).
    get("/me/nutritionist", MyNutritionistController, :show)
    delete("/me/nutritionist", MyNutritionistController, :disconnect)
    get("/me/nutritionist/messages", MyNutritionistController, :messages)
    post("/me/nutritionist/messages", MyNutritionistController, :send_message)
    post("/me/nutritionist/messages/read", MyNutritionistController, :read_messages)
    post("/me/nutritionist/consent", MyNutritionistController, :grant_consent)
    delete("/me/nutritionist/consent", MyNutritionistController, :withdraw_consent)
    get("/me/progress", MyNutritionistController, :progress)

    # Self-tracking progress journal (spec §19) — distinct from §18's
    # GET /me/progress (nutritionist-recorded history), which stays as-is.
    get("/me/progress/periods", ProgressController, :index)
    post("/me/progress/periods", ProgressController, :create)
    get("/me/progress/periods/:id", ProgressController, :show)
    patch("/me/progress/periods/:id", ProgressController, :update)
    post("/me/progress/reset", ProgressController, :reset)
    post("/me/progress/periods/:id/share", ProgressController, :share)
    delete("/me/progress/periods/:id/share", ProgressController, :unshare)
    get("/me/progress/periods/:id/entries", ProgressController, :entries)
    post("/me/progress/entries", ProgressController, :upsert_entry)
    delete("/me/progress/entries/:id", ProgressController, :delete_entry)
    post("/me/progress/photos", ProgressController, :attach_photo)
    delete("/me/progress/photos/:id", ProgressController, :delete_photo)
    post("/me/progress/photos/:id/share", ProgressController, :share_photo)
    delete("/me/progress/photos/:id/share", ProgressController, :unshare_photo)
    # Share a photo with the client's own nutritionist (D-4) — not a public link.
    post(
      "/me/progress/photos/:id/nutritionist_share",
      ProgressController,
      :share_photo_with_nutritionist
    )

    delete(
      "/me/progress/photos/:id/nutritionist_share",
      ProgressController,
      :unshare_photo_with_nutritionist
    )

    get("/me/appointments", AppointmentController, :index)
    get("/me/appointments/:id", AppointmentController, :show)
    post("/me/appointments", AppointmentController, :create)
    get("/me/appointments/:id/reschedule_slots", AppointmentController, :reschedule_slots)
    patch("/me/appointments/:id", AppointmentController, :update)
    delete("/me/appointments/:id", AppointmentController, :cancel)

    get("/nutritionists/:professional_id/onboarding", ClientOnboardingController, :show)
    put("/nutritionists/:professional_id/onboarding", ClientOnboardingController, :update)

    get("/me/notifications", NotificationController, :index)
    get("/me/notifications/unread_count", NotificationController, :unread_count)
    post("/me/notifications/read", NotificationController, :read)

    post("/me/devices", DeviceController, :create)
    delete("/me/devices/:token", DeviceController, :delete)
  end

  # Research browser extension — spec §22. The code exchange is public (the
  # code + PKCE verifier are the credential); the rest needs the extension token.
  scope "/api/v1/extension", MehungryWeb.Api.V1 do
    pipe_through(:api_v1)
    post("/token", ExtensionController, :token)
  end

  scope "/api/v1/extension", MehungryWeb.Api.V1 do
    pipe_through(:api_v1_extension)

    delete("/token", ExtensionController, :revoke)
    get("/me", ExtensionController, :me)
    get("/papers/lookup", ExtensionController, :lookup)
    put("/papers/saved", ExtensionController, :save_paper)
    delete("/papers/:study_id/saved", ExtensionController, :unsave_paper)
    post("/notes", ExtensionController, :create_note)
    patch("/notes/:id", ExtensionController, :update_note)
    delete("/notes/:id", ExtensionController, :delete_note)
  end

  # Nutritionist portal (🔒 pro tier) — spec §14.
  scope "/api/v1/nutritionist", MehungryWeb.Api.V1 do
    pipe_through(:api_v1_nutritionist)

    get("/clients", NutritionistController, :clients)
    get("/clients/:id", NutritionistController, :client)
    get("/clients/:id/meals", NutritionistController, :client_meals)
    get("/appointments", NutritionistController, :appointments)
    get("/invitations", NutritionistController, :invitations)
    post("/invitations", NutritionistController, :invite)
  end

  scope "/", MehungryWeb do
    pipe_through(:metrics)

    get("/metrics", MetricsController, :index)

    # BeamScope's own Prometheus endpoint. Defined before the `/beam_scope`
    # forward below so it takes precedence and is token-guarded (like /metrics)
    # rather than sitting behind the session-based admin auth on that forward.
    get("/beam_scope/metrics", MetricsController, :beam_scope)
  end

  scope "/auth", MehungryWeb do
    pipe_through(:browser)

    get("/:provider", AuthController, :request)
    get("/:provider/callback", AuthController, :callback)
    post("/:provider/callback", AuthController, :callback)
    post("/logout", AuthController, :delete)
  end

  scope "/professional", MehungryWeb do
    pipe_through([:admin_browser, :require_authenticated_user])

    live_session :default2,
      on_mount: [MehungryWeb.AdminAuthLive, MehungryWeb.SessionMetrics],
      layout: {MehungryWeb.LayoutView, :admin_live} do
      live("/users", ProfessionalLive.Users, :index)
      live("/user/:id", ProfessionalLive.User, :show)

      live("/files", ProfessionalLive.S3BrowserLive, :index)
      live("/activeusers", ProfessionalLive.ActiveUsers, :index)
      live("/recipes", ProfessionalLive.Recipes, :index)
      live("/myplate-review", ProfessionalLive.MyPlateReview, :index)
      live("/myplate-review/:slug", ProfessionalLive.MyPlateReview, :index)
      live("/gutenberg-review", ProfessionalLive.GutenbergReview, :index)
      live("/gutenberg-review/:book_id", ProfessionalLive.GutenbergReview, :index)
      live("/gutenberg-review/:book_id/:index", ProfessionalLive.GutenbergReview, :index)
      live("/unitools-review", ProfessionalLive.UniToolsReview, :index)
      live("/unitools-review/:dataset_id", ProfessionalLive.UniToolsReview, :index)
      live("/unitools-review/:dataset_id/:index", ProfessionalLive.UniToolsReview, :index)
      live("/ingredients", ProfessionalLive.Ingredients, :index)
      live("/ingredients/:id/edit", ProfessionalLive.IngredientsEdit, :edit)
      live("/ingredients/new", ProfessionalLive.IngredientsCreate, :create)
      live("/ingredients/:id/show", Professional.IngredientLive.Show, :show)

      live("/measurement_units", ProfessionalLive.MeasurementUnits, :index)
      live("/measurement_units/new", ProfessionalLive.MeasurementUnits, :new)
      live("/measurement_units/:id/edit", ProfessionalLive.MeasurementUnits, :edit)

      # Admin-editable onboarding question sets. `:scope` ∈ "user" | "client-default".
      live("/onboarding-questions/:scope", ProfessionalLive.OnboardingQuestions, :index)

      live("/taxonomy/review", ProfessionalLive.TaxonomyReview, :index)

      # Recipe meal roles (main / side / meze …) — AI-classified, admin-reviewed;
      # read by the meal planner. See docs/implementation/food/meal_roles.md.
      live("/recipe-meal-roles", ProfessionalLive.RecipeMealRoles, :index)
      live("/recipe-times", ProfessionalLive.RecipeTimes, :index)
      live("/reference-dishes", ProfessionalLive.ReferenceDishes, :index)
      live("/reference-dishes/:key/edit", ProfessionalLive.ReferenceDishEdit, :edit)

      # Dried nuts the AI meal-plan assistant may offer as snacks (curation only,
      # no AI wiring yet). See docs/implementation/food/snack_ingredients.md.
      live("/snack-nuts", ProfessionalLive.SnackNuts, :index)
      live("/preference-foods", ProfessionalLive.PreferenceFoods, :index)
      live("/exchange-foods", ExchangeListsLive, :manage)

      # Science-pipeline *generation* UIs (species crawl, PubTator annotation,
      # compound/recommendation candidate derivation + review) were decommissioned
      # in the research-search reshape (Phase 1 — see
      # docs/features/professionals/research_search.md). The contexts, workers, and
      # tables remain dormant; the per-condition crawl + analyze acquisition path
      # lives on `/professional/health` (HealthConditions).
      live("/health", ProfessionalLive.HealthConditions, :index)

      # Retained: foundemental-food (species) curation — the concept/data outlives
      # the decommissioned species crawl that used to consume its scientific_name
      # (a new way to power it is TBD).
      live("/usda-schema", ProfessionalLive.UsdaSchema, :index)

      # Fact mining — the `Mehungry.FactMining` pipeline: "Mine all species" fans out
      # one Oban job per FoundementalFoodSpecies to the external biomed-fact-miner
      # (`POST /mine`), storing PMID-cited biomedical facts (verified/contradicted/
      # unverified) that replace the retired species↔compound derivation. Facts surface
      # on the species detail page + the nutritionist research reader.
      live("/compound-pipeline", ProfessionalLive.FactMiningPipeline, :index)
      # Legacy alias — preserves bookmarks of the former /compound-candidates URL.
      live("/compound-candidates", ProfessionalLive.FactMiningPipeline, :index)

      # Review queue for species enrichment facts (Wikidata CC0 + FAOSTAT CC BY)
      # fetched by `mix species.enrich` — see docs/implementation/science/species_enrichment.md.
      live("/species-enrichment", ProfessionalLive.SpeciesEnrichmentReview, :index)

      # Admin front door of the separate seasonality app (apps/mehungry_seasonality):
      # fetch + curate per-species monthly local/import status — see
      # docs/implementation/seasonality.md.
      live("/seasonality", ProfessionalLive.SeasonalityLive, :index)

      live("/languages", Professional.LanguageLive.Index, :index)
      live("/languages/new", Professional.LanguageLive.Index, :new)
      live("/languages/:id/edit", Professional.LanguageLive.Index, :edit)

      live("/languages/:id", Professional.LanguageLive.Show, :show)
      live("/languages/:id/show/edit", Professional.LanguageLive.Show, :edit)

      live("/translations", ProfessionalLive.TranslationsLive.Index, :index)
      live("/translations/:resource", ProfessionalLive.TranslationsLive.Panel, :index)
      live("/translations/:resource/:id", ProfessionalLive.TranslationsLive.Panel, :show)

      live("/analytics", ProfessionalLive.AnalyticsLive, :index)
      live("/maintenance", ProfessionalLive.MaintenanceLive, :index)

      live("/feedback", ProfessionalLive.FeedbackLive, :index)
      live("/moderation", ProfessionalLive.ModerationLive, :index)

      live("/android-beta", ProfessionalLive.AndroidBetaLive, :index)
      live("/nutritionist-waitlist", ProfessionalLive.NutritionistWaitlistLive, :index)

      live("/ai-bot", AiBotLive.Config, :index)
      live("/ai-bot/new", AiBotLive.Config, :new)
      live("/ai-bot/:id/edit", AiBotLive.Config, :edit)
      live("/ai-bot/review", AiBotLive.ReviewQueue, :index)
      live("/ai-bot/review/:id", AiBotLive.RecipeReview, :show)
      live("/ai-bot/review/:id/translate/:lang", AiBotLive.RecipeTranslate, :show)
      live("/ai-bot/social", AiBotLive.SocialAccounts, :index)

      live("/ai-bot/personas", AiBotLive.Personas, :index)
      live("/ai-bot/personas/new", AiBotLive.Personas, :new)
      live("/ai-bot/personas/:id/edit", AiBotLive.Personas, :edit)
      live("/ai-bot/setups", AiBotLive.Setups, :index)
      live("/ai-bot/setups/new", AiBotLive.Setups, :new)
      live("/ai-bot/setups/:id/edit", AiBotLive.Setups, :edit)
      live("/ai-bot/orders", AiBotLive.Orders, :index)
      live("/ai-bot/orders/new", AiBotLive.Orders, :new)

      live("/ingredients/reconciliation", ProfessionalLive.IngredientReconciliation, :index)
    end
  end

  # Connect the logged-in user's own social account (profile page).
  scope "/auth", MehungryWeb do
    pipe_through([:browser, :require_authenticated_user])
    get("/connect/:provider", SocialOAuthController, :connect)
  end

  # Connect a managed bot user's social account (admin AI-bot social page).
  scope "/auth/bot", MehungryWeb do
    pipe_through([:admin_browser, :require_authenticated_user, :require_admin])
    get("/target/:bot_user_id/:provider", SocialOAuthController, :set_target)
  end

  # Connecting the research browser extension: the consent page the extension
  # opens in the nutritionist's own browser (see ExtensionConnectController).
  scope "/extension", MehungryWeb do
    pipe_through([:browser, :require_authenticated_user])
    get("/connect", ExtensionConnectController, :new)
    post("/connect", ExtensionConnectController, :create)
  end

  scope "/nutritionist", MehungryWeb do
    pipe_through([:browser, :require_authenticated_user])

    live_session :nutritionist,
      on_mount: [
        MehungryWeb.RestoreLocale,
        MehungryWeb.NutritionistAuthLive,
        MehungryWeb.SessionMetrics
      ],
      layout: {MehungryWeb.LayoutView, :nutritionist_live} do
      live("/", NutritionistLive.Dashboard, :index)
      live("/analytics", NutritionistLive.AnalyticsLive, :index)
      live("/profile", NutritionistLive.ProfileEdit, :edit)
      # The profile editor's availability part, on its own page (5-K).
      live("/availability", NutritionistLive.ProfileEdit, :availability)
      live("/payments", NutritionistLive.Payments, :index)
      live("/invitations", NutritionistLive.Invitations, :index)
      live("/onboarding-questions", NutritionistLive.OnboardingQuestions, :index)
      live("/messages", NutritionistLive.Messages, :index)
      live("/clients", NutritionistLive.Clients, :index)
      live("/clients/import", NutritionistLive.Clients, :import)
      # Legacy roster path — the Records page folded into Clients; redirect bookmarks.
      live("/records", NutritionistLive.Clients, :legacy_redirect)
      live("/records/:id", NutritionistLive.ClientRecord, :show)
      live("/records/:id/progress", NutritionistLive.ProgressReport, :show)
      live("/clients/:id", NutritionistLive.ClientDetail, :show)
      live("/clients/:id/plan/print", NutritionistLive.PlanPrint, :show)
      live("/clients/:id/client-view", NutritionistLive.ClientView, :show)
      # The client's Plan (5-J). `/plan` is the name; the `/calendar` routes
      # below stay so earlier links and bookmarks keep working.
      live("/clients/:id/plan", NutritionistLive.ClientCalendar, :index)
      live("/clients/:id/plan/edit/:meal_id", NutritionistLive.ClientCalendar, :edit)
      live("/clients/:id/plan/group/:group_id", NutritionistLive.ClientCalendar, :edit_group)
      live("/clients/:id/plan/:date", NutritionistLive.ClientCalendar, :particular)
      live("/clients/:id/plan/:date/:title", NutritionistLive.ClientCalendar, :new)
      live("/clients/:id/plan/:date/add/:meal_type", NutritionistLive.ClientCalendar, :add_days)
      live("/clients/:id/calendar", NutritionistLive.ClientCalendar, :index)
      live("/clients/:id/calendar/edit/:meal_id", NutritionistLive.ClientCalendar, :edit)
      # A meal set on several days, edited as one (`History.MealGroups`).
      live("/clients/:id/calendar/group/:group_id", NutritionistLive.ClientCalendar, :edit_group)
      live("/clients/:id/calendar/:date", NutritionistLive.ClientCalendar, :particular)
      live("/clients/:id/calendar/:date/:title", NutritionistLive.ClientCalendar, :new)
      # One meal added to several days of a week (`:date` is that week's Monday).
      live(
        "/clients/:id/calendar/:date/add/:meal_type",
        NutritionistLive.ClientCalendar,
        :add_days
      )

      live("/appointments", NutritionistLive.AppointmentCalendar, :index)
      live("/articles", NutritionistLive.Articles, :index)
      live("/articles/:id/edit", NutritionistLive.ArticleEditor, :edit)

      # Research search engine — pre-digested PubMed research by condition.
      live("/research", NutritionistLive.ResearchSearch, :index)
      # `/research/notes` must precede `/research/:condition_id` (else "notes"
      # matches as a condition id).
      live("/research/notes", NutritionistLive.MyResearchNotes, :index)
      # The research library: any PubMed paper, saved + annotated. Also before
      # `/research/:condition_id`.
      live("/research/extension", NutritionistLive.ResearchExtensionLive, :index)
      live("/research/papers", NutritionistLive.SavedPapersLive, :index)
      live("/research/papers/:study_id", NutritionistLive.SavedPaperLive, :show)
      live("/exchange-lists", ExchangeListsLive, :show)
      live("/research/:condition_id", NutritionistLive.ResearchCondition, :show)
      live("/research/:condition_id/paper/:study_id", NutritionistLive.ResearchPaper, :show)

      live("/blueprints", MealBlueprintLive.Index, :index)
      live("/blueprints/new", MealBlueprintLive.Index, :new)
      live("/blueprints/:id/edit", MealBlueprintLive.Editor, :edit)
    end

    # Google Calendar connect/disconnect — plain controller actions (a separate
    # OAuth flow from Google login), outside the live_session.
    get("/google-calendar/connect", GoogleCalendarOAuthController, :connect)
    delete("/google-calendar/disconnect", GoogleCalendarOAuthController, :disconnect)

    # The Earnings page's payments as a CSV file for the accountant (outside
    # review C-3) — the signed-in nutritionist's own rows only.
    get("/analytics/payments.csv", NutritionistPaymentsExportController, :show)

    # The nutritionist's own client files as CSV (outside review C-7): the
    # client list, and one client's visits. The visits file is looked up by
    # file id AND owner in the controller.
    get("/exports/clients.csv", NutritionistClientExportController, :roster)
    get("/exports/clients/:record_id/visits.csv", NutritionistClientExportController, :visits)
    get("/exports/clients/:record_id/labs.csv", NutritionistClientExportController, :labs)

    # A document on a client file (outside review D-1): a 10-minute signed link,
    # made only on the click. Looked up by id AND owner in the controller.
    get("/client-documents/:id", NutritionistDocumentController, :show)

    # The old condition pages, unlinked since 2026-10, were folded into Research
    # (worklist P2-02): old bookmarks land on the same condition's research.
    get("/conditions", NutritionistRedirectController, :conditions)
    get("/conditions/:id", NutritionistRedirectController, :conditions)
    get("/conditions/:id/food/:species_id", NutritionistRedirectController, :conditions)
  end

  scope "/", MehungryWeb do
    pipe_through([:browser, :require_authenticated_user])

    # A copy of a file a past nutritionist keeps about the signed-in user (P2-04).
    get("/my-nutritionist/files/:id/download", ClientFileDownloadController, :show)

    # A recipe's insight video, from the Created tab's posting ledger — posted
    # by hand to networks that aren't connected.
    get("/profile/recipes/:id/video/download", RecipeVideoDownloadController, :show)

    live_session :default,
      on_mount: [MehungryWeb.RestoreLocale, MehungryWeb.UserAuthLive, MehungryWeb.SessionMetrics] do
      localized_live("/notifications/invitations", NutritionistLive.UserInvitations, :index)
      localized_live("/my-nutritionist", MyNutritionistLive.Index, :index)
      # The client's week as a printable plan / PDF (8-E).
      localized_live("/my-nutritionist/plan", NutritionistLive.PlanPrint, :client)
      # Backwards-compatible alias for old "/appointments" links (authed, so no SEO concern).
      localized_live("/appointments", MyNutritionistLive.Index, :index)
      localized_live("/basket", ShoppingBasketLive.Index, :index)
      localized_live("/basket/import_items/:id", ShoppingBasketLive.Index, :import_items)
      # Shared-list invitation link (single-use token). Authenticated, so a
      # visitor without an account logs in / signs up first and is returned here.
      localized_live("/basket/invitations/:token", ShoppingBasketLive.Invitation, :show)

      localized_live("/calendar", CalendarLive.Index, :index)
      localized_live("/calendar/ondate/:date", CalendarLive.Index, :particular)
      localized_live("/calendar/details/:date", CalendarLive.Index, :nutrition_details)
      localized_live("/calendar/recipe/:recipe_id", CalendarLive.Index, :show_recipe)
      localized_live("/calendar/ingredient/:id", CalendarLive.Index, :show_ingredient)

      localized_live("/calendar/:start/:title", CalendarLive.Index, :new)

      localized_live("/calendar/:id", CalendarLive.Index, :edit)

      localized_live("/stepper", CreateRecipeLive.Show, :show)
      localized_live("/create_recipe", CreateRecipeLive.Index, :index)
      localized_live("/create_recipe/:recipe_id", CreateRecipeLive.Index, :edit)

      localized_live("/my_ingredients/new", MyIngredientLive.Form, :new)
      localized_live("/my_ingredients/:id/edit", MyIngredientLive.Form, :edit)

      localized_live("/upgrade", UpgradeLive.Index, :index)

      # Client self-fills their nutritionist's onboarding questionnaire.
      localized_live(
        "/nutritionist-onboarding/:professional_id",
        ClientOnboardingLive,
        :index
      )
    end
  end

  # Enables LiveDashboard only for development
  #
  # If you want to use the LiveDashboard in production, you should put
  # it behind authentication and allow only admins to access it.
  # If your application does not have an admins-only section yet,
  # you can use Plug.BasicAuth to set up some basic authentication
  # as long as you are also using SSL (which you should anyway).
  import Phoenix.LiveDashboard.Router
  import Oban.Web.Router

  scope "/" do
    pipe_through([:admin_browser, :require_authenticated_user, :require_admin])

    forward("/beam_scope", BeamScope.Exporter.Router)

    live_dashboard("/dashboard",
      metrics: MehungryWeb.Telemetry,
      ecto_repos: [Mehungry.Repo]
    )

    # Oban Web — jobs UI (view / retry / cancel background jobs), admin-gated
    # alongside LiveDashboard. See docs; reachable at /oban.
    oban_dashboard("/oban")
  end

  if Mix.env() == :dev do
    pipeline :dev_browser do
      plug(:accepts, ["html"])
      plug(:fetch_session)
      plug(:fetch_live_flash)
      plug(:put_root_layout, {MehungryWeb.LayoutView, :dev_root})
      plug(:protect_from_forgery)
      plug(:put_secure_browser_headers)
    end

    scope "/dev", MehungryWeb do
      pipe_through(:dev_browser)

      # Dev-only Markdown browser / viewer / editor over the repo's docs.
      live("/docs", Dev.MarkdownBrowserLive, :index)
    end

    forward("/dev/mailbox", Plug.Swoosh.MailboxPreview)
  end

  ## Authentication routes

  scope "/webhooks", MehungryWeb do
    pipe_through(:stripe_webhook)
    post("/stripe", StripeWebhookController, :webhook)
  end

  # Deterministic pre-confirmed accounts for third-party/bot integration
  # testing. Gated inside the controller: dev/test always, other envs require a
  # matching TEST_ACCOUNTS_TOKEN. See MehungryWeb.TestAccountsController.
  scope "/test-accounts", MehungryWeb do
    pipe_through(:api)
    get("/", TestAccountsController, :index)
    get("/seed", TestAccountsController, :seed)
    get("/reset", TestAccountsController, :reset)
  end

  scope "/", MehungryWeb do
    pipe_through([:browser])

    live("/privacy_policy", PrivacyPolicyLive, :index)
    get("/health", HealthController, :check)
    get("/sitemap.xml", SitemapController, :index)
    get("/robots.txt", RobotsController, :index)
    # Plain product facts for AI assistants (see MehungryWeb.ProductFacts).
    get("/llms.txt", LlmsController, :index)
    post("/cookie-consent/accept", ConsentController, :accept)
    post("/cookie-consent/decline", ConsentController, :decline)
    # /cookies route goes to CookiesPolicyController, created in Task 4
    get("/cookies", CookiesPolicyController, :index)
    get("/terms", TermsController, :index)
    get("/legal", LegalNoticeController, :index)

    # Retired public condition pages — moved behind /nutritionist/conditions on
    # 2026-10-14 (YMYL / regulated-medical-device risk; see GoneController). They
    # already 404, but Google still shows stale impressions for the indexed URLs;
    # a 410 tells it to drop them. Both the bare and locale-prefixed forms, since
    # the old routes were `localized_live`. Must NOT be re-added to the sitemap.
    get("/conditions", GoneController, :gone)
    get("/conditions/:id", GoneController, :gone)
    get("/conditions/:id/food/:species_id", GoneController, :gone)
    get("/:locale/conditions", GoneController, :gone)
    get("/:locale/conditions/:id", GoneController, :gone)
    get("/:locale/conditions/:id/food/:species_id", GoneController, :gone)

    # One-click unsubscribe from the beta-tester list (link in welcome/invite
    # emails). A plain GET controller so it works without JS and runs exactly
    # once (a LiveView mount would run on both the HTTP and WS passes).
    get("/trial/unsubscribe/:token", TrialController, :unsubscribe)

    # One-click removal from the nutritionist waitlist (link in the
    # confirmation email) — same plain-GET reasoning as above.
    get("/nutritionist-waitlist/remove/:token", NutritionistWaitlistController, :remove)

    # Opt-in, revocable share link for a (private-bucket) progress photo:
    # token → 302 to a fresh short-lived signed URL. Unshare revokes the token.
    get("/shared/photos/:token", SharedPhotoController, :show)
  end

  scope "/", MehungryWeb do
    pipe_through([:browser, :maybe_require_authenticated_user])

    live_session :default3,
      on_mount: [MehungryWeb.RestoreLocale, MehungryWeb.SessionMetrics],
      layout: {MehungryWeb.LayoutView, :landing_live} do
      localized_live("/welcome", LandingLive, :index)
      localized_live("/for-nutritionists", ForNutritionistsLive, :index)
      # Self-guided landing — destination of the self-guided ads
      # (docs/growth/marketing/meta_ads_self_guided.md).
      localized_live("/eat-well", SelfGuidedLive, :index)
      localized_live("/trial", TrialLive.Index, :index)
    end

    live_session :maybe,
      on_mount: [
        MehungryWeb.RestoreLocale,
        MehungryWeb.MaybeUserAuthLive,
        MehungryWeb.SessionMetrics
      ] do
      get("/", HomePageController, :home)
      # Bare locale roots (`/en`, `/el`, also `/en/`) used to 404; they now
      # funnel like `/`, in the named language. Listed literally (not
      # `/:locale`) so they can't swallow the `/@handle` catch-all below.
      get("/en", HomePageController, :locale_root, assigns: %{root_locale: "en"})
      get("/el", HomePageController, :locale_root, assigns: %{root_locale: "el"})

      localized_live("/home", HomeLive.Index, :index)
      localized_live("/home/:id", HomeLive.Index, :show_recipe)

      localized_live("/browse", RecipeBrowserLive.Index, :index)
      localized_live("/browse/:id", RecipeBrowserLive.Index, :show_recipe)
      localized_live("/profile", ProfileLive.Index, :index)
      localized_live("/profile/edit", ProfileLive.Index, :edit)
      localized_live("/profile/:id", ProfileLive.Index, :show)
      localized_live("/profile/show_recipe/:recipe_id", ProfileLive.Index, :show_recipe)

      localized_live("/show_recipe/:id", HomeLive.Index, :show_recipe)
      localized_live("/share_social_media/:id/:social_media", HomeLive.Index, :share_social_media)

      localized_live("/search/", RecipeBrowserLive.Index, :index)
      localized_live("/search/hashtag/:hashtag", RecipeBrowserLive.Index, :index)
      localized_live("/search/ingredient/:ingredient", RecipeBrowserLive.Index, :index)
      localized_live("/search/nutrient/:nutrient", RecipeBrowserLive.Index, :index)
      localized_live("/search/:query", RecipeBrowserLive.Index, :index)

      localized_live("/foods", FoodsLive.Index, :index)
      localized_live("/foods/:slug", SpeciesDetailLive.Index, :index)

      localized_live("/blueprints/:slug", BlueprintLive.Show, :show)

      localized_live("/meal-plans", MealPlanLive.Index, :index)
      localized_live("/meal-plans/:slug", MealPlanLive.Show, :show)

      localized_live("/nutritionists", PublicNutritionistLive.Index, :index)
      localized_live("/nutritionists/:slug", PublicNutritionistLive.Show, :show)

      localized_live(
        "/nutritionists/:slug/articles/:article_slug",
        PublicNutritionistLive.Article,
        :show
      )

      localized_live("/feedback", FeedbackLive, :index)

      # Trust pages: who runs the site + how the data is made (see TrustLive).
      localized_live("/about", TrustLive, :about)
      localized_live("/methodology", TrustLive, :methodology)
      localized_live("/features", TrustLive, :features)
    end

    get("/login", UserSessionController, :new)
    post("/login", UserSessionController, :create)

    get("/users/log_in", UserSessionController, :new)
    post("/users/log_in", UserSessionController, :create)
    get("/users/reset_password", UserResetPasswordController, :new)
    post("/users/reset_password", UserResetPasswordController, :create)
    get("/users/reset_password/:token", UserResetPasswordController, :edit)
    put("/users/reset_password/:token", UserResetPasswordController, :update)
  end

  # Registration routes are rate-limited per IP to blunt scripted signups.
  scope "/", MehungryWeb do
    pipe_through([:browser, :registration_throttle])

    get("/register", UserRegistrationController, :new)
    post("/register", UserRegistrationController, :create)
    get("/users/register", UserRegistrationController, :new)
    post("/users/register", UserRegistrationController, :create)

    # Claim a login-less account created by a professional on the client's behalf.
    get("/claim/:token", UserClaimController, :edit)
    post("/claim/:token", UserClaimController, :update)
    get("/claim/:token/oauth/:provider", UserClaimController, :oauth_request)
  end

  scope "/", MehungryWeb do
    pipe_through([:browser, :require_authenticated_user])

    get("/users/settings", UserSettingsController, :edit)
    put("/users/settings", UserSettingsController, :update)
    get("/users/settings/confirm_email/:token", UserSettingsController, :confirm_email)

    # Account deletion needs the CSRF token and a typed confirmation (password,
    # or email for Google/Facebook accounts). The old GET only shows the form —
    # security worklist S1-03.
    get("/users/delete", UserSettingsController, :delete_account_page)
    delete("/users/delete", UserSettingsController, :delete_account)

    # Two-step login on/off (D-9) — always the signed-in user, no ids.
    get("/users/settings/two_factor", UserTwoFactorSettingsController, :new)
    post("/users/settings/two_factor", UserTwoFactorSettingsController, :create)
    delete("/users/settings/two_factor", UserTwoFactorSettingsController, :delete)
  end

  scope "/", MehungryWeb do
    pipe_through([:browser])

    # Language switch works for anonymous visitors too (swaps the URL locale).
    get("/users/language/:lang", UserLanguageController, :set)

    # DELETE + CSRF token, so another site cannot log a visitor out (S1-03).
    delete("/users/log_out", UserSessionController, :delete)

    # Second step of a login with two-step login on (D-9). Works only with the
    # `:two_factor_pending` marker `UserAuth.log_in_user/4` left in the session.
    get("/users/two_factor", UserTwoFactorController, :new)
    post("/users/two_factor", UserTwoFactorController, :create)
    delete("/users/two_factor", UserTwoFactorController, :delete)

    get("/users/confirm", UserConfirmationController, :new)
    post("/users/confirm", UserConfirmationController, :create)
    get("/users/confirm/:token", UserConfirmationController, :edit)
    post("/users/confirm/:token", UserConfirmationController, :update)
  end

  ## Authentication routes

  # Nutritionist personal short link `/@<handle>` → 301 to the canonical public
  # profile. MUST stay the LAST route in the router: it's a single-segment
  # catch-all, so every real single-segment route (declared above) matches
  # first, and this only ever receives otherwise-unmatched segments. The
  # controller honours only `@`-prefixed handles and 404s everything else.
  # See `docs/features/professionals/personal_handle.md`.
  scope "/", MehungryWeb do
    pipe_through([:browser])

    get("/:handle", NutritionistHandleController, :show)
  end
end
