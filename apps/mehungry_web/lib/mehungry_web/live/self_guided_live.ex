defmodule MehungryWeb.SelfGuidedLive do
  @moduledoc """
  The self-guided landing page (`/:locale/eat-well`): for someone changing how
  they eat on their own. It is the destination of the self-guided ads
  (`docs/growth/marketing/meta_ads_self_guided.md`) and an indexable page in its
  own right. `/welcome` stays the nutritionist-led front door.

  Same shape and motion as `MehungryWeb.LandingLive` (the Clefer-style story →
  benefits → statement → audiences → pricing → questions → closing sequence),
  driven by the `LandingScroll` hook and `assets/css/landing.css`; the dead
  render is the complete page.

  **Every claim must be true today**, and figures come from the code that
  enforces them:

    * nutrient count — `Food.count_tracked_nutrients/0` (number dropped at 0);
    * free AI meal plans — `Subscriptions.free_trial_meal_plans/0` (a lifetime
      allowance for a *confirmed* free account, hidden at 0);
    * Plus price/limits — `UpgradeLive.Index` + `Subscriptions.monthly_limit/2`.

  Illustrations show sample data and are labelled as examples. No health
  outcomes are promised and no condition is addressed (ad-platform policy and
  YMYL): the page talks about what the product does.
  """
  use MehungryWeb, :live_view
  use MehungryWeb.Presence, :user_tracking

  import MehungryWeb.SvgComponents

  alias Mehungry.Subscriptions
  alias MehungryWeb.UpgradeLive.Index, as: Upgrade

  @plate_r 176

  @impl true
  def mount(_params, _session, socket) do
    nutrient_count =
      Mehungry.ReferenceCache.fetch(:self_guided_bundle_v1, fn ->
        Mehungry.Food.count_tracked_nutrients()
      end)

    {:ok,
     assign(socket,
       page_title: gettext("Know what's on your plate — M3Hungry"),
       page_description:
         gettext(
           "See what's in your food, nutrient by nutrient, from USDA data. Plan your week on a meal calendar that adds up your day, and share the shopping list. Free."
         ),
       nutrient_count: nutrient_count,
       free_meal_plans: Subscriptions.free_trial_meal_plans(),
       free_recipe_generations: Subscriptions.monthly_limit("free", "recipe_generation"),
       plus_recipes: Subscriptions.monthly_limit("m3hungry_plus", "recipe_generation"),
       plus_meal_plans: Subscriptions.monthly_limit("m3hungry_plus", "meal_plan"),
       plus_price: Upgrade.monthly_price(),
       plus_yearly_price: Upgrade.yearly_price()
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="self-guided" phx-hook="LandingScroll" class="landing-page bg-ink text-parchment">
      <.site_nav current_language={@current_language} />
      <.hero current_language={@current_language} nutrient_count={@nutrient_count} />
      <.story />
      <.features current_language={@current_language} nutrient_count={@nutrient_count} />
      <.statement />
      <.with_a_nutritionist current_language={@current_language} />
      <.pricing
        current_language={@current_language}
        nutrient_count={@nutrient_count}
        free_meal_plans={@free_meal_plans}
        free_recipe_generations={@free_recipe_generations}
        plus_recipes={@plus_recipes}
        plus_meal_plans={@plus_meal_plans}
        plus_price={@plus_price}
        plus_yearly_price={@plus_yearly_price}
      />
      <.faq current_language={@current_language} free_meal_plans={@free_meal_plans} />
      <.closing />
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
        <a
          href={"/#{@current_language}/eat-well"}
          class="contents"
          style="--logo-text-color: #F4EEDD; --logo-tagline-color: #A9A08C;"
          aria-label="M3Hungry"
        >
          <.get_logo id="eat-well-nav" class="h-9 w-[171px] shrink-0 sm:h-11 sm:w-[209px]" />
        </a>

        <div class="hidden items-center gap-6 whitespace-nowrap text-sm lg:flex">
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
            href="/register"
            class="hidden whitespace-nowrap rounded-md border border-paprika/40 px-4 py-2 text-sm font-semibold text-paprika-soft transition-colors hover:border-paprika hover:text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika sm:block"
          >
            {gettext("Start free")}
          </a>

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
                href="/register"
                class="mt-1 flex min-h-[44px] items-center justify-center rounded-lg bg-paprika px-3 text-sm font-bold text-ink sm:hidden"
              >
                {gettext("Start free")}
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

  defp nav_links(lang) do
    [
      {"#features", gettext("What you get"), :bar},
      {"#pricing", gettext("Pricing"), :bar},
      {"#faq", gettext("Questions"), :menu},
      {"/#{lang}/welcome", gettext("For nutritionists"), :bar}
    ]
  end

  defp nav_link_class,
    do:
      "text-parchment-dim transition-colors hover:text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"

  defp footer_link_class,
    do:
      "inline-flex min-h-[44px] items-center transition-colors hover:text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika"

  attr :current_language, :string, required: true
  attr :class, :string, default: "flex"

  defp language_switch(assigns) do
    ~H"""
    <div class={[@class, "items-center gap-1 text-sm"]} role="group" aria-label={gettext("Language")}>
      <a
        :for={{code, label} <- [{"en", "EN"}, {"el", "ΕΛ"}]}
        href={"/users/language/#{code}?return_to=/#{@current_language}/eat-well"}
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

  attr :current_language, :string, required: true
  attr :nutrient_count, :integer, required: true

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
          {gettext("For anyone changing how they eat")}
        </p>

        <h1
          id="hero-heading"
          class="mt-6 max-w-6xl font-display text-[2.6rem] font-medium leading-[1.02] tracking-tight text-parchment sm:text-7xl lg:text-[5.6rem]"
        >
          <span class="lp-line"><span class="lp-rise-line" style="--d: 120ms">{gettext(
            "Know what's on your plate."
          )}</span></span>
          <span class="lp-line"><span class="lp-rise-line italic text-paprika-soft" style="--d: 260ms">{gettext(
            "Then plan around it."
          )}</span></span>
        </h1>

        <div class="mt-10 grid gap-8 border-t border-ink-panel2 pt-8 lg:grid-cols-[1fr_auto] lg:items-end lg:gap-16">
          <p class="lp-rise max-w-xl text-lg leading-relaxed text-parchment-dim" style="--d: 420ms">
            {hero_lead(@nutrient_count)}
          </p>
          <div class="lp-rise" style="--d: 540ms">
            <div class="flex flex-col gap-3 sm:flex-row sm:items-center">
              <a href="/register" class={primary_button_class()}>
                {gettext("Create a free account")}
              </a>
              <a href={"/#{@current_language}/foods"} class={secondary_button_class()}>
                {gettext("Explore foods")}
              </a>
            </div>
            <p class="mt-4 text-sm text-parchment-dim">
              {gettext("Free. No credit card.")}
            </p>
          </div>
        </div>
      </div>
    </section>
    """
  end

  defp hero_lead(count) when count > 0,
    do:
      gettext(
        "Every food and recipe broken down to %{count} nutrients from USDA data. A meal calendar that adds up your day, and a shopping list your household can share.",
        count: count
      )

  defp hero_lead(_),
    do:
      gettext(
        "Every food and recipe broken down nutrient by nutrient from USDA data. A meal calendar that adds up your day, and a shopping list your household can share."
      )

  # ── 2. Story — the plate ring draws as you scroll ───────────────────────────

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
      id="how"
      class="lp-story relative scroll-mt-20 border-t border-ink-panel2"
      data-track="pin"
      data-steps={@count}
      aria-label={gettext("Why eating well is hard")}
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
            class={[
              "lp-checkpoint flex flex-col justify-center py-16",
              if(i == 0, do: "min-h-[40svh] lg:min-h-[60svh]", else: "min-h-[60svh]")
            ]}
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
      {gettext("You decide to eat better."),
       gettext(
         "For your health, for a goal, or because someone asked you to. It starts with the next meal."
       )},
      {gettext("Then come the questions."),
       gettext("How much protein is in this? Is that a lot of salt? Is this better than that?")},
      {gettext("Most answers are guesses."),
       gettext("A number from a forum, a photo, a half-read label. Rarely the same twice.")},
      {gettext("Monday's plan is gone by Thursday."),
       gettext("Without a week you can see, good intentions run out before the shopping does.")},
      {gettext("This is where M3Hungry comes in."),
       gettext("Real nutrition data, a week you can plan, and a list for the shop. In one place.")}
    ]
  end

  defp plate_ticks(count) do
    for i <- 0..(count - 1) do
      angle = -:math.pi() / 2 + 2 * :math.pi() * i / count

      {Float.round(200 + @plate_r * :math.cos(angle), 2),
       Float.round(200 + @plate_r * :math.sin(angle), 2), i}
    end
  end

  # ── 3. What you get — four benefits, pinned on desktop ──────────────────────

  attr :current_language, :string, required: true
  attr :nutrient_count, :integer, required: true

  defp features(assigns) do
    ~H"""
    <section
      id="features"
      class="scroll-mt-20 bg-ink-panel pt-24 sm:pt-32"
      aria-labelledby="features-heading"
    >
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <div class="max-w-3xl" data-reveal>
          <p class="lp-eyebrow text-basil">
            <span class="lp-rule" aria-hidden="true"></span>{gettext("What you get")}
          </p>
          <h2
            id="features-heading"
            class="mt-4 font-display text-4xl font-medium leading-[1.05] tracking-tight text-parchment sm:text-6xl"
          >
            {gettext("Know what you eat.")}
            <span class="block italic text-paprika-soft">{gettext("Plan what comes next.")}</span>
          </h2>
        </div>
      </div>

      <div class="lp-benefits" data-track="pin" data-steps="4" style="--steps: 4">
        <div class="lp-benefits-stage">
          <div class="mx-auto w-full max-w-6xl px-4 sm:px-6">
            <div class="lp-benefits-meta" aria-hidden="true">
              <span class="text-xs font-semibold uppercase tracking-widest text-parchment-dim">
                {gettext("Free")}
              </span>
              <span class="flex flex-1 gap-1.5">
                <span :for={i <- 0..3} class="lp-seg" data-step={i}></span>
              </span>
            </div>

            <div class="lp-slides">
              <.benefit_slide
                step={0}
                eyebrow={gettext("Foods")}
                title={gettext("What's really in it.")}
              >
                <:visual>
                  <.example_frame><.food_card /></.example_frame>
                </:visual>
                <p>{foods_copy(@nutrient_count)}</p>
                <.arrow_link href={"/#{@current_language}/foods"}>{gettext("Explore foods")}</.arrow_link>
              </.benefit_slide>

              <.benefit_slide
                step={1}
                eyebrow={gettext("Recipes")}
                title={gettext("The maths, done.")}
                title_accent={gettext("Per serving.")}
              >
                <:visual>
                  <.example_frame><.recipe_card /></.example_frame>
                </:visual>
                <p>
                  {gettext(
                    "Every recipe's nutrition is calculated from its ingredients' USDA values and shown per serving, not estimated. Browse community recipes, search by the nutrient you're after, or add your own."
                  )}
                </p>
                <.arrow_link href={"/#{@current_language}/browse"}>{gettext("Browse recipes")}</.arrow_link>
              </.benefit_slide>

              <.benefit_slide
                step={2}
                eyebrow={gettext("Meal calendar")}
                title={gettext("A week you can see.")}
              >
                <:visual>
                  <.example_frame><.day_card /></.example_frame>
                </:visual>
                <p>
                  {gettext(
                    "Put recipes and foods on the days you'll eat them. Each day adds itself up: energy against your own daily target, plus protein, carbohydrate and fat. Plan for a diet you follow, and flag the foods you avoid."
                  )}
                </p>
              </.benefit_slide>

              <.benefit_slide
                step={3}
                eyebrow={gettext("Shopping list")}
                title={gettext("One list for the shop.")}
                title_accent={gettext("Shared with home.")}
              >
                <:visual>
                  <.example_frame><.basket_card /></.example_frame>
                </:visual>
                <p>
                  {gettext(
                    "Turn the week into a shopping list, then invite the people you live with. Everyone can add and tick items off, and changes show up for all of you straight away."
                  )}
                </p>
              </.benefit_slide>
            </div>
          </div>
        </div>
      </div>
      <div class="pb-24 sm:pb-32"></div>
    </section>
    """
  end

  defp foods_copy(count) when count > 0,
    do:
      gettext(
        "Look up a food and see what 100 g holds, nutrient by nutrient, from USDA FoodData Central: %{count} nutrients, not just calories.",
        count: count
      )

  defp foods_copy(_),
    do:
      gettext(
        "Look up a food and see what 100 g holds, nutrient by nutrient, from USDA FoodData Central: vitamins and minerals, not just calories."
      )

  attr :step, :integer, required: true
  attr :eyebrow, :string, required: true
  attr :title, :string, required: true
  attr :title_accent, :string, default: nil
  slot :visual, required: true
  slot :inner_block, required: true

  defp benefit_slide(assigns) do
    ~H"""
    <article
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

  attr :href, :string, required: true
  slot :inner_block, required: true

  defp arrow_link(assigns) do
    ~H"""
    <a
      href={@href}
      class="lp-arrow-link mt-3 inline-flex min-h-[44px] items-center gap-2 text-sm font-semibold text-paprika-soft focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"
    >
      {render_slot(@inner_block)}<span aria-hidden="true" class="lp-arrow">→</span>
    </a>
    """
  end

  slot :inner_block, required: true

  defp example_frame(assigns) do
    ~H"""
    <figure>
      <div
        class="rounded-2xl border border-ink-panel2 bg-ink p-5 shadow-2xl shadow-black/40 sm:p-6"
        aria-hidden="true"
      >
        {render_slot(@inner_block)}
      </div>
      <figcaption class="mt-3 text-xs text-parchment-dim/70">{gettext("Example.")}</figcaption>
    </figure>
    """
  end

  # ── Illustrations (sample data, captioned "Example.") ──────────────────────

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
        <dt class="text-parchment-dim">{name}</dt>
        <dd class="mt-1 h-1.5 rounded-full bg-ink-panel2">
          <span class="lp-bar block h-full rounded-full bg-basil" style={"--w: #{width}%"}></span>
        </dd>
      </div>
    </dl>
    """
  end

  defp recipe_card(assigns) do
    ~H"""
    <div class="flex items-baseline justify-between gap-3">
      <p class="font-display text-lg text-parchment">{gettext("Lentil soup with lemon")}</p>
      <span class="shrink-0 text-xs text-parchment-dim">{gettext("per serving")}</span>
    </div>
    <dl class="mt-5 grid grid-cols-4 gap-2 text-center">
      <div :for={
        {label, value} <- [
          {gettext("Energy"), "320 kcal"},
          {gettext("Protein"), "18 g"},
          {gettext("Carbs"), "44 g"},
          {gettext("Fat"), "7 g"}
        ]
      }>
        <dd class="font-display text-lg text-parchment [font-variant-numeric:tabular-nums]">
          {value}
        </dd>
        <dt class="text-[11px] text-parchment-dim">{label}</dt>
      </div>
    </dl>
    <ul class="mt-5 space-y-1.5 border-t border-ink-panel2 pt-4 text-xs text-parchment-dim">
      <li :for={
        line <- [
          gettext("200 g green lentils"),
          gettext("1 onion, 2 carrots"),
          gettext("1 lemon, olive oil")
        ]
      }>
        {line}
      </li>
    </ul>
    """
  end

  defp day_card(assigns) do
    ~H"""
    <div class="flex items-center justify-between text-xs">
      <span class="font-semibold text-parchment">{gettext("Wednesday")}</span>
      <span class="text-parchment-dim [font-variant-numeric:tabular-nums]">1,640 / 1,800 kcal</span>
    </div>
    <div class="mt-2 h-1.5 rounded-full bg-ink-panel2">
      <span class="lp-bar block h-full rounded-full bg-paprika" style="--w: 91%"></span>
    </div>
    <ul class="mt-4 space-y-2 text-sm">
      <li
        :for={
          {slot, meal} <- [
            {gettext("Breakfast"), gettext("Greek yoghurt, walnuts, orange")},
            {gettext("Lunch"), gettext("Lentil soup with lemon")},
            {gettext("Snack"), gettext("Almonds and a pear")},
            {gettext("Dinner"), gettext("Baked salmon, greens")}
          ]
        }
        class="flex items-center gap-3 rounded-lg bg-ink-panel px-3 py-2"
      >
        <span class="w-[5.5rem] shrink-0 truncate text-xs text-parchment-dim">{slot}</span>
        <span class="truncate text-parchment">{meal}</span>
      </li>
    </ul>
    """
  end

  defp basket_card(assigns) do
    ~H"""
    <div class="flex items-center justify-between text-xs">
      <span class="font-semibold text-parchment">{gettext("This week")}</span>
      <span class="flex -space-x-2">
        <span
          :for={{initials, tone} <- [{"M", "bg-basil text-ink"}, {"A", "bg-paprika text-ink"}]}
          class={[
            "grid h-7 w-7 place-items-center rounded-full text-[11px] font-bold ring-2 ring-ink",
            tone
          ]}
        >
          {initials}
        </span>
      </span>
    </div>
    <ul class="mt-4 space-y-2 text-sm">
      <li
        :for={
          {item, done} <- [
            {gettext("Green lentils, 500 g"), true},
            {gettext("Lemons, 3"), true},
            {gettext("Salmon fillets, 2"), false},
            {gettext("Greek yoghurt, 1 kg"), false}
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
        <span class={[
          "truncate",
          if(done, do: "text-parchment-dim line-through", else: "text-parchment")
        ]}>
          {item}
        </span>
      </li>
    </ul>
    """
  end

  # ── 4. Statement — the words light up as you scroll ─────────────────────────

  defp statement(assigns) do
    words =
      gettext(
        "Eating well starts with knowing what you eat. The rest is easier with a week you can see."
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

  # ── 5. When you want a professional — the light section ────────────────────
  # The product exists to connect people with nutritionists; the self-guided
  # path is the on-ramp, so the page says plainly where it leads.

  attr :current_language, :string, required: true

  defp with_a_nutritionist(assigns) do
    ~H"""
    <section
      id="nutritionist"
      class="scroll-mt-20 bg-parchment py-24 text-ink sm:py-32"
      aria-labelledby="pro-heading"
    >
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <header class="grid gap-6 lg:grid-cols-[1.4fr_1fr] lg:items-end lg:gap-16">
          <div data-reveal>
            <p class="lp-eyebrow text-[#2E8C7B]">
              <span class="lp-rule" aria-hidden="true"></span>{gettext("When you want a professional")}
            </p>
            <h2
              id="pro-heading"
              class="mt-4 font-display text-4xl font-medium leading-[1.05] tracking-tight sm:text-6xl"
            >
              {gettext("Some changes are easier with help.")}
            </h2>
          </div>
          <p class="max-w-md text-ink/70" data-reveal style="--d: 120ms">
            {gettext(
              "If a doctor has asked you to change how you eat, a nutritionist can build the plan with you. On M3Hungry they plan your week, and you follow it in the same app, free."
            )}
          </p>
        </header>

        <div class="mt-14 grid grid-cols-1 gap-6 md:grid-cols-2 lg:mt-20">
          <div
            class="flex flex-col rounded-[1.75rem] border border-ink/10 bg-white/40 p-6 sm:p-8"
            data-reveal
          >
            <p class="text-xs font-semibold uppercase tracking-widest text-ink/50">
              {gettext("Free")}
            </p>
            <h3 class="mt-2 font-display text-3xl font-medium tracking-tight text-ink">
              {gettext("Your nutritionist's plan, in your pocket.")}
            </h3>
            <ul class="mt-5 space-y-2.5 border-t border-ink/10 pt-5 text-sm text-ink/80">
              <li
                :for={
                  point <- [
                    gettext("Follow the week your nutritionist planned"),
                    gettext("Log meals and track your measurements"),
                    gettext("Keep your own recipes and shopping list")
                  ]
                }
                class="flex items-start gap-2.5"
              >
                <.check_icon class="mt-0.5 h-4 w-4 shrink-0 text-[#2E8C7B]" />
                {point}
              </li>
            </ul>
            <a
              href={"/#{@current_language}/nutritionists"}
              class="lp-arrow-link mt-auto inline-flex items-center gap-2 pt-6 font-semibold text-ink focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"
            >
              {gettext("Find a nutritionist")}<span aria-hidden="true" class="lp-arrow">→</span>
            </a>
          </div>

          <div
            class="flex flex-col rounded-[1.75rem] bg-ink p-6 text-parchment sm:p-8"
            data-reveal
            style="--d: 120ms"
          >
            <p class="text-xs font-semibold uppercase tracking-widest text-parchment-dim">
              {gettext("On your phone")}
            </p>
            <h3 class="mt-2 font-display text-3xl font-medium tracking-tight text-parchment">
              {gettext("Take the week with you.")}
            </h3>
            <p class="mt-4 text-parchment-dim">
              {gettext(
                "The Android app keeps your calendar and shopping list in your pocket. On iPhone, use the website: it works in any browser."
              )}
            </p>
            <div class="mt-auto pt-6">
              <.google_play_badge placement="eat_well" class="h-12" />
            </div>
          </div>
        </div>
      </div>
    </section>
    """
  end

  # ── 6. Pricing ──────────────────────────────────────────────────────────────

  attr :current_language, :string, required: true
  attr :nutrient_count, :integer, required: true
  attr :free_meal_plans, :integer, required: true
  attr :free_recipe_generations, :integer, required: true
  attr :plus_recipes, :integer, required: true
  attr :plus_meal_plans, :integer, required: true
  attr :plus_price, :string, required: true
  attr :plus_yearly_price, :string, required: true

  defp pricing(assigns) do
    ~H"""
    <section id="pricing" class="scroll-mt-20 py-24 sm:py-32" aria-labelledby="pricing-heading">
      <div class="mx-auto max-w-4xl px-4 sm:px-6">
        <div class="mb-14 text-center" data-reveal>
          <p class="lp-eyebrow justify-center text-basil">
            <span class="lp-rule" aria-hidden="true"></span>{gettext("Pricing")}
          </p>
          <h2
            id="pricing-heading"
            class="mt-4 font-display text-4xl font-medium tracking-tight text-parchment sm:text-6xl"
          >
            {gettext("Free to start.")}
            <span class="italic text-paprika-soft">{gettext("Free to stay.")}</span>
          </h2>
          <p class="mx-auto mt-4 max-w-md text-parchment-dim">
            {gettext("Upgrade only if you want the AI to plan and cook up more for you.")}
          </p>
        </div>

        <div class="grid grid-cols-1 items-stretch gap-6 md:grid-cols-2">
          <.plan_card
            name={gettext("Free")}
            audience={gettext("Everything on this page")}
            price="€0"
            note={gettext("No credit card required")}
            featured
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
              gettext("%{count} AI recipe generations / month", count: @plus_recipes),
              gettext("%{count} AI meal plans / month", count: @plus_meal_plans)
            ]}
            cta_label={gettext("Get M3Hungry Plus")}
            cta_href={"/#{@current_language}/upgrade"}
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

  defp plan_card(assigns) do
    ~H"""
    <div
      class={[
        "flex h-full flex-col rounded-[1.75rem] p-6 sm:p-7",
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
        <span class="font-display text-5xl text-parchment [font-variant-numeric:tabular-nums]">{@price}</span>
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

  # The free tier, as the code grants it. AI allowances appear only when > 0;
  # the meal-plan one is a lifetime allowance for a confirmed account.
  defp free_features(nutrient_count, free_meal_plans, free_recipe_generations) do
    [
      if(nutrient_count > 0,
        do: gettext("Nutrition tracking across %{count} nutrients", count: nutrient_count),
        else: gettext("Full nutrition tracking")
      ),
      gettext("Meal calendar planning"),
      gettext("Browse and share community recipes"),
      gettext("Unlimited manual recipe creation"),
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

  # ── 7. Questions ────────────────────────────────────────────────────────────

  attr :current_language, :string, required: true
  attr :free_meal_plans, :integer, required: true

  defp faq(assigns) do
    assigns =
      assign(assigns,
        items:
          [
            {gettext("Is it really free?"),
             gettext(
               "Yes. Food lookups, recipes, the meal calendar and shared shopping lists are free with no time limit and no card. M3Hungry Plus only adds more AI recipe and meal-plan generations."
             )},
            {gettext("Where do the numbers come from?"),
             gettext(
               "From USDA FoodData Central, the US government's food composition database. Recipe nutrition is calculated from each ingredient's USDA values, not estimated by AI."
             )},
            if(assigns.free_meal_plans > 0,
              do:
                {gettext("Does the AI decide what I eat?"),
                 gettext(
                   "No. With a confirmed free account you can ask it for %{count} meal plans to try. It drafts a week from real recipes, within your diet and the foods you avoid, and you can change or remove any meal.",
                   count: assigns.free_meal_plans
                 )}
            ),
            {gettext("Is this medical advice?"),
             gettext(
               "No. M3Hungry shows what's in food and helps you plan. If you have a medical condition, work with your doctor or a nutritionist; you can find one on M3Hungry."
             )},
            {gettext("Is there an app?"),
             gettext(
               "Yes, on Android (Google Play). On iPhone and computers, use the website in any browser: it's the same account."
             )},
            {gettext("What happens to my data?"),
             gettext(
               "It's used to run the service for you. We don't sell your personal data. You can delete your account and its data at any time."
             )}
          ]
          |> Enum.reject(&is_nil/1)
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

  defp closing(assigns) do
    ~H"""
    <section class="py-24 sm:py-32" aria-labelledby="cta-heading">
      <div class="mx-auto max-w-3xl px-4 text-center sm:px-6" data-reveal>
        <h2
          id="cta-heading"
          class="font-display text-4xl font-medium tracking-tight text-parchment sm:text-6xl"
        >
          {gettext("Start with one meal.")}
        </h2>
        <p class="mt-5 text-parchment-dim">
          {gettext("Create a free account, look up what you're eating today, and plan tomorrow.")}
        </p>
        <a href="/register" class={["mt-9 inline-block", primary_button_class()]}>
          {gettext("Create a free account")}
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
            <span class="contents" style="--logo-text-color: #F4EEDD; --logo-tagline-color: #A9A08C;">
              <.get_logo id="eat-well-footer-logo" class="mb-1 h-8 w-[152px]" />
            </span>
            <p class="text-xs text-parchment-dim">{gettext("Know what's on your plate.")}</p>
          </div>
          <nav
            class="flex flex-wrap justify-center gap-x-6 gap-y-0 text-sm text-parchment-dim"
            aria-label={gettext("Footer navigation")}
          >
            <a href={"/#{@current_language}/browse"} class={footer_link_class()}>{gettext("Browse")}</a>
            <a href={"/#{@current_language}/foods"} class={footer_link_class()}>{gettext("Foods")}</a>
            <a href={"/#{@current_language}/nutritionists"} class={footer_link_class()}>
              {gettext("Nutritionists")}
            </a>
            <a href={"/#{@current_language}/welcome"} class={footer_link_class()}>
              {gettext("For nutritionists")}
            </a>
            <a href={"/#{@current_language}/about"} class={footer_link_class()}>{gettext("About")}</a>
            <a href={"/#{@current_language}/methodology"} class={footer_link_class()}>
              {gettext("How our data works")}
            </a>
            <a href="/privacy_policy" class={footer_link_class()}>{gettext("Privacy")}</a>
            <a href="/terms" class={footer_link_class()}>{gettext("Terms")}</a>
            <a href="/cookies" class={footer_link_class()}>{gettext("Cookies")}</a>
            <a href="/legal" class={footer_link_class()}>{gettext("Legal Notice")}</a>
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

  attr :class, :string, default: "h-4 w-4 text-basil-soft"

  defp check_icon(assigns) do
    ~H"""
    <svg class={@class} fill="none" stroke="currentColor" viewBox="0 0 24 24" aria-hidden="true">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M5 13l4 4L19 7" />
    </svg>
    """
  end
end
