defmodule MehungryWeb.LandingLive do
  @moduledoc """
  The public front door (`/:locale/welcome`, where `/` redirects). It tells the
  product's story once and sends each of the three people it serves to their
  own page:

    * the **nutritionist** → `/for-nutritionists` (`MehungryWeb.ForNutritionistsLive`);
    * the nutritionist's **client** → the directory, `/nutritionists`;
    * the **self-guided** person → `/eat-well` (`MehungryWeb.SelfGuidedLive`).

  Sections, in scroll order: hero → story (a pinned sequence with a plate ring
  that draws as you scroll) → who it's for (three audience cards) → statement
  (words light up with scroll) → questions → closing (one way in per audience).
  Pricing lives on each audience page, not here.

  Motion is progressive enhancement driven by the `LandingScroll` hook
  (`assets/js/hooks.js`) and `assets/css/landing.css`; shared blocks are in
  `MehungryWeb.LandingComponents`. The dead render, which crawlers index, is the
  complete static page.

  **Every claim on this page must be true today.** The nutrient figure is
  `Food.count_tracked_nutrients/0` (distinct nutrients with real per-food
  values); at 0 the copy drops the number.
  """
  use MehungryWeb, :live_view
  use MehungryWeb.Presence, :user_tracking

  import MehungryWeb.LandingComponents

  @impl true
  def mount(_params, _session, socket) do
    %{featured_professional: featured_professional, nutrient_count: nutrient_count} =
      landing_data()

    {:ok,
     assign(socket,
       page_title: gettext("M3Hungry — Nutritionists, their clients, and you"),
       page_description:
         gettext(
           "For nutritionists: a public profile, client records, graded PubMed evidence and AI meal-plan drafts. For everyone else: find a nutritionist, or learn what's in your food."
         ),
       featured_professional: featured_professional,
       nutrient_count: nutrient_count
     )}
  end

  # Identical for every anonymous visitor, so cached (user-independent,
  # TTL-bounded via Mehungry.ReferenceCache). Kept synchronous (not
  # assign_async) so the content stays in the crawler-indexed dead render.
  defp landing_data do
    Mehungry.ReferenceCache.fetch(:landing_bundle_v5, fn ->
      %{
        featured_professional: List.first(Mehungry.Professionals.list_public_professionals()),
        nutrient_count: Mehungry.Food.count_tracked_nutrients()
      }
    end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="landing" phx-hook="LandingScroll" class="landing-page bg-ink text-parchment">
      <.site_nav
        current_language={@current_language}
        home_path="/welcome"
        return_path="/welcome"
        links={nav_links(@current_language)}
        cta_label={gettext("Get started")}
        cta_href="#for-you"
      />
      <.hero current_language={@current_language} />
      <.story id="story" aria_label={gettext("Why M3Hungry exists")} steps={story_steps()} />
      <.audiences
        current_language={@current_language}
        featured_professional={@featured_professional}
        nutrient_count={@nutrient_count}
      />
      <.statement sentence={
        gettext(
          "Nutrition is a relationship between two people. Good software makes it easier, then gets out of the way."
        )
      } />
      <.faq_section current_language={@current_language} items={faq_items()} />
      <.closing current_language={@current_language} />
      <.site_footer current_language={@current_language} return_path="/welcome" />
    </div>
    """
  end

  defp nav_links(lang) do
    [
      {"#for-you", gettext("Who it's for"), :menu},
      {"/#{lang}/for-nutritionists", gettext("For nutritionists"), :bar},
      {"/#{lang}/eat-well", gettext("Eat well"), :bar},
      {"/#{lang}/nutritionists", gettext("Find a nutritionist"), :bar},
      {"#faq", gettext("Questions"), :menu}
    ]
  end

  # ── 1. Hero ─────────────────────────────────────────────────────────────────
  # Plays a CSS load sequence (no JS needed), so the first screen never waits on
  # the hook and never flashes. One way in per audience.

  attr :current_language, :string, required: true

  defp hero(assigns) do
    ~H"""
    <section
      class="lp-hero relative flex min-h-[100svh] flex-col justify-end overflow-hidden pb-14 pt-28 sm:pb-20"
      aria-labelledby="hero-heading"
    >
      <.hero_rings />
      <div class="relative mx-auto w-full max-w-6xl px-4 sm:px-6">
        <p class="lp-eyebrow lp-rise text-basil">
          <span class="lp-rule" aria-hidden="true"></span>
          {gettext("For nutritionists, their clients, and anyone changing how they eat")}
        </p>

        <h1
          id="hero-heading"
          class="mt-6 max-w-6xl font-display text-[2.6rem] font-medium leading-[1.02] tracking-tight text-parchment sm:text-7xl lg:text-[5.6rem]"
        >
          <span class="lp-line"><span class="lp-rise-line" style="--d: 120ms">{gettext(
            "Every change on your plate"
          )}{" "}</span></span>
          <span class="lp-line"><span class="lp-rise-line italic text-paprika-soft" style="--d: 260ms">{gettext(
            "begins with a reason."
          )}</span></span>
        </h1>

        <div class="mt-10 grid gap-8 border-t border-ink-panel2 pt-8 lg:grid-cols-[minmax(0,1fr)_minmax(0,26rem)] lg:items-end lg:gap-16">
          <p class="lp-rise max-w-xl text-lg leading-relaxed text-parchment-dim" style="--d: 420ms">
            {gettext(
              "A diagnosis, a blood test, a goal. M3Hungry brings together the people who need to change how they eat and the nutritionists who know how, and gives both the tools to keep going."
            )}
          </p>
          <div class="lp-rise" style="--d: 540ms">
            <.audience_buttons current_language={@current_language} />
          </div>
        </div>
      </div>
    </section>
    """
  end

  attr :current_language, :string, required: true
  attr :class, :string, default: nil

  # The two primary doors plus the directory, used in the hero and the closing.
  defp audience_buttons(assigns) do
    ~H"""
    <div class={["flex flex-col gap-3 sm:flex-row sm:items-center", @class]}>
      <a href={"/#{@current_language}/for-nutritionists"} class={primary_button_class()}>
        {gettext("I'm a nutritionist")}
      </a>
      <a href={"/#{@current_language}/eat-well"} class={secondary_button_class()}>
        {gettext("I'm changing how I eat")}
      </a>
    </div>
    <p class="mt-4 text-sm text-parchment-dim">
      {gettext("Looking for a professional?")}
      <a
        href={"/#{@current_language}/nutritionists"}
        class="inline-flex min-h-[44px] items-center font-semibold text-paprika-soft underline-offset-4 hover:underline focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika"
      >
        {gettext("Find a nutritionist")} →
      </a>
    </p>
    """
  end

  # ── 2. Story ────────────────────────────────────────────────────────────────

  defp story_steps do
    [
      {gettext("A doctor tells you to watch what you eat."),
       gettext(
         "A diagnosis, a blood test, a number on a scale. Suddenly every meal is a decision."
       )},
      {gettext("So you search."),
       gettext(
         "A hundred articles, a hundred opinions. Very few of them say where their claims come from."
       )},
      {gettext("The right nutritionist is hard to find."),
       gettext("The good ones are busy, and most can't be found online when you need them.")},
      {gettext("Between visits, it slips."),
       gettext(
         "A plan on paper meets a week of real life. Motivation fades fastest when nobody sees the progress."
       )},
      {gettext("This is where M3Hungry comes in."),
       gettext(
         "One place for you and your nutritionist, from the first search to the hundredth meal."
       )}
    ]
  end

  # ── 3. Who it's for ─────────────────────────────────────────────────────────
  # The page's one light section: a deliberate break after the story. The tag on
  # each card is the plan that person actually uses; each card leads to that
  # person's own page.

  attr :current_language, :string, required: true
  attr :featured_professional, :any, required: true
  attr :nutrient_count, :integer, required: true

  defp audiences(assigns) do
    ~H"""
    <section
      id="for-you"
      class="scroll-mt-20 bg-parchment py-24 text-ink sm:py-32"
      aria-labelledby="for-you-heading"
    >
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <header class="grid gap-6 lg:grid-cols-[1.4fr_1fr] lg:items-end lg:gap-16">
          <div data-reveal>
            <p class="lp-eyebrow text-[#2E8C7B]">
              <span class="lp-rule" aria-hidden="true"></span>{gettext("Who it's for")}
            </p>
            <h2
              id="for-you-heading"
              class="mt-4 font-display text-4xl font-medium leading-[1.05] tracking-tight sm:text-6xl"
            >
              {gettext("Made for the way you eat.")}
            </h2>
          </div>
          <p class="max-w-md text-ink/70" data-reveal style="--d: 120ms">
            {gettext(
              "Whether you run a practice, work with a nutritionist, or are finding your own way, M3Hungry gives you tools built around what you need."
            )}
          </p>
        </header>

        <ul class="mt-14 grid grid-cols-1 gap-6 md:grid-cols-2 lg:mt-20 lg:grid-cols-3">
          <.audience_card
            delay={0}
            plan="Pro"
            title={gettext("Nutritionists")}
            lead={gettext("Run your whole practice in one place.")}
            points={[
              gettext("A public profile search engines index"),
              gettext("Booking, client files and measurements"),
              gettext("Graded PubMed evidence and AI meal-plan drafts")
            ]}
            cta_label={gettext("See what's in Pro")}
            cta_href={"/#{@current_language}/for-nutritionists"}
          >
            <:visual>
              <.profile_card featured_professional={@featured_professional} />
            </:visual>
          </.audience_card>

          <.audience_card
            delay={120}
            plan={gettext("Free")}
            title={gettext("Clients")}
            lead={gettext("Your nutritionist's plan, in your pocket.")}
            points={[
              gettext("Follow the week your nutritionist planned"),
              gettext("Log meals and track your measurements"),
              gettext("Share a shopping list with your household")
            ]}
            cta_label={gettext("Find a nutritionist")}
            cta_href={"/#{@current_language}/nutritionists"}
          >
            <:visual>
              <.client_day_card />
            </:visual>
            <:extra>
              <div class="mt-5 flex flex-wrap items-center gap-2">
                <.google_play_badge placement="landing" class="h-12" />
                <.app_store_badge placement="landing" class="h-12" />
              </div>
            </:extra>
          </.audience_card>

          <.audience_card
            delay={240}
            plan={gettext("Free")}
            title={gettext("Self-guided")}
            lead={gettext("Learn what's in your food, and plan around it.")}
            points={[
              nutrients_point(@nutrient_count),
              gettext("Recipes with their nutrition worked out"),
              gettext("A meal calendar that adds up your day")
            ]}
            cta_label={gettext("See how it works")}
            cta_href={"/#{@current_language}/eat-well"}
          >
            <:visual>
              <.food_card />
            </:visual>
          </.audience_card>
        </ul>
        <p class="mt-6 text-xs text-ink/50">{gettext("Card illustrations are examples.")}</p>
      </div>
    </section>
    """
  end

  attr :delay, :integer, required: true
  attr :plan, :string, required: true
  attr :title, :string, required: true
  attr :lead, :string, required: true
  attr :points, :list, required: true
  attr :cta_label, :string, required: true
  attr :cta_href, :string, required: true
  slot :visual, required: true
  slot :extra

  defp audience_card(assigns) do
    ~H"""
    <li class="lp-card flex flex-col" data-reveal style={"--d: #{@delay}ms"}>
      <div
        class="lp-card-visual relative h-64 overflow-hidden rounded-[1.75rem] bg-ink p-5 text-parchment"
        aria-hidden="true"
      >
        {render_slot(@visual)}
      </div>
      <div class="flex flex-1 flex-col px-1 pt-6">
        <p class="text-xs font-semibold uppercase tracking-widest text-ink/50">{@plan}</p>
        <h3 class="mt-2 font-display text-3xl font-medium tracking-tight">{@title}</h3>
        <p class="mt-2 text-ink/75">{@lead}</p>
        <ul class="mt-5 space-y-2.5 border-t border-ink/10 pt-5 text-sm text-ink/80">
          <li :for={point <- @points} class="flex items-start gap-2.5">
            <.check_icon class="mt-0.5 h-4 w-4 shrink-0 text-[#2E8C7B]" />
            {point}
          </li>
        </ul>
        {render_slot(@extra)}
        <a
          href={@cta_href}
          class="lp-arrow-link mt-auto inline-flex items-center gap-2 pt-6 font-semibold text-ink focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"
        >
          {@cta_label}<span aria-hidden="true" class="lp-arrow">→</span>
        </a>
      </div>
    </li>
    """
  end

  defp client_day_card(assigns) do
    ~H"""
    <div class="flex items-center justify-between text-xs text-parchment-dim">
      <span class="font-semibold text-parchment">{gettext("Today")}</span>
      <span class="rounded-full border border-paprika/30 px-2.5 py-0.5 text-paprika-soft">
        {gettext("From your nutritionist")}
      </span>
    </div>
    <ul class="mt-4 space-y-2 text-sm">
      <li
        :for={
          {slot, meal, done} <- [
            {gettext("Breakfast"), gettext("Greek yoghurt, walnuts, orange"), true},
            {gettext("Lunch"), gettext("Lentil soup, green salad"), true},
            {gettext("Snack"), gettext("Almonds and a pear"), false},
            {gettext("Dinner"), gettext("Leftover lentil soup"), false}
          ]
        }
        class="flex items-center gap-3 rounded-lg bg-ink-panel px-3 py-2"
      >
        <span class={[
          "grid h-4 w-4 shrink-0 place-items-center rounded-full border",
          if(done, do: "border-basil bg-basil text-ink", else: "border-ink-panel2")
        ]}>
          <.check_icon :if={done} class="h-3 w-3" />
        </span>
        <span class="w-[5.5rem] shrink-0 truncate text-xs text-parchment-dim">{slot}</span>
        <span class="truncate text-parchment">{meal}</span>
      </li>
    </ul>
    """
  end

  # The self-guided card's nutrient line: the real count, or no number at all.
  defp nutrients_point(count) when count > 0,
    do: gettext("%{count} nutrients tracked, from USDA data", count: count)

  defp nutrients_point(_), do: gettext("Nutrients tracked from USDA data")

  # ── 5. Questions — general; each audience page has its own ─────────────────

  defp faq_items do
    [
      {gettext("What is M3Hungry?"),
       gettext(
         "A place where people who need to change how they eat and the nutritionists who help them work together: profiles and booking, client files, weekly meal plans, food and recipe nutrition, and shared shopping lists."
       )},
      {gettext("Is it free for me?"),
       gettext(
         "If you're a client or finding your own way, yes: the Free plan has no time limit and needs no card. Nutritionists run their practice on Pro."
       )},
      {gettext("Where does the nutrition data come from?"),
       gettext(
         "From USDA FoodData Central. Recipe nutrition is calculated from each ingredient's USDA values, not estimated by AI."
       )},
      {gettext("Is this medical advice?"),
       gettext(
         "No. M3Hungry shows what's in food and helps you plan. If you have a medical condition, work with your doctor or a registered dietitian or nutritionist."
       )},
      {gettext("Is there an app?"),
       gettext(
         "Yes, on Android (Google Play). On iPhone and computers, use the website in any browser: it's the same account."
       )}
    ]
  end

  # ── 6. Closing — one way in per audience ────────────────────────────────────

  attr :current_language, :string, required: true

  defp closing(assigns) do
    ~H"""
    <section class="py-24 sm:py-32" aria-labelledby="cta-heading">
      <div class="mx-auto flex max-w-3xl flex-col items-center px-4 text-center sm:px-6" data-reveal>
        <h2
          id="cta-heading"
          class="font-display text-4xl font-medium tracking-tight text-parchment sm:text-6xl"
        >
          {gettext("Start where you are.")}
        </h2>
        <p class="mt-5 text-parchment-dim">
          {gettext("Running a practice, or changing how you eat: each has its own way in.")}
        </p>
        <div class="mt-9">
          <.audience_buttons current_language={@current_language} class="justify-center" />
        </div>
      </div>
    </section>
    """
  end
end
