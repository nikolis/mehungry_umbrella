defmodule MehungryWeb.ForNutritionistsLive do
  @moduledoc """
  The nutritionist page (`/:locale/for-nutritionists`): what Pro does for a
  practice. Destination of the Google Search ads
  (`docs/growth/marketing/google_ads_nutritionists.md`), of the "grow your
  practice" links across the app, and of the front door's nutritionist card.
  `/welcome` (`MehungryWeb.LandingLive`) is the neutral front door; the
  self-guided page is `/eat-well` (`MehungryWeb.SelfGuidedLive`).

  Sections: hero → the practice (a slider of four benefits, pinned on desktop:
  literature, client records, AI drafts, the public page) → two real screens
  of the workspace (fictional clients) → the feature list (six groups of short
  lines, each heading linking to its fact on `/features`) → statement → pricing
  (Pro, and Free for clients) → your clients' data (how health data is handled,
  and who runs the product) → questions → closing. Shared building blocks are
  in `MehungryWeb.LandingComponents`.

  **Every claim on this page must be true today.** Numbers and offers are read
  from the code that enforces them, never typed in:

    * plan allowances come from `Mehungry.Subscriptions`;
    * prices come from `MehungryWeb.UpgradeLive.Index`;
    * the Pro free trial length comes from
      `Subscriptions.nutritionist_trial_length_days/0` (the same figure checkout
      grants a first-time subscriber) and is not advertised at 0;
    * research proof numbers come from the mined facts and are hidden at 0;
    * feature rows come from `MehungryWeb.ProductFacts.practice_features/1`
      (payments and Google Calendar rows follow their switches there).

  The page sells the **public profile page** (the nutritionist's own, indexable,
  shareable, with booking), not client discovery: while the directory is empty
  or thin it makes no "clients find you" claim and carries no link of its own to
  `/nutritionists` (the shared footer keeps one). The slide links to a live
  profile only when one is public.

  The AI copy says what the code does: a client meal-plan draft is stored for
  the nutritionist's review and reaches the client's calendar only when they
  approve it (`NutritionistAgentWorker` → `Professionals.PlanDrafts`).

  Every "Start your practice" button goes to `/register?plan=pro`, which
  remembers the intent so the new nutritionist lands on the Pro plan of the
  upgrade page after signing in (`UserRegistrationController.remember_plan/2`).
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

    %{
      featured_professional: featured_professional,
      research_condition_count: research_condition_count,
      research_paper_count: research_paper_count
    } = page_data()

    {:ok,
     assign(socket,
       page_title: gettext("M3Hungry — Practice Software for Dietitians & Nutritionists"),
       page_description:
         gettext(
           "Practice software for dietitians and nutritionists: client records, booking, a public profile page of your own, graded PubMed evidence and AI meal-plan drafts you approve."
         ),
       featured_professional: featured_professional,
       research_condition_count: research_condition_count,
       research_paper_count: research_paper_count,
       # The real evidence-grading scheme the research search applies (pure, no
       # DB). The "Unclassified" pile is a filing bucket, not a rung.
       research_buckets:
         Enum.reject(Mehungry.Literature.ResearchType.buckets(), fn {key, _, _} ->
           key == :unknown
         end),
       # Not in the cached bundle: the groups follow the payments and calendar
       # switches (`MehungryWeb.ProductFacts`).
       practice_features:
         MehungryWeb.ProductFacts.practice_features(Gettext.get_locale(MehungryWeb.Gettext)),
       pro_trial_days: Subscriptions.nutritionist_trial_length_days(),
       pro_limits: %{
         recipes: Subscriptions.monthly_limit("pro", "recipe_generation"),
         meal_plans: Subscriptions.monthly_limit("pro", "meal_plan"),
         client_drafts: Subscriptions.monthly_limit("pro", "nutritionist_meal_plan")
       },
       # Shown in the visitor's currency (`MehungryWeb.Currency`); `/upgrade`
       # and checkout use the same one.
       currency: currency,
       pro_price:
         Pricing.display("pro", "monthly", currency, Gettext.get_locale(MehungryWeb.Gettext)),
       pro_yearly_price:
         Pricing.display("pro", "yearly", currency, Gettext.get_locale(MehungryWeb.Gettext))
     )}
  end

  # Identical for every anonymous visitor, so cached (TTL-bounded via
  # Mehungry.ReferenceCache). Kept synchronous so the content stays in the
  # crawler-indexed dead render.
  defp page_data do
    Mehungry.ReferenceCache.fetch(:for_nutritionists_bundle_v1, fn ->
      %{
        featured_professional: List.first(Mehungry.Professionals.list_public_professionals()),
        research_condition_count: Mehungry.FactMining.count_conditions_with_mined_facts(),
        research_paper_count: Mehungry.FactMining.count_publications_with_condition_facts()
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
        return_path="/for-nutritionists"
        links={nav_links(@current_language)}
        cta_label={gettext("Start your practice")}
        cta_href="/register?plan=pro"
      />
      <.hero pro_trial_days={@pro_trial_days} pro_price={@pro_price} />
      <.practice
        current_language={@current_language}
        featured_professional={@featured_professional}
        research_buckets={@research_buckets}
        research_condition_count={@research_condition_count}
        research_paper_count={@research_paper_count}
        pro_limits={@pro_limits}
      />
      <.screens />
      <.feature_list groups={@practice_features} current_language={@current_language} />
      <.statement sentence={
        gettext(
          "Nutrition is a relationship between two people. Good software makes it easier, then gets out of the way."
        )
      } />
      <.pricing
        current_language={@current_language}
        pro_trial_days={@pro_trial_days}
        pro_limits={@pro_limits}
        pro_price={@pro_price}
        pro_yearly_price={@pro_yearly_price}
        currency={@currency}
      />
      <.client_data current_language={@current_language} />
      <.faq_section
        current_language={@current_language}
        items={faq_items(@pro_trial_days, @pro_price)}
      />
      <.closing pro_trial_days={@pro_trial_days} pro_price={@pro_price} />
      <.site_footer current_language={@current_language} return_path="/for-nutritionists" />
    </div>
    """
  end

  defp nav_links(_lang) do
    [
      {"#practice", gettext("What you get"), :bar},
      {"#features", gettext("Features"), :menu},
      {"#pricing", gettext("Pricing"), :bar},
      {"#faq", gettext("Questions"), :menu}
    ]
  end

  # ── Hero ────────────────────────────────────────────────────────────────────

  attr(:pro_trial_days, :integer, required: true)
  attr(:pro_price, :string, required: true)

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
          {gettext("Practice software for dietitians and nutritionists")}
        </p>

        <h1
          id="hero-heading"
          class="mt-6 max-w-6xl font-display text-[2.6rem] font-medium leading-[1.02] tracking-tight text-parchment sm:text-7xl lg:text-[5.6rem]"
        >
          <span class="lp-line"><span class="lp-rise-line" style="--d: 120ms">{gettext(
            "Grow your practice."
          )}{" "}</span></span>
          <span class="lp-line"><span class="lp-rise-line italic text-paprika-soft" style="--d: 260ms">{gettext(
            "Keep it yours."
          )}</span></span>
        </h1>

        <div class="mt-10 grid gap-8 border-t border-ink-panel2 pt-8 lg:grid-cols-[minmax(0,1fr)_minmax(0,26rem)] lg:items-end lg:gap-16">
          <p class="lp-rise max-w-xl text-lg leading-relaxed text-parchment-dim" style="--d: 420ms">
            {gettext(
              "A public profile page of your own, a file for every client, graded PubMed evidence by condition, and AI meal-plan drafts that wait for your approval. Your whole practice, in one place."
            )}
          </p>
          <div class="lp-rise" style="--d: 540ms">
            <div class="flex flex-col gap-3 sm:flex-row sm:flex-wrap sm:items-center [&>a]:whitespace-nowrap">
              <a href="/register?plan=pro" class={primary_button_class()}>
                {gettext("Start your practice")}
              </a>
              <a href="#practice" class={secondary_button_class()}>
                {gettext("See what's in Pro")}
              </a>
            </div>
            <p class="mt-4 text-sm text-parchment-dim">{pro_terms(@pro_trial_days, @pro_price)}</p>
          </div>
        </div>
      </div>
    </section>
    """
  end

  # ── The practice — four benefits, pinned on desktop ─────────────────────────

  attr(:current_language, :string, required: true)
  attr(:featured_professional, :any, required: true)
  attr(:research_buckets, :list, required: true)
  attr(:research_condition_count, :integer, required: true)
  attr(:research_paper_count, :integer, required: true)
  attr(:pro_limits, :map, required: true)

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
                    "Describe the goal, a cuisine, a constraint. The AI drafts a week from recipes whose nutrition is calculated from USDA data, within the client's diet, leaving out the foods on their avoid list by name. That is a filter, not an allergen check: you read every meal before you approve. Nothing reaches your client until you approve it, and you can change any meal afterwards."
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
                eyebrow={gettext("Your public page")}
                title={gettext("Your own public page.")}
                title_accent={gettext("Clients book from it.")}
              >
                <:visual>
                  <.booking_card featured_professional={@featured_professional} />
                </:visual>
                <p>
                  {gettext(
                    "A public profile page of your own that search engines can index and you can share anywhere. Set your weekly hours; clients request a slot, you accept, and a calendar invite goes out. Optional two-way Google Calendar sync."
                  )}
                </p>
                <a
                  :if={live_profile?(@featured_professional)}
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

  # ── Real screens ────────────────────────────────────────────────────────────
  #
  # Two captures of the nutritionist workspace itself, so a visitor sees the
  # product before paying. Taken from a local demo practice whose clients are
  # invented (`priv/static/images/landing/pro-*.webp`); the caption says so.
  # Re-capture them when those screens change — see docs/growth/seo.md.

  defp screens(assigns) do
    ~H"""
    <section id="screens" class="bg-ink-panel pb-24 sm:pb-32" aria-labelledby="screens-heading">
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <h2
          id="screens-heading"
          class="max-w-3xl font-display text-3xl font-medium tracking-tight text-parchment sm:text-4xl"
          data-reveal
        >
          {gettext("What you'll actually work in.")}
        </h2>
        <div class="mt-10 grid gap-8 lg:grid-cols-2" data-reveal>
          <figure>
            <img
              src={~p"/images/landing/pro-client-file.webp"}
              width="1400"
              height="1664"
              loading="lazy"
              decoding="async"
              alt={
                gettext(
                  "A client's file in M3Hungry: goal, BMI with its WHO class, energy needs, last visit, next steps and a weight chart over eight visits."
                )
              }
              class="h-auto w-full rounded-2xl border border-ink-panel2 shadow-2xl shadow-black/40"
            />
            <figcaption class="mt-3 text-sm text-parchment-dim">
              {gettext("The client file: the numbers, the next steps, and progress over time.")}
            </figcaption>
          </figure>
          <figure>
            <img
              src={~p"/images/landing/pro-appointments.webp"}
              width="1400"
              height="1248"
              loading="lazy"
              decoding="async"
              alt={
                gettext(
                  "The appointments calendar in M3Hungry: a booking request waiting for an answer, the month, and the week's accepted appointments."
                )
              }
              class="h-auto w-full rounded-2xl border border-ink-panel2 shadow-2xl shadow-black/40"
            />
            <figcaption class="mt-3 text-sm text-parchment-dim">
              {gettext("Appointments: requests to answer, and the week at a glance.")}
            </figcaption>
          </figure>
        </div>
        <p class="mt-6 text-xs text-parchment-dim/70" data-reveal>
          {gettext("Screens from the product. The clients shown are fictional.")}
        </p>
      </div>
    </section>
    """
  end

  # ── Feature list ────────────────────────────────────────────────────────────
  #
  # The product, feature by feature (outside-review worklist A-3). The rows are
  # `MehungryWeb.ProductFacts.practice_features/1`: each group restates one fact
  # of `/features` and its heading links to that fact. `data-reveal` sits on the
  # header and on each group, never on the grid: on a phone the one-column grid
  # is taller than the screen and would not reach the observer's threshold.

  attr(:groups, :list, required: true)
  attr(:current_language, :string, required: true)

  defp feature_list(assigns) do
    ~H"""
    <section
      id="features"
      class="scroll-mt-20 border-t border-ink-panel2 py-24 sm:py-32"
      aria-labelledby="features-heading"
    >
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <div class="max-w-3xl" data-reveal>
          <p class="lp-eyebrow text-basil">
            <span class="lp-rule" aria-hidden="true"></span>{gettext("Features")}
          </p>
          <h2
            id="features-heading"
            class="mt-4 font-display text-4xl font-medium tracking-tight text-parchment sm:text-5xl"
          >
            {gettext("What is in M3Hungry today.")}
          </h2>
          <p class="mt-5 text-parchment-dim">
            {gettext(
              "Each line describes the product as it works today. The headings open the full description."
            )}
          </p>
        </div>

        <div class="mt-12 grid gap-x-12 gap-y-12 sm:grid-cols-2 lg:grid-cols-3">
          <div
            :for={{g, i} <- Enum.with_index(@groups)}
            id={"features-" <> g.id}
            data-reveal
            style={"--d: #{rem(i, 3) * 80}ms"}
          >
            <h3 class="font-display text-xl font-medium text-parchment">
              <a
                href={"/#{@current_language}/features##{g.fact}"}
                class="underline-offset-4 hover:underline focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"
              >{g.title}</a>
            </h3>
            <ul class="mt-4 space-y-3 text-sm leading-relaxed text-parchment-dim">
              <li :for={p <- g.points} class="flex items-start gap-2.5">
                <.check_icon class="mt-0.5 h-4 w-4 shrink-0 text-basil-soft" /><span>{p}</span>
              </li>
            </ul>
            <%!-- The group's video tutorial (`MehungryWeb.Tutorials`); a link, never an embed. --%>
            <a
              :if={video = MehungryWeb.Tutorials.for_feature_group(g.id, @current_language)}
              href={video.url}
              target="_blank"
              rel="noopener"
              class="mt-4 inline-flex min-h-[44px] items-center gap-2 text-sm font-semibold text-paprika-soft underline-offset-4 hover:underline focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"
            >
              <span aria-hidden="true">▶</span>
              <span>{gettext("See it in action: %{title}", title: video.title)}</span>
              <span :if={@current_language == "el"} class="font-normal text-parchment-dim">
                {gettext("(video in English)")}
              </span>
            </a>
          </div>
        </div>

        <a
          href={"/#{@current_language}/features"}
          class="lp-arrow-link mt-12 inline-flex min-h-[44px] items-center gap-2 text-sm font-semibold text-paprika-soft focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"
        >
          {gettext("Every feature explained in full")}<span aria-hidden="true" class="lp-arrow">→</span>
        </a>
        <a
          href={MehungryWeb.Tutorials.playlist_url()}
          target="_blank"
          rel="noopener"
          id="features-tutorials"
          class="lp-arrow-link mt-2 flex min-h-[44px] w-fit items-center gap-2 text-sm font-semibold text-paprika-soft focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"
        >
          {gettext("Watch the video tutorials on YouTube")}<span aria-hidden="true" class="lp-arrow">→</span>
        </a>
      </div>
    </section>
    """
  end

  # ── Illustrations (labelled as examples where they show sample data) ───

  attr(:research_buckets, :list, required: true)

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

  attr(:featured_professional, :any, required: true)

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

  # ── Pricing ─────────────────────────────────────────────────────────────────

  attr(:current_language, :string, required: true)
  attr(:pro_trial_days, :integer, required: true)
  attr(:pro_limits, :map, required: true)
  attr(:pro_price, :string, required: true)
  attr(:pro_yearly_price, :string, required: true)
  attr(:currency, :string, required: true)

  defp pricing(assigns) do
    ~H"""
    <section
      id="pricing"
      class="scroll-mt-20 border-t border-ink-panel2 py-24 sm:py-32"
      aria-labelledby="pricing-heading"
    >
      <div class="mx-auto max-w-4xl px-4 sm:px-6">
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

        <%!-- Pro first on phones; Free (for clients) beside it on wider screens. --%>
        <div class="grid grid-cols-1 items-stretch gap-6 md:grid-cols-2">
          <.plan_card
            name="Pro"
            audience={gettext("For nutritionists")}
            price={@pro_price}
            note={pro_note(@pro_trial_days, @pro_yearly_price)}
            featured
            features={[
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
          <.plan_card
            delay={120}
            name={gettext("Free")}
            audience={gettext("For your clients")}
            price={Pricing.symbol(@currency) <> "0"}
            note={gettext("No credit card required")}
            features={[
              gettext("Follow the week your nutritionist planned"),
              gettext("Log meals and track your measurements"),
              gettext("Share a shopping list with your household")
            ]}
            cta_label={gettext("Create a free account")}
            cta_href="/register"
          />
        </div>

        <p class="mt-6 text-center text-xs text-parchment-dim">
          {gettext("Payments processed securely by Stripe. Cancel any subscription anytime.")}
          <%= if @currency == "gbp" do %>
            {gettext("Prices are in pounds sterling (GBP).")}
          <% else %>
            {gettext("Prices are in euros (EUR); your bank converts at its own rate.")}
          <% end %>
        </p>
        <div class="mt-2 flex justify-center">
          <Currency.switch current={@currency} anchor="pricing" />
        </div>
      </div>
    </section>
    """
  end

  defp pro_note(trial_days, yearly_price) when trial_days > 0,
    do:
      gettext("First %{days} days free · or %{price} a year",
        days: trial_days,
        price: yearly_price
      )

  defp pro_note(_trial_days, yearly_price),
    do: gettext("or %{price} a year", price: yearly_price)

  # ── Your clients' data ──────────────────────────────────────────────────────
  #
  # What a professional asks before typing a client's health details in. Every
  # line restates something the privacy policy or the code already says; nothing
  # here may promise more than they do (no hosting-region or certification
  # claims). Update it together with `PrivacyPolicyLive` and `/legal`.

  attr(:current_language, :string, required: true)

  defp client_data(assigns) do
    ~H"""
    <section
      id="client-data"
      class="scroll-mt-20 border-t border-ink-panel2 bg-ink-panel py-24 sm:py-32"
      aria-labelledby="client-data-heading"
    >
      <div class="mx-auto max-w-4xl px-4 sm:px-6">
        <div class="max-w-3xl" data-reveal>
          <p class="lp-eyebrow text-basil">
            <span class="lp-rule" aria-hidden="true"></span>{gettext("Your clients' data")}
          </p>
          <h2
            id="client-data-heading"
            class="mt-4 font-display text-4xl font-medium tracking-tight text-parchment sm:text-5xl"
          >
            {gettext("Health data, handled like health data.")}
          </h2>
        </div>

        <dl class="mt-12 grid gap-x-12 gap-y-8 sm:grid-cols-2" data-reveal>
          <div :for={{term, detail} <- client_data_points()}>
            <dt class="font-display text-lg font-medium text-parchment">{term}</dt>
            <dd class="mt-2 text-sm leading-relaxed text-parchment-dim">{detail}</dd>
          </div>
        </dl>

        <p class="mt-10 text-sm text-parchment-dim" data-reveal>
          {gettext("The full detail is in the")}
          <a href="/privacy_policy" class="text-paprika-soft underline-offset-4 hover:underline">{gettext(
            "privacy policy"
          )}</a>
          {gettext("and the list of providers in the")}
          <a href="/legal" class="text-paprika-soft underline-offset-4 hover:underline">{gettext("legal notice")}</a>.
        </p>

        <div class="mt-10 rounded-2xl border border-ink-panel2 bg-ink p-6" data-reveal>
          <p class="font-display text-lg font-medium text-parchment">
            {gettext("Who runs M3Hungry")}
          </p>
          <p class="mt-2 text-sm leading-relaxed text-parchment-dim">
            {gettext(
              "M3Hungry is built and run by one software engineer, Nikolaos Galerakis, in Greece — not a clinic and not a venture-funded company. When you write in, you reach the person who builds the product."
            )}
            <a
              href={"/#{@current_language}/about"}
              class="text-paprika-soft underline-offset-4 hover:underline"
            >{gettext("More about the project")}</a>
          </p>
        </div>
      </div>
    </section>
    """
  end

  defp client_data_points do
    [
      {gettext("Your client files are yours"),
       gettext(
         "We don't market to your clients, sell their data or pass them to another nutritionist. Client records are visible to you and to that client's own account, not to other users."
       )},
      {gettext("Covered by the GDPR"),
       gettext(
         "Client records are health data. They are processed under the EU General Data Protection Regulation, on the basis of the client's explicit consent or the care you provide them."
       )},
      {gettext("What the AI sees"),
       gettext(
         "When you ask for a meal-plan draft, the client details needed to write it go to our AI provider, Anthropic: first name, diet, avoided foods, conditions, goal, measurements, your latest note and recent meals. The draft comes back to you, not to the client."
       )},
      {gettext("Named providers, and you can leave"),
       gettext(
         "Every provider that handles data is listed by name, each under a data-processing agreement. There is no contract term: cancel Pro whenever you like, and an account can be deleted at any time."
       )}
    ]
  end

  # ── Questions ───────────────────────────────────────────────────────────────

  defp faq_items(pro_trial_days, pro_price) do
    assigns = %{pro_trial_days: pro_trial_days, pro_price: pro_price}

    [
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
         "You do. Your client list and their files belong to you: we don't market to your clients or hand them to anyone else. If a client leaves, you keep their file read-only under Past clients; they can download a copy and ask you to delete it. There is no contract either — cancel Pro whenever you like."
       )},
      {gettext("What does it cost to start?"),
       gettext("No up-front licence. %{terms}",
         terms: pro_terms(assigns.pro_trial_days, assigns.pro_price)
       )}
    ]
  end

  # ── Closing call to action ──────────────────────────────────────────────────

  attr(:pro_trial_days, :integer, required: true)
  attr(:pro_price, :string, required: true)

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

  # Localized label for an evidence bucket (the core labels are English-only).
  defp bucket_label(key), do: MehungryWeb.ResearchLabels.research_type(key)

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
end
