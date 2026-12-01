defmodule MehungryWeb.LandingLive do
  @moduledoc """
  The public landing page (`/welcome`). It speaks to the three people the product
  serves: the **nutritionist**, their **client**, and the **self-guided** person
  changing how they eat on their own.

  Sections, in scroll order: hero → story (a pinned sequence with a plate ring
  that draws as you scroll) → who it's for (three audience cards) → statement
  (words light up with scroll) → the practice (a slider of four nutritionist
  benefits, pinned on desktop) → pricing → questions → closing call to action.

  Motion is progressive enhancement driven by the `LandingScroll` hook
  (`assets/js/hooks.js`) and `assets/css/landing.css`. The dead render, which
  crawlers index, is the complete static page; the hook adds `lp-enhanced` to
  turn on reveals and pinning, and `lp-reduced` switches it all off for
  `prefers-reduced-motion`.

  **Every claim on this page must be true today.** Numbers and offers are read
  from the code that enforces them, never typed in:

    * plan allowances come from `Mehungry.Subscriptions`;
    * prices come from `MehungryWeb.UpgradeLive.Index`;
    * the Pro free trial length comes from
      `Subscriptions.nutritionist_trial_length_days/0` (the same figure checkout
      grants a first-time subscriber) and is not advertised at 0;
    * research proof numbers come from the mined facts and are hidden at 0;
    * the nutrient figure is `Food.count_tracked_nutrients/0` (distinct nutrients
      with real per-food values); at 0 the copy drops the number.

  The AI copy says what the code does: a client meal-plan draft is stored for
  the nutritionist's review and reaches the client's calendar only when they
  approve it (`NutritionistAgentWorker` → `Professionals.PlanDrafts`).

  Every "Start your practice" button (nav, hero, Pro card, closing) goes to
  `/register?plan=pro` — one name for one action — which
  remembers the intent so the new nutritionist lands on the Pro plan of the upgrade
  page after signing in (`UserRegistrationController.remember_plan/2`). The Free
  card's button is a plain `/register`.
  """
  use MehungryWeb, :live_view
  use MehungryWeb.Presence, :user_tracking

  import MehungryWeb.SvgComponents

  alias Mehungry.Subscriptions
  alias MehungryWeb.UpgradeLive.Index, as: Upgrade

  # Radius of the story's plate ring (SVG user units, viewBox 0 0 400 400).
  @plate_r 176

  @impl true
  def mount(_params, _session, socket) do
    %{
      featured_professional: featured_professional,
      nutrient_count: nutrient_count,
      research_condition_count: research_condition_count,
      research_paper_count: research_paper_count
    } = landing_data()

    {:ok,
     assign(socket,
       page_title: gettext("M3Hungry — Nutritionists, their clients, and you"),
       page_description:
         gettext(
           "For nutritionists: a public profile, client records, graded PubMed evidence and AI meal-plan drafts. For everyone else: find a nutritionist, or learn what's in your food."
         ),
       featured_professional: featured_professional,
       nutrient_count: nutrient_count,
       research_condition_count: research_condition_count,
       research_paper_count: research_paper_count,
       # The real evidence-grading scheme the research search applies (pure, no
       # DB). The "Unclassified" pile is a filing bucket, not a rung.
       research_buckets:
         Enum.reject(Mehungry.Literature.ResearchType.buckets(), fn {key, _, _} ->
           key == :unknown
         end),
       # Offers, read from the code that enforces them.
       pro_trial_days: Subscriptions.nutritionist_trial_length_days(),
       free_meal_plans: Subscriptions.free_trial_meal_plans(),
       free_recipe_generations: Subscriptions.monthly_limit("free", "recipe_generation"),
       plus_limits: plan_limits("m3hungry_plus"),
       pro_limits: plan_limits("pro"),
       plus_price: Upgrade.monthly_price(),
       plus_yearly_price: Upgrade.yearly_price(),
       pro_price: Upgrade.nutritionist_monthly_price(),
       pro_yearly_price: Upgrade.nutritionist_yearly_price()
     )}
  end

  defp plan_limits(tier) do
    %{
      recipes: Subscriptions.monthly_limit(tier, "recipe_generation"),
      meal_plans: Subscriptions.monthly_limit(tier, "meal_plan"),
      client_drafts: Subscriptions.monthly_limit(tier, "nutritionist_meal_plan")
    }
  end

  # The landing data is identical for every anonymous visitor, so it's cached
  # (user-independent, TTL-bounded via Mehungry.ReferenceCache) — the queries run
  # at most once per TTL instead of on every (double-rendered) landing hit. Kept
  # synchronous (not assign_async) so the content stays in the crawler-indexed
  # dead render.
  defp landing_data do
    Mehungry.ReferenceCache.fetch(:landing_bundle_v4, fn ->
      %{
        featured_professional: List.first(Mehungry.Professionals.list_public_professionals()),
        nutrient_count: Mehungry.Food.count_tracked_nutrients(),
        research_condition_count: Mehungry.FactMining.count_conditions_with_mined_facts(),
        research_paper_count: Mehungry.FactMining.count_publications_with_condition_facts()
      }
    end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="landing" phx-hook="LandingScroll" class="landing-page bg-ink text-parchment">
      <.site_nav current_language={@current_language} />
      <.hero
        current_language={@current_language}
        pro_trial_days={@pro_trial_days}
        pro_price={@pro_price}
      />
      <.story />
      <.audiences
        current_language={@current_language}
        featured_professional={@featured_professional}
        nutrient_count={@nutrient_count}
      />
      <.statement />
      <.practice
        current_language={@current_language}
        featured_professional={@featured_professional}
        research_buckets={@research_buckets}
        research_condition_count={@research_condition_count}
        research_paper_count={@research_paper_count}
        pro_limits={@pro_limits}
      />
      <.pricing
        current_language={@current_language}
        pro_trial_days={@pro_trial_days}
        nutrient_count={@nutrient_count}
        free_meal_plans={@free_meal_plans}
        free_recipe_generations={@free_recipe_generations}
        plus_limits={@plus_limits}
        pro_limits={@pro_limits}
        plus_price={@plus_price}
        plus_yearly_price={@plus_yearly_price}
        pro_price={@pro_price}
        pro_yearly_price={@pro_yearly_price}
      />
      <.faq
        current_language={@current_language}
        pro_trial_days={@pro_trial_days}
        pro_price={@pro_price}
      />
      <.closing pro_trial_days={@pro_trial_days} pro_price={@pro_price} />
      <.site_footer current_language={@current_language} />
    </div>
    """
  end

  # ── Nav ─────────────────────────────────────────────────────────────────────

  attr :current_language, :string, required: true

  defp site_nav(assigns) do
    ~H"""
    <nav
      class="fixed inset-x-0 top-0 z-50 h-16 border-b border-ink-panel2 bg-ink/90 backdrop-blur-md sm:h-[72px]"
      aria-label={gettext("Main navigation")}
    >
      <div class="mx-auto flex h-full max-w-6xl items-center justify-between gap-3 px-4 sm:px-6">
        <span class="contents" style="--logo-text-color: #F4EEDD; --logo-tagline-color: #A9A08C;">
          <%!-- The tagline is only legible at the larger size, so it shows from xl. --%>
          <.get_logo id="landing-nav" class="h-9 w-[171px] shrink-0 sm:h-11 sm:w-[209px] xl:hidden" />
          <.get_logo
            id="landing-nav-wide"
            class="hidden h-12 w-[228px] shrink-0 xl:block"
            show_tagline
          />
        </span>

        <%!-- The desktop bar carries the three links that fit beside the logo and
             buttons in Greek as well as English. The phone/tablet menu lists all five. --%>
        <div class="hidden items-center gap-4 whitespace-nowrap text-sm lg:flex xl:gap-6">
          <a
            :for={{href, label, :bar} <- nav_links(@current_language)}
            href={href}
            class={nav_link_class()}
          >
            {label}
          </a>
        </div>

        <div class="flex items-center gap-3">
          <.language_switch current_language={@current_language} class="hidden lg:flex" />
          <a
            href="/login"
            class={[
              "inline-flex min-h-[44px] items-center whitespace-nowrap text-sm",
              nav_link_class()
            ]}
          >
            {gettext("Sign in")}
          </a>
          <a
            href="/register?plan=pro"
            class="hidden whitespace-nowrap rounded-md border border-paprika/40 px-4 py-2 text-sm font-semibold text-paprika-soft transition-colors hover:border-paprika hover:text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika sm:block"
          >
            {gettext("Start your practice")}
          </a>

          <%!-- Phone / tablet menu. A <details> so it opens without JavaScript and
               its links stay in the crawled markup. --%>
          <details id="landing-menu" class="relative lg:hidden">
            <summary
              class="flex h-11 w-11 cursor-pointer list-none items-center justify-center rounded-md border border-ink-panel2 text-parchment transition-colors hover:border-parchment-dim focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika [&::-webkit-details-marker]:hidden"
              aria-label={gettext("Menu")}
            >
              <svg
                class="h-5 w-5"
                fill="none"
                stroke="currentColor"
                viewBox="0 0 24 24"
                aria-hidden="true"
              >
                <path stroke-linecap="round" stroke-width="2" d="M4 7h16M4 12h16M4 17h16" />
              </svg>
            </summary>
            <div class="absolute right-0 top-full mt-3 w-64 rounded-xl border border-ink-panel2 bg-ink-panel p-2 shadow-2xl shadow-black/50">
              <a
                :for={{href, label, _where} <- nav_links(@current_language)}
                href={href}
                onclick="this.closest('details').removeAttribute('open')"
                class="flex min-h-[44px] items-center rounded-lg px-3 text-sm text-parchment transition-colors hover:bg-ink-panel2"
              >
                {label}
              </a>
              <a
                href="/register?plan=pro"
                class="mt-1 flex min-h-[44px] items-center justify-center rounded-lg bg-paprika px-3 text-sm font-bold text-ink sm:hidden"
              >
                {gettext("Start your practice")}
              </a>
              <div class="mt-2 border-t border-ink-panel2 px-3 pb-1 pt-3">
                <.language_switch current_language={@current_language} class="flex" />
              </div>
            </div>
          </details>
        </div>
      </div>
    </nav>
    """
  end

  defp nav_link_class,
    do:
      "text-parchment-dim transition-colors hover:text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"

  # Footer links: 44px tall so they are comfortable to tap on a phone.
  defp footer_link_class,
    do:
      "inline-flex min-h-[44px] items-center transition-colors hover:text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika"

  defp nav_links(lang) do
    [
      {"#for-you", gettext("Who it's for"), :menu},
      {"#practice", gettext("For nutritionists"), :bar},
      {"#pricing", gettext("Pricing"), :bar},
      {"#faq", gettext("Questions"), :menu},
      {"/#{lang}/nutritionists", gettext("Find a nutritionist"), :bar}
    ]
  end

  attr :current_language, :string, required: true
  attr :class, :string, default: "flex"

  # EN / ΕΛ switch. Plain links to the existing no-JS language endpoint, which
  # stores the choice and redirects back to this page under the new locale.
  defp language_switch(assigns) do
    ~H"""
    <div class={[@class, "items-center gap-1 text-sm"]} role="group" aria-label={gettext("Language")}>
      <a
        :for={{code, label} <- [{"en", "EN"}, {"el", "ΕΛ"}]}
        href={"/users/language/#{code}?return_to=/#{@current_language}/welcome"}
        hreflang={code}
        aria-current={if(code == @current_language, do: "true")}
        class={[
          "group inline-flex min-h-[44px] items-center rounded focus-visible:outline focus-visible:outline-2 focus-visible:outline-paprika",
          if(code == @current_language,
            do: "font-semibold text-parchment",
            else: "text-parchment-dim hover:text-parchment"
          )
        ]}
      >
        <span class={[
          "rounded px-2 py-1 transition-colors",
          if(code == @current_language, do: "bg-ink-panel2")
        ]}>
          {label}
        </span>
      </a>
    </div>
    """
  end

  # ── 1. Hero ─────────────────────────────────────────────────────────────────
  # Plays a CSS load sequence (no JS needed), so the first screen never waits on
  # the hook and never flashes.

  attr :current_language, :string, required: true
  attr :pro_trial_days, :integer, required: true
  attr :pro_price, :string, required: true

  defp hero(assigns) do
    ~H"""
    <section
      class="relative flex min-h-[100svh] flex-col justify-end overflow-hidden pb-14 pt-28 sm:pb-20"
      aria-labelledby="hero-heading"
    >
      <svg
        class="lp-hero-rings pointer-events-none absolute -right-48 top-16 h-[44rem] w-[44rem] text-parchment sm:-right-24 lg:top-8"
        viewBox="0 0 400 400"
        fill="none"
        aria-hidden="true"
      >
        <circle cx="200" cy="200" r="196" stroke="currentColor" stroke-opacity="0.07" />
        <circle
          cx="200"
          cy="200"
          r="150"
          stroke="currentColor"
          stroke-opacity="0.05"
          stroke-dasharray="2 7"
        />
        <circle
          class="lp-hero-arc"
          cx="200"
          cy="200"
          r="196"
          pathLength="1"
          stroke-width="1.5"
          transform="rotate(-90 200 200)"
        />
      </svg>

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
          )}</span></span>
          <span class="lp-line"><span class="lp-rise-line italic text-paprika-soft" style="--d: 260ms">{gettext(
            "begins with a reason."
          )}</span></span>
        </h1>

        <div class="mt-10 grid gap-8 border-t border-ink-panel2 pt-8 lg:grid-cols-[1fr_auto] lg:items-end lg:gap-16">
          <p class="lp-rise max-w-xl text-lg leading-relaxed text-parchment-dim" style="--d: 420ms">
            {gettext(
              "A diagnosis, a blood test, a goal. M3Hungry brings together the people who need to change how they eat and the nutritionists who know how, and gives both the tools to keep going."
            )}
          </p>
          <div class="lp-rise" style="--d: 540ms">
            <div class="flex flex-col gap-3 sm:flex-row sm:items-center">
              <a href="/register?plan=pro" class={primary_button_class()}>
                {gettext("Start your practice")}
              </a>
              <a href={"/#{@current_language}/nutritionists"} class={secondary_button_class()}>
                {gettext("Find a nutritionist")}
              </a>
            </div>
            <%!-- The offer belongs to the practice button only, so it says so. --%>
            <p class="mt-4 text-sm text-parchment-dim">
              {gettext("For nutritionists")}: {pro_terms(@pro_trial_days, @pro_price)}
            </p>
          </div>
        </div>
      </div>
    </section>
    """
  end

  # ── 2. Story — the plate ring draws as you scroll ───────────────────────────
  # The checkpoints are ordinary flowing blocks (indexable, readable without JS);
  # the ring sits in a sticky column beside them (behind them on phones). The hook
  # writes the scroll progress to `--p` and marks the active step.

  defp story(assigns) do
    steps = story_steps()
    count = length(steps)

    assigns =
      assign(assigns,
        steps: Enum.with_index(steps),
        count: count,
        ticks: plate_ticks(count),
        plate_r: @plate_r
      )

    ~H"""
    <section
      id="story"
      class="lp-story relative border-t border-ink-panel2"
      data-track="pin"
      data-steps={@count}
      aria-label={gettext("Why M3Hungry exists")}
    >
      <div class="mx-auto grid max-w-6xl grid-cols-1 px-4 sm:px-6 lg:grid-cols-[1fr_1.15fr] lg:gap-16">
        <div class="pointer-events-none [grid-area:1/1] lg:[grid-area:auto]" aria-hidden="true">
          <div class="sticky top-0 flex h-[100svh] items-center justify-center">
            <div class="lp-plate relative aspect-square w-[min(84vw,30rem)] opacity-25 lg:opacity-100">
              <svg viewBox="0 0 400 400" class="h-full w-full" fill="none">
                <circle cx="200" cy="200" r={@plate_r} class="lp-plate-rim" />
                <circle cx="200" cy="200" r="126" class="lp-plate-well" />
                <circle
                  cx="200"
                  cy="200"
                  r={@plate_r}
                  pathLength="1"
                  class="lp-plate-ring"
                  transform="rotate(-90 200 200)"
                />
                <circle
                  :for={{x, y, i} <- @ticks}
                  cx={x}
                  cy={y}
                  r="7"
                  class="lp-plate-tick"
                  data-step={i}
                />
              </svg>
              <div class="absolute inset-0 grid place-items-center">
                <span
                  :for={{_step, i} <- @steps}
                  class="lp-plate-count font-display [font-variant-numeric:tabular-nums]"
                  data-step={i}
                >
                  {i + 1}<span class="text-parchment-dim">/{@count}</span>
                </span>
              </div>
            </div>
          </div>
        </div>

        <div class="relative [grid-area:1/1] lg:[grid-area:auto]">
          <div
            :for={{{title, body}, i} <- @steps}
            class={
              [
                "lp-checkpoint flex flex-col justify-center py-16",
                # The first beat sits closer to the hero on phones, where the ring
                # is only a faint backdrop and a tall gap reads as an empty screen.
                if(i == 0, do: "min-h-[40svh] lg:min-h-[60svh]", else: "min-h-[60svh]")
              ]
            }
            data-step={i}
          >
            <h2
              class={[
                "font-display text-4xl font-medium leading-[1.05] tracking-tight sm:text-6xl",
                if(i == @count - 1, do: "text-paprika-soft", else: "text-parchment")
              ]}
              data-reveal
            >
              {title}
            </h2>
            <p
              class="mt-5 max-w-md text-lg leading-relaxed text-parchment-dim"
              data-reveal
              style="--d: 120ms"
            >
              {body}
            </p>
          </div>
        </div>
      </div>
    </section>
    """
  end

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

  # One tick per story step, spaced evenly round the rim, starting at 12 o'clock.
  defp plate_ticks(count) do
    for i <- 0..(count - 1) do
      angle = -:math.pi() / 2 + 2 * :math.pi() * i / count

      {Float.round(200 + @plate_r * :math.cos(angle), 2),
       Float.round(200 + @plate_r * :math.sin(angle), 2), i}
    end
  end

  # ── 3. Who it's for ─────────────────────────────────────────────────────────
  # The page's one light section: a deliberate break after the story. The tag on
  # each card is the plan that person actually uses.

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
            cta_href="#practice"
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
              <.google_play_badge placement="landing" class="mt-5 h-12" />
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
            cta_label={gettext("Explore foods")}
            cta_href={"/#{@current_language}/foods"}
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

  # ── 4. Statement — the words light up as you scroll ─────────────────────────

  defp statement(assigns) do
    words =
      gettext(
        "Nutrition is a relationship between two people. Good software makes it easier, then gets out of the way."
      )
      |> String.split(~r/\s+/, trim: true)

    assigns = assign(assigns, words: Enum.with_index(words), word_count: length(words))

    ~H"""
    <section
      class="lp-words border-y border-ink-panel2 py-28 sm:py-40"
      data-track="words"
      aria-labelledby="statement-heading"
    >
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <p class="lp-eyebrow text-basil" data-reveal>
          <span class="lp-rule" aria-hidden="true"></span>{gettext("Why we built it")}
        </p>
        <h2
          id="statement-heading"
          class="mt-6 max-w-5xl font-display text-[2rem] font-medium leading-[1.15] tracking-tight text-parchment sm:text-5xl lg:text-6xl"
          style={"--n: #{@word_count}"}
        >
          <span :for={{word, i} <- @words} class="lp-word" style={"--i: #{i}"}>{word}</span>
        </h2>
      </div>
    </section>
    """
  end

  # ── 5. The practice — four benefits, pinned on desktop ──────────────────────

  attr :current_language, :string, required: true
  attr :featured_professional, :any, required: true
  attr :research_buckets, :list, required: true
  attr :research_condition_count, :integer, required: true
  attr :research_paper_count, :integer, required: true
  attr :pro_limits, :map, required: true

  defp practice(assigns) do
    ~H"""
    <section
      id="practice"
      class="scroll-mt-20 bg-ink-panel pt-24 sm:pt-32"
      aria-labelledby="practice-heading"
    >
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <div class="max-w-3xl" data-reveal>
          <p class="lp-eyebrow text-basil">
            <span class="lp-rule" aria-hidden="true"></span>{gettext("For nutritionists")}
          </p>
          <h2
            id="practice-heading"
            class="mt-4 font-display text-4xl font-medium leading-[1.05] tracking-tight text-parchment sm:text-6xl"
          >
            {gettext("Your whole practice.")}
            <span class="block italic text-paprika-soft">{gettext("One place.")}</span>
          </h2>
        </div>
      </div>

      <div class="lp-benefits" data-track="pin" data-steps="4" style="--steps: 4">
        <div class="lp-benefits-stage">
          <div class="mx-auto w-full max-w-6xl px-4 sm:px-6">
            <div class="lp-benefits-meta" aria-hidden="true">
              <span class="text-xs font-semibold uppercase tracking-widest text-parchment-dim">
                {gettext("Pro")}
              </span>
              <span class="flex flex-1 gap-1.5">
                <span :for={i <- 0..3} class="lp-seg" data-step={i}></span>
              </span>
            </div>

            <div class="lp-slides">
              <.benefit_slide
                step={0}
                id="literature"
                eyebrow={gettext("Literature assistant")}
                title={gettext("The evidence, graded.")}
                title_accent={gettext("The conclusion, yours.")}
              >
                <:visual>
                  <.evidence_card research_buckets={@research_buckets} />
                </:visual>
                <p>
                  {gettext(
                    "Pick a condition and get the findings from PubMed, grouped by paper and ordered by study quality: meta-analyses first, then trials, then cohorts. Every finding links to its source, with verbatim quotes where the paper's licence allows."
                  )}
                </p>
                <p :if={@research_paper_count > 0} class="mt-4 text-sm">
                  <span class="font-semibold text-parchment [font-variant-numeric:tabular-nums]">
                    {fmt_count(@research_paper_count)}
                  </span>
                  {gettext("papers cited")}
                  <%!-- A handful of conditions reads as thin coverage beside the
                       paper count, so it waits until there are enough to be proof. --%>
                  <span :if={@research_condition_count >= 10}>
                    <span class="mx-2 text-ink-panel2" aria-hidden="true">/</span>
                    <span class="font-semibold text-parchment [font-variant-numeric:tabular-nums]">
                      {fmt_count(@research_condition_count)}
                    </span>
                    {gettext("conditions covered")}
                  </span>
                </p>
                <p class="mt-4 text-sm">
                  {gettext(
                    "No fabricated verdicts on conditions — we surface the evidence and its provenance. You reach the conclusion, and it stays defensibly yours."
                  )}
                </p>
              </.benefit_slide>

              <.benefit_slide
                step={1}
                eyebrow={gettext("Client records")}
                title={gettext("A file for every client.")}
              >
                <:visual>
                  <.client_file_card />
                </:visual>
                <p>
                  {gettext(
                    "Intake, visits, conditions and measurements over time, with BMI, BMR and TDEE worked out for you. The research notes you saved for a client's condition are one click from their file."
                  )}
                </p>
              </.benefit_slide>

              <.benefit_slide
                step={2}
                eyebrow={gettext("AI meal-plan drafts")}
                title={gettext("Draft the week.")}
                title_accent={gettext("Then make it yours.")}
              >
                <:visual>
                  <.draft_card />
                </:visual>
                <p>
                  {gettext(
                    "Describe the goal, a cuisine, a constraint. The AI drafts a week from recipes whose nutrition is calculated from USDA data, keeping to the client's diet and the foods they avoid. Nothing reaches your client until you approve it, and you can change any meal afterwards."
                  )}
                </p>
                <ul class="mt-5 space-y-2.5 text-sm text-parchment">
                  <li class="flex items-start gap-2.5">
                    <.check_icon class="mt-0.5 h-4 w-4 shrink-0 text-basil-soft" />
                    {gettext("%{count} client meal-plan drafts a month on Pro",
                      count: @pro_limits.client_drafts
                    )}
                  </li>
                  <li class="flex items-start gap-2.5">
                    <.check_icon class="mt-0.5 h-4 w-4 shrink-0 text-basil-soft" />
                    {gettext("Nutrition calculated from USDA FoodData Central, not estimated")}
                  </li>
                </ul>
              </.benefit_slide>

              <.benefit_slide
                step={3}
                eyebrow={gettext("Getting found")}
                title={gettext("Clients find you.")}
                title_accent={gettext("Then they book.")}
              >
                <:visual>
                  <.booking_card featured_professional={@featured_professional} />
                </:visual>
                <p>
                  {gettext(
                    "A public profile and directory listing that search engines index, so clients looking in your city find you. Set your weekly hours; clients request a slot, you accept, and a calendar invite goes out. Optional two-way Google Calendar sync."
                  )}
                </p>
                <a
                  href={profile_href(@featured_professional, @current_language)}
                  class="lp-arrow-link mt-3 inline-flex min-h-[44px] items-center gap-2 text-sm font-semibold text-paprika-soft focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"
                >
                  {profile_link_label(@featured_professional)}<span
                    aria-hidden="true"
                    class="lp-arrow"
                  >→</span>
                </a>
              </.benefit_slide>
            </div>
          </div>
        </div>
      </div>
      <div class="pb-24 sm:pb-32"></div>
    </section>
    """
  end

  attr :step, :integer, required: true
  attr :id, :string, default: nil
  attr :eyebrow, :string, required: true
  attr :title, :string, required: true
  attr :title_accent, :string, default: nil
  slot :visual, required: true
  slot :inner_block, required: true

  defp benefit_slide(assigns) do
    ~H"""
    <article
      id={@id}
      class="lp-slide grid scroll-mt-24 grid-cols-1 items-center gap-10 py-12 lg:grid-cols-[1.05fr_1fr] lg:gap-16"
      data-step={@step}
    >
      <div class="lp-slide-visual" data-reveal>{render_slot(@visual)}</div>
      <div class="lp-slide-copy" data-reveal style="--d: 120ms">
        <p class="text-xs font-semibold uppercase tracking-widest text-basil">{@eyebrow}</p>
        <h3 class="mt-3 font-display text-3xl font-medium leading-[1.08] tracking-tight text-parchment sm:text-5xl">
          {@title}
          <span :if={@title_accent} class="block italic text-paprika-soft">{@title_accent}</span>
        </h3>
        <div class="mt-5 max-w-lg leading-relaxed text-parchment-dim">
          {render_slot(@inner_block)}
        </div>
      </div>
    </article>
    """
  end

  # ── Illustrations (all labelled as examples where they show sample data) ───

  attr :featured_professional, :any, required: true

  defp profile_card(assigns) do
    ~H"""
    <p class="truncate rounded-md border border-ink-panel2 bg-ink-panel px-3 py-1.5 text-xs text-parchment-dim">
      m3hungry.com/nutritionists<span :if={@featured_professional && @featured_professional.slug}>/{@featured_professional.slug}</span>
    </p>
    <div class="mt-6 flex items-center gap-4">
      <%= if @featured_professional && @featured_professional.photo_url do %>
        <img
          src={@featured_professional.photo_url}
          alt=""
          class="h-16 w-16 rounded-full object-cover ring-2 ring-basil/30"
          loading="lazy"
          width="64"
          height="64"
        />
      <% else %>
        <div class="flex h-16 w-16 shrink-0 items-center justify-center rounded-full bg-paprika/15 font-display text-xl font-bold text-paprika-soft">
          {profile_initials(@featured_professional)}
        </div>
      <% end %>
      <div class="min-w-0">
        <p class="truncate font-display text-lg text-parchment">
          {profile_display_name(@featured_professional)}
        </p>
        <p class="truncate text-sm text-parchment-dim">{profile_tagline(@featured_professional)}</p>
      </div>
    </div>
    <div class="mt-6 flex gap-2 text-xs">
      <span class="rounded-full border border-basil/30 bg-basil/10 px-3 py-1 text-basil-soft">
        {gettext("Book a visit")}
      </span>
      <span class="rounded-full border border-ink-panel2 px-3 py-1 text-parchment-dim">
        {gettext("Articles")}
      </span>
    </div>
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

  defp food_card(assigns) do
    ~H"""
    <p class="font-display text-lg text-parchment">{gettext("Lentils, cooked")}</p>
    <p class="text-xs text-parchment-dim">{gettext("per 100 g · USDA FoodData Central")}</p>
    <dl class="mt-5 space-y-3 text-xs">
      <div :for={
        {name, width} <- [
          {gettext("Folate"), 45},
          {gettext("Dietary Fiber"), 28},
          {gettext("Iron"), 18},
          {gettext("Protein"), 16}
        ]
      }>
        <div class="flex justify-between text-parchment-dim">
          <dt>{name}</dt>
        </div>
        <dd class="mt-1 h-1.5 rounded-full bg-ink-panel2">
          <span class="lp-bar block h-full rounded-full bg-basil" style={"--w: #{width}%"}></span>
        </dd>
      </div>
    </dl>
    """
  end

  attr :research_buckets, :list, required: true

  defp evidence_card(assigns) do
    ~H"""
    <figure>
      <div class="rounded-2xl border border-ink-panel2 bg-ink p-5 shadow-2xl shadow-black/40">
        <div class="mb-3 flex items-center justify-between gap-3 text-xs text-parchment-dim">
          <span class="truncate rounded-md border border-ink-panel2 bg-ink-panel px-3 py-1.5">
            {gettext("Ulcerative colitis")}
          </span>
          <span class="shrink-0">{gettext("Ranked by study quality")}</span>
        </div>
        <ol class="space-y-1">
          <li
            :for={{key, _label, order} <- @research_buckets}
            class={[
              "lp-rung flex items-center justify-between gap-3 rounded-md border px-3 py-1.5 text-sm",
              if(order == 1,
                do: "border-paprika/50 bg-paprika/10 font-medium text-parchment",
                else: "border-ink-panel2 bg-ink-panel text-parchment-dim"
              )
            ]}
            style={"width: #{max(100 - (order - 1) * 6, 58)}%; --d: #{(order - 1) * 70}ms;"}
          >
            <span class="min-w-0 sm:truncate">{bucket_label(key)}</span>
            <span
              :if={order == 1}
              class="shrink-0 text-[10px] font-semibold uppercase tracking-wide text-paprika-soft"
            >
              {gettext("Strongest")}
            </span>
          </li>
        </ol>
        <div class="mt-4 rounded-xl border border-basil/25 bg-basil/5 p-3">
          <p class="mb-1 text-xs font-medium text-basil">{gettext("Your saved note")}</p>
          <p class="font-display text-base text-parchment">
            {gettext("\"Low-residue during flares; reintroduce fibre gradually in remission.\"")}
          </p>
          <p class="mt-2 text-xs text-parchment-dim">
            {gettext("Saved from a 2021 systematic review · your words")}
          </p>
        </div>
      </div>
      <figcaption class="mt-3 text-xs text-parchment-dim/70">
        {gettext("Example. The hierarchy is the one the research search groups findings into.")}
      </figcaption>
    </figure>
    """
  end

  defp client_file_card(assigns) do
    ~H"""
    <div class="rounded-2xl border border-ink-panel2 bg-ink p-5 sm:p-6" aria-hidden="true">
      <div class="flex items-center gap-3 border-b border-ink-panel2 pb-4">
        <div class="flex h-10 w-10 items-center justify-center rounded-full bg-paprika/10 font-bold text-paprika">
          MK
        </div>
        <div>
          <p class="font-display font-medium text-parchment">{gettext("Client file")}</p>
          <p class="text-xs text-parchment-dim">{gettext("Dietary history · Visits")}</p>
        </div>
      </div>
      <div class="mt-5 flex items-end justify-between">
        <div>
          <p class="text-xs text-parchment-dim">{gettext("Weight")}</p>
          <p class="font-display text-3xl text-parchment [font-variant-numeric:tabular-nums]">
            78.4 <span class="text-sm text-parchment-dim">kg</span>
          </p>
        </div>
        <svg viewBox="0 0 120 40" class="h-12 w-36 text-basil" fill="none">
          <polyline
            class="lp-draw"
            pathLength="1"
            points="2,8 22,11 42,10 62,18 82,24 100,27 118,33"
            stroke="currentColor"
            stroke-width="2"
            stroke-linecap="round"
            stroke-linejoin="round"
          />
          <circle cx="118" cy="33" r="3" fill="currentColor" />
        </svg>
      </div>
      <dl class="mt-5 grid grid-cols-3 gap-2 border-t border-ink-panel2 pt-4 text-center">
        <div :for={{label, value} <- [{"BMI", "25.6"}, {"BMR", "1,640"}, {"TDEE", "2,250"}]}>
          <dt class="text-[11px] uppercase tracking-wide text-parchment-dim">{label}</dt>
          <dd class="text-sm font-semibold text-parchment [font-variant-numeric:tabular-nums]">
            {value}
          </dd>
        </div>
      </dl>
      <div class="mt-5 flex flex-wrap items-center gap-2 border-t border-ink-panel2 pt-4 text-xs">
        <span class="rounded-md border border-paprika/30 bg-paprika/10 px-2.5 py-1 text-paprika-soft">
          {gettext("Ulcerative colitis")}
        </span>
        <span class="text-basil">{gettext("Notes")} →</span>
      </div>
    </div>
    <p class="mt-3 text-xs text-parchment-dim/70">{gettext("Client-record figures are examples.")}</p>
    """
  end

  defp draft_card(assigns) do
    ~H"""
    <figure>
      <div class="rounded-2xl border border-ink-panel2 bg-ink p-5 sm:p-6">
        <div class="flex justify-end">
          <p class="max-w-sm rounded-2xl rounded-tr-sm border border-paprika/20 bg-paprika/10 px-4 py-2.5 text-sm text-parchment">
            {gettext("A week for Maria: 1,900 kcal, Mediterranean, more iron, no shellfish.")}
          </p>
        </div>
        <div class="mt-4 rounded-xl border border-ink-panel2 bg-ink-panel">
          <div class="flex items-center justify-between border-b border-ink-panel2 px-4 py-3">
            <p class="text-sm font-semibold text-parchment">{gettext("Monday")}</p>
            <p class="text-xs text-parchment-dim [font-variant-numeric:tabular-nums]">1,890 kcal</p>
          </div>
          <dl class="divide-y divide-ink-panel2 text-sm">
            <div
              :for={
                {slot, meal} <- [
                  {gettext("Breakfast"), gettext("Greek yoghurt, walnuts, orange")},
                  {gettext("Lunch"), gettext("Lentil soup, green salad, fruit")},
                  {gettext("Snack"), gettext("Almonds and a pear")},
                  {gettext("Dinner"), gettext("Leftover lentil soup")}
                ]
              }
              class="flex gap-4 px-4 py-2.5"
            >
              <dt class="w-20 shrink-0 text-parchment-dim">{slot}</dt>
              <dd class="text-parchment">{meal}</dd>
            </div>
          </dl>
        </div>
        <p class="mt-4 text-xs text-parchment-dim">
          {gettext("Draft · not visible to the client until you approve")}
        </p>
      </div>
      <figcaption class="mt-3 text-xs text-parchment-dim/70">
        {gettext("Example draft. Yours depends on the client and the request.")}
      </figcaption>
    </figure>
    """
  end

  attr :featured_professional, :any, required: true

  defp booking_card(assigns) do
    ~H"""
    <div class="rounded-2xl border border-ink-panel2 bg-ink p-5 sm:p-6" aria-hidden="true">
      <.profile_card featured_professional={@featured_professional} />
      <div class="mt-6 border-t border-ink-panel2 pt-5">
        <p class="mb-3 text-xs text-parchment-dim">{gettext("Thursday")}</p>
        <div class="grid grid-cols-3 gap-2 text-center text-sm [font-variant-numeric:tabular-nums]">
          <span class="rounded-md border border-ink-panel2 py-2 text-parchment-dim/50 line-through">09:00</span>
          <span class="rounded-md border border-basil/30 bg-basil/10 py-2 text-basil">10:00</span>
          <span class="rounded-md border border-ink-panel2 py-2 text-parchment">11:00</span>
        </div>
        <p class="mt-4 rounded-md border border-basil/20 bg-basil/5 px-3 py-2 text-xs text-basil-soft">
          {gettext("Request for 10:00 — accept to send the calendar invite")}
        </p>
      </div>
    </div>
    <p class="mt-3 text-xs text-parchment-dim/70">{gettext("Booking times are examples.")}</p>
    """
  end

  # ── 6. Pricing ──────────────────────────────────────────────────────────────

  attr :current_language, :string, required: true
  attr :pro_trial_days, :integer, required: true
  attr :nutrient_count, :integer, required: true
  attr :free_meal_plans, :integer, required: true
  attr :free_recipe_generations, :integer, required: true
  attr :plus_limits, :map, required: true
  attr :pro_limits, :map, required: true
  attr :plus_price, :string, required: true
  attr :plus_yearly_price, :string, required: true
  attr :pro_price, :string, required: true
  attr :pro_yearly_price, :string, required: true

  defp pricing(assigns) do
    ~H"""
    <section
      id="pricing"
      class="scroll-mt-20 border-t border-ink-panel2 py-24 sm:py-32"
      aria-labelledby="pricing-heading"
    >
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <div class="mb-14 grid gap-6 lg:grid-cols-[1.4fr_1fr] lg:items-end lg:gap-16" data-reveal>
          <div>
            <p class="lp-eyebrow text-basil">
              <span class="lp-rule" aria-hidden="true"></span>{gettext("Pricing")}
            </p>
            <h2
              id="pricing-heading"
              class="mt-4 font-display text-4xl font-medium tracking-tight text-parchment sm:text-6xl"
            >
              {gettext("Nutritionists work on Pro.")}
            </h2>
          </div>
          <p class="max-w-md text-parchment-dim">
            {gettext("Your clients can stay on Free for as long as they like.")}
          </p>
        </div>

        <%!-- Cheapest to dearest in the markup and on desktop; on phones Pro, the
             plan this page is about, is shown first. --%>
        <div class="grid grid-cols-1 items-stretch gap-6 md:grid-cols-3">
          <.plan_card
            delay={0}
            name={gettext("Free")}
            audience={gettext("For clients and the self-guided")}
            price="€0"
            note={gettext("No credit card required")}
            features={free_features(@nutrient_count, @free_meal_plans, @free_recipe_generations)}
            cta_label={gettext("Create a free account")}
            cta_href="/register"
          />
          <.plan_card
            delay={120}
            name="M3Hungry Plus"
            audience={gettext("For people who cook and plan a lot")}
            price={@plus_price}
            note={gettext("or %{price} a year", price: @plus_yearly_price)}
            features={[
              gettext("Everything in Free"),
              gettext("%{count} AI recipe generations / month", count: @plus_limits.recipes),
              gettext("%{count} AI meal plans / month", count: @plus_limits.meal_plans)
            ]}
            cta_label={gettext("Get M3Hungry Plus")}
            cta_href={"/#{@current_language}/upgrade"}
          />
          <.plan_card
            delay={240}
            name="Pro"
            audience={gettext("For nutritionists")}
            price={@pro_price}
            note={pro_note(@pro_trial_days, @pro_yearly_price)}
            featured
            class="order-first md:order-none"
            features={[
              gettext("Everything in M3Hungry Plus"),
              gettext("Public profile and directory listing"),
              gettext("Booking & appointment calendar"),
              gettext("Client records & dietary history"),
              gettext("Literature assistant + research notes"),
              gettext("%{count} client meal-plan drafts / month",
                count: @pro_limits.client_drafts
              ),
              gettext("%{count} AI recipe generations / month", count: @pro_limits.recipes),
              gettext("%{count} AI meal plans / month", count: @pro_limits.meal_plans)
            ]}
            cta_label={gettext("Start your practice")}
            cta_href="/register?plan=pro"
          />
        </div>

        <p class="mt-6 text-center text-xs text-parchment-dim">
          {gettext("Payments processed securely by Stripe. Cancel any subscription anytime.")}
        </p>
      </div>
    </section>
    """
  end

  attr :delay, :integer, default: 0
  attr :name, :string, required: true
  attr :audience, :string, required: true
  attr :price, :string, required: true
  attr :note, :string, required: true
  attr :features, :list, required: true
  attr :cta_label, :string, required: true
  attr :cta_href, :string, required: true
  attr :featured, :boolean, default: false
  attr :class, :string, default: nil

  defp plan_card(assigns) do
    ~H"""
    <div
      class={[
        "flex h-full flex-col rounded-[1.75rem] p-6 sm:p-7",
        @class,
        if(@featured,
          do: "border-2 border-paprika bg-ink-panel shadow-xl shadow-black/30",
          else: "border border-ink-panel2 bg-ink-panel/50"
        )
      ]}
      data-reveal
      style={"--d: #{@delay}ms"}
    >
      <h3 class="font-display text-2xl font-medium text-parchment">{@name}</h3>
      <p class={["mt-0.5 text-xs", if(@featured, do: "text-paprika-soft", else: "text-parchment-dim")]}>
        {@audience}
      </p>
      <div class="mt-5 flex items-baseline gap-1">
        <span class="font-display text-5xl text-parchment [font-variant-numeric:tabular-nums]">
          {@price}
        </span>
        <span class="text-sm text-parchment-dim">{gettext("/month")}</span>
      </div>
      <p class="mt-1 text-xs text-parchment-dim">{@note}</p>
      <ul class="my-6 flex-1 space-y-2.5 text-sm">
        <li :for={feature <- @features} class="flex items-start gap-2 text-parchment">
          <.check_icon class="mt-0.5 h-3.5 w-3.5 shrink-0 text-basil-soft" />
          {feature}
        </li>
      </ul>
      <a
        href={@cta_href}
        class={[
          "block w-full rounded-full py-3 text-center text-sm transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika",
          if(@featured,
            do: "bg-paprika font-bold text-ink hover:bg-paprika-soft",
            else: "border border-ink-panel2 font-medium text-parchment hover:border-parchment-dim"
          )
        ]}
      >
        {@cta_label}
      </a>
    </div>
    """
  end

  # The self-guided card's nutrient line: the real count, or no number at all.
  defp nutrients_point(count) when count > 0,
    do: gettext("%{count} nutrients tracked, from USDA data", count: count)

  defp nutrients_point(_), do: gettext("Nutrients tracked from USDA data")

  # The free tier's AI allowances are listed only when the code grants them.
  defp free_features(nutrient_count, free_meal_plans, free_recipe_generations) do
    [
      if(nutrient_count > 0,
        do: gettext("Nutrition tracking across %{count} nutrients", count: nutrient_count),
        else: gettext("Full nutrition tracking")
      ),
      gettext("Unlimited manual recipe creation"),
      gettext("Meal calendar planning"),
      gettext("Browse and share community recipes"),
      gettext("Shopping lists you can share"),
      if(free_meal_plans > 0,
        do: gettext("%{count} AI meal plans to try", count: free_meal_plans)
      ),
      if(free_recipe_generations > 0,
        do: gettext("%{count} AI recipe generations / month", count: free_recipe_generations)
      )
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp pro_note(trial_days, yearly_price) when trial_days > 0,
    do:
      gettext("First %{days} days free · or %{price} a year",
        days: trial_days,
        price: yearly_price
      )

  defp pro_note(_trial_days, yearly_price),
    do: gettext("or %{price} a year", price: yearly_price)

  # ── 7. Questions ────────────────────────────────────────────────────────────
  # <details> so the answers open without JavaScript and stay in the crawled page.

  attr :current_language, :string, required: true
  attr :pro_trial_days, :integer, required: true
  attr :pro_price, :string, required: true

  defp faq(assigns) do
    assigns =
      assign(assigns,
        items: [
          {gettext("Do my clients have to pay?"),
           gettext(
             "No. Clients use M3Hungry on the Free plan: they follow the week you plan, log meals and keep a shopping list. Only the nutritionist needs Pro."
           )},
          {gettext("Does the AI decide what my client eats?"),
           gettext(
             "No. It writes a first draft of the week from recipes whose nutrition is calculated from USDA data, within the client's diet and avoid list. You review it, remove what doesn't fit, and approve it onto their calendar; the plan is yours."
           )},
          {gettext("Is the research a recommendation?"),
           gettext(
             "No. We show what published papers found, with the study type and a link to the source. The clinical judgement stays with you."
           )},
          {gettext("Where does the nutrition data come from?"),
           gettext(
             "From USDA FoodData Central. Recipe nutrition is calculated from each ingredient's USDA values, not estimated by AI."
           )},
          {gettext("Who owns my clients and their records?"),
           gettext(
             "You do. Your client list and their files belong to you: we don't market to your clients or hand them to anyone else. There is no contract either — cancel Pro whenever you like."
           )},
          {gettext("What does it cost to start?"),
           gettext("No up-front licence. %{terms}",
             terms: pro_terms(assigns.pro_trial_days, assigns.pro_price)
           )}
        ]
      )

    ~H"""
    <section
      id="faq"
      class="scroll-mt-20 border-t border-ink-panel2 bg-ink-panel py-24 sm:py-32"
      aria-labelledby="faq-heading"
    >
      <div class="mx-auto grid max-w-6xl gap-12 px-4 sm:px-6 lg:grid-cols-[1fr_1.6fr] lg:gap-16">
        <div data-reveal>
          <p class="lp-eyebrow text-basil">
            <span class="lp-rule" aria-hidden="true"></span>{gettext("Questions")}
          </p>
          <h2
            id="faq-heading"
            class="mt-4 font-display text-4xl font-medium tracking-tight text-parchment sm:text-5xl"
          >
            {gettext("Before you start.")}
          </h2>
          <p class="mt-4 text-sm text-parchment-dim">
            <a
              href={"/#{@current_language}/methodology"}
              class="inline-flex min-h-[44px] items-center underline decoration-ink-panel2 underline-offset-4 hover:text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika"
            >
              {gettext("How our data works")}
            </a>
          </p>
        </div>
        <div class="border-t border-ink-panel2" data-reveal style="--d: 120ms">
          <details :for={{q, a} <- @items} class="lp-faq group border-b border-ink-panel2">
            <summary class="flex cursor-pointer list-none items-center justify-between gap-6 py-5 font-display text-lg text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika sm:text-xl [&::-webkit-details-marker]:hidden">
              {q}
              <span
                class="grid h-8 w-8 shrink-0 place-items-center rounded-full border border-ink-panel2 text-parchment-dim transition-transform group-open:rotate-45"
                aria-hidden="true"
              >
                +
              </span>
            </summary>
            <p class="max-w-2xl pb-6 leading-relaxed text-parchment-dim">{a}</p>
          </details>
        </div>
      </div>
    </section>
    """
  end

  # ── Closing call to action ──────────────────────────────────────────────────

  attr :pro_trial_days, :integer, required: true
  attr :pro_price, :string, required: true

  defp closing(assigns) do
    ~H"""
    <section class="py-24 sm:py-32" aria-labelledby="cta-heading">
      <div class="mx-auto max-w-3xl px-4 text-center sm:px-6" data-reveal>
        <h2
          id="cta-heading"
          class="font-display text-4xl font-medium tracking-tight text-parchment sm:text-6xl"
        >
          {gettext("Build a practice that's unmistakably yours.")}
        </h2>
        <p class="mt-5 text-parchment-dim">
          {gettext("Create your account, then start Pro to open your profile and workspace.")}
          {pro_terms(@pro_trial_days, @pro_price)}
        </p>
        <a href="/register?plan=pro" class={["mt-9 inline-block", primary_button_class()]}>
          {gettext("Start your practice")}
        </a>
      </div>
    </section>
    """
  end

  # ── Footer ──────────────────────────────────────────────────────────────────

  attr :current_language, :string, required: true

  defp site_footer(assigns) do
    ~H"""
    <footer class="border-t border-ink-panel2 bg-ink py-10" aria-label={gettext("Site footer")}>
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <div class="flex flex-col items-center justify-between gap-6 sm:flex-row">
          <div>
            <span
              id="footer-logo-wrap"
              class="contents"
              style="--logo-text-color: #F4EEDD; --logo-tagline-color: #A9A08C;"
            >
              <.get_logo id="footer-logo" class="mb-1 h-8 w-[152px]" />
            </span>
            <p class="text-xs text-parchment-dim">{gettext("Know what's on your plate.")}</p>
          </div>
          <nav
            class="flex flex-wrap justify-center gap-x-6 gap-y-0 text-sm text-parchment-dim"
            aria-label={gettext("Footer navigation")}
          >
            <a href={"/#{@current_language}/browse"} class={footer_link_class()}>
              {gettext("Browse")}
            </a>
            <a href={"/#{@current_language}/foods"} class={footer_link_class()}>
              {gettext("Foods")}
            </a>
            <a
              href={"/#{@current_language}/nutritionists"}
              class={footer_link_class()}
            >
              {gettext("Nutritionists")}
            </a>
            <a href="#pricing" class={footer_link_class()}>
              {gettext("Pricing")}
            </a>
            <a href={"/#{@current_language}/about"} class={footer_link_class()}>
              {gettext("About")}
            </a>
            <a
              href={"/#{@current_language}/methodology"}
              class={footer_link_class()}
            >
              {gettext("How our data works")}
            </a>
            <a href="/privacy_policy" class={footer_link_class()}>
              {gettext("Privacy")}
            </a>
            <a href="/terms" class={footer_link_class()}>
              {gettext("Terms")}
            </a>
            <a href="/cookies" class={footer_link_class()}>
              {gettext("Cookies")}
            </a>
            <a href="/legal" class={footer_link_class()}>
              {gettext("Legal Notice")}
            </a>
            <a
              href={MehungryWeb.AppLinks.android_url("landing_footer")}
              target="_blank"
              rel="noopener"
              class={footer_link_class()}
            >
              {gettext("Android app")}
            </a>
            <a href={"/#{@current_language}/feedback"} class={footer_link_class()}>
              {gettext("Feedback")}
            </a>
          </nav>
        </div>
        <div class="mt-8 flex flex-col items-center gap-4 border-t border-ink-panel2 pt-6 text-center text-xs text-parchment-dim/70">
          <.language_switch current_language={@current_language} />
          <p>
            {gettext("© %{year} M3Hungry. Nutrition data from USDA FoodData Central.",
              year: Date.utc_today().year
            )}
            <.google_play_trademark class="mt-1 block" />
          </p>
        </div>
      </div>
    </footer>
    """
  end

  # ── Small presentational helpers ────────────────────────────────────────────

  defp primary_button_class,
    do:
      "rounded-full bg-paprika px-8 py-3.5 text-center text-base font-bold text-ink shadow-lg shadow-black/30 transition-colors hover:bg-paprika-soft focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-parchment"

  defp secondary_button_class,
    do:
      "rounded-full border border-parchment/25 px-8 py-3.5 text-center text-base font-semibold text-parchment transition-colors hover:border-parchment hover:bg-parchment hover:text-ink focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-parchment"

  # The Pro terms in one sentence. Advertises the free trial checkout grants a
  # first-time subscriber (`Subscriptions.nutritionist_trial_length_days/0`).
  defp pro_terms(trial_days, price) when trial_days > 0,
    do:
      gettext("First %{days} days free, then %{price} a month. Cancel anytime.",
        days: trial_days,
        price: price
      )

  defp pro_terms(_trial_days, price),
    do: gettext("Pro is %{price} a month. Cancel anytime.", price: price)

  # Localized label for an evidence bucket (the core labels are English-only).
  defp bucket_label(:systematic_review), do: gettext("Systematic reviews & meta-analyses")
  defp bucket_label(:controlled_trial), do: gettext("Randomized & controlled trials")
  defp bucket_label(:cohort), do: gettext("Cohort studies")
  defp bucket_label(:case_control), do: gettext("Case-control studies")
  defp bucket_label(:cross_sectional), do: gettext("Cross-sectional & observational")
  defp bucket_label(:case_report), do: gettext("Case reports & series")
  defp bucket_label(:guideline_review), do: gettext("Guidelines & reviews")
  defp bucket_label(:preclinical_other), do: gettext("Preclinical & other")
  defp bucket_label(key), do: Mehungry.Literature.ResearchType.label(key)

  attr :class, :string, default: "h-4 w-4 text-basil-soft"

  # The checkmark used across feature lists.
  defp check_icon(assigns) do
    ~H"""
    <svg class={@class} fill="none" stroke="currentColor" viewBox="0 0 24 24" aria-hidden="true">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M5 13l4 4L19 7" />
    </svg>
    """
  end

  # Group digits into thousands with commas (e.g. 12345 → "12,345").
  defp fmt_count(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.graphemes()
    |> Enum.reverse()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end

  defp fmt_count(_), do: "0"

  # ── Profile helpers ─────────────────────────────────────────────────────────
  # Fall back to an honest "your profile" template when no public nutritionist
  # exists yet, so the page never invents a person.

  # The featured nutritionist's public page, or the directory when none exists.
  defp profile_href(%{slug: slug}, lang) when is_binary(slug) and slug != "",
    do: "/#{lang}/nutritionists/#{slug}"

  defp profile_href(_, lang), do: "/#{lang}/nutritionists"

  # The link only promises "a live profile" when it really opens one.
  defp profile_link_label(%{slug: slug}) when is_binary(slug) and slug != "",
    do: gettext("See a live profile")

  defp profile_link_label(_), do: gettext("Browse nutritionist profiles")

  defp profile_display_name(%{display_name: name}) when is_binary(name) and name != "",
    do: name

  defp profile_display_name(_), do: gettext("Your name here")

  defp profile_tagline(profile) when is_map(profile) do
    [Map.get(profile, :specialization), Map.get(profile, :city)]
    |> Enum.reject(&(is_nil(&1) or &1 == ""))
    |> case do
      [] -> gettext("Registered nutritionist")
      parts -> Enum.join(parts, " · ")
    end
  end

  defp profile_tagline(_), do: gettext("Your specialization · your city")

  defp profile_initials(%{display_name: name}) when is_binary(name) and name != "" do
    name
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take(2)
    |> Enum.map_join(&String.first/1)
    |> String.upcase()
  end

  defp profile_initials(_), do: "+"
end
