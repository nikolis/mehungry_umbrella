defmodule MehungryWeb.SelfGuidedLive do
  @moduledoc """
  The self-guided landing page (`/:locale/eat-well`): for someone changing how
  they eat on their own. It is the destination of the self-guided ads
  (`docs/growth/marketing/meta_ads_self_guided.md`) and an indexable page in its
  own right. `/welcome` is the neutral front door and `/for-nutritionists` the nutritionist page; shared blocks are in `MehungryWeb.LandingComponents`.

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

  import MehungryWeb.LandingComponents

  alias Mehungry.Subscriptions
  alias Mehungry.Subscriptions.Pricing
  alias MehungryWeb.Currency

  @impl true
  def mount(_params, session, socket) do
    currency = Currency.from_session(session)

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
       currency: currency,
       plus_price:
         Pricing.display(
           "m3hungry_plus",
           "monthly",
           currency,
           Gettext.get_locale(MehungryWeb.Gettext)
         ),
       plus_yearly_price:
         Pricing.display(
           "m3hungry_plus",
           "yearly",
           currency,
           Gettext.get_locale(MehungryWeb.Gettext)
         )
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="self-guided" phx-hook="LandingScroll" class="landing-page bg-ink text-parchment">
      <.site_nav
        current_language={@current_language}
        home_path="/welcome"
        return_path="/eat-well"
        links={nav_links(@current_language)}
        cta_label={gettext("Start free")}
        cta_href="/register"
      />
      <.hero current_language={@current_language} nutrient_count={@nutrient_count} />
      <.story id="how" aria_label={gettext("Why eating well is hard")} steps={story_steps()} />
      <.features current_language={@current_language} nutrient_count={@nutrient_count} />
      <.statement sentence={
        gettext(
          "Eating well starts with knowing what you eat. The rest is easier with a week you can see."
        )
      } />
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
        currency={@currency}
      />
      <.faq_section current_language={@current_language} items={faq_items(@free_meal_plans)} />
      <.closing />
      <.site_footer
        current_language={@current_language}
        return_path="/eat-well"
        pricing_path="/eat-well"
      />
    </div>
    """
  end

  defp nav_links(lang) do
    [
      {"#features", gettext("What you get"), :bar},
      {"#pricing", gettext("Pricing"), :bar},
      {"#faq", gettext("Questions"), :menu},
      {"/#{lang}/for-nutritionists", gettext("For nutritionists"), :bar}
    ]
  end

  # ── 1. Hero ─────────────────────────────────────────────────────────────────

  attr :current_language, :string, required: true
  attr :nutrient_count, :integer, required: true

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
          {gettext("For anyone changing how they eat")}
        </p>

        <h1
          id="hero-heading"
          class="mt-6 max-w-6xl font-display text-[2.6rem] font-medium leading-[1.02] tracking-tight text-parchment sm:text-7xl lg:text-[5.6rem]"
        >
          <span class="lp-line"><span class="lp-rise-line" style="--d: 120ms">{gettext(
            "Know what's on your plate."
          )}{" "}</span></span>
          <span class="lp-line"><span class="lp-rise-line italic text-paprika-soft" style="--d: 260ms">{gettext(
            "Then plan around it."
          )}</span></span>
        </h1>

        <div class="mt-10 grid gap-8 border-t border-ink-panel2 pt-8 lg:grid-cols-[minmax(0,1fr)_minmax(0,26rem)] lg:items-end lg:gap-16">
          <p class="lp-rise max-w-xl text-lg leading-relaxed text-parchment-dim" style="--d: 420ms">
            {hero_lead(@nutrient_count)}
          </p>
          <div class="lp-rise" style="--d: 540ms">
            <div class="flex flex-col gap-3 sm:flex-row sm:flex-wrap sm:items-center [&>a]:whitespace-nowrap">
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

  # ── 5. When you want a professional — the light section ────────────────────
  # The product exists to connect people with nutritionists; the self-guided
  # path is the on-ramp, so the page says plainly where it leads. It speaks to
  # people who already have a nutritionist and does not link to the directory:
  # this page takes ad traffic from markets where no nutritionist is listed, so
  # "find one here" would be a promise we can't keep (and the waitlist would
  # collect health topics for an introduction that can't happen).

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
              "If a doctor has asked you to change how you eat, a nutritionist can build the plan with you. If yours works on M3Hungry, they plan your week and you follow it in the same app, free."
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
                "The app keeps your calendar and shopping list in your pocket, on Android and iPhone."
              )}
            </p>
            <div class="mt-auto flex flex-wrap items-center gap-2 pt-6">
              <.google_play_badge placement="eat_well" class="h-12" />
              <.app_store_badge placement="eat_well" class="h-12" />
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
  attr :currency, :string, required: true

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
            price={Pricing.symbol(@currency) <> "0"}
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
        <div class="mt-2 flex justify-center">
          <Currency.switch current={@currency} anchor="pricing" />
        </div>
      </div>
    </section>
    """
  end

  # ── 7. Questions ────────────────────────────────────────────────────────────

  defp faq_items(free_meal_plans) do
    [
      {gettext("Is it really free?"),
       gettext(
         "Yes. Food lookups, recipes, the meal calendar and shared shopping lists are free with no time limit and no card. M3Hungry Plus only adds more AI recipe and meal-plan generations."
       )},
      {gettext("Where do the numbers come from?"),
       gettext(
         "From USDA FoodData Central, the US government's food composition database. Recipe nutrition is calculated from each ingredient's USDA values, not estimated by AI."
       )},
      if(free_meal_plans > 0,
        do:
          {gettext("Does the AI decide what I eat?"),
           gettext(
             "No. With a confirmed free account you can ask it for %{count} meal plans to try. It drafts a week from real recipes, within your diet and the foods you avoid, and you can change or remove any meal.",
             count: free_meal_plans
           )}
      ),
      {gettext("Is this medical advice?"),
       gettext(
         "No. M3Hungry shows what's in food and helps you plan. If you have a medical condition, work with your doctor or a registered dietitian or nutritionist."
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
end
