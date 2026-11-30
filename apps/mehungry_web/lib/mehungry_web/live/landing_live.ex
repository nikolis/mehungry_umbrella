defmodule MehungryWeb.LandingLive do
  @moduledoc """
  The public landing page (`/welcome`), led by the professional nutritionist.

  Six sections: hero (the evidence ladder) → from paper to client → the practice →
  AI drafts → why switch → pricing + closing call to action.

  **Every claim on this page must be true today.** Numbers and offers are read
  from the code that enforces them, never typed in:

    * plan allowances come from `Mehungry.Subscriptions`;
    * prices come from `MehungryWeb.UpgradeLive.Index`;
    * the Pro free trial length comes from
      `Subscriptions.nutritionist_trial_length_days/0` (the same figure checkout
      grants a first-time subscriber) and is not advertised at 0;
    * research proof numbers come from the mined facts and are hidden at 0.

  The "Start your practice" / "Start Pro" buttons go to `/register?plan=pro`, which
  remembers the intent so the new nutritionist lands on the Pro plan of the upgrade
  page after signing in (`UserRegistrationController.remember_plan/2`). The Free
  card's button is a plain `/register`.
  """
  use MehungryWeb, :live_view
  use MehungryWeb.Presence, :user_tracking

  import MehungryWeb.SvgComponents

  alias Mehungry.Subscriptions
  alias MehungryWeb.UpgradeLive.Index, as: Upgrade

  @impl true
  def mount(_params, _session, socket) do
    %{
      featured_professional: featured_professional,
      ingredient_count: ingredient_count,
      research_condition_count: research_condition_count,
      research_paper_count: research_paper_count
    } = landing_data()

    {:ok,
     assign(socket,
       page_title: gettext("M3Hungry — Grow Your Nutrition Practice"),
       page_description:
         gettext(
           "A public profile that brings clients in, a workspace for records and appointments, graded PubMed evidence, and AI meal-plan drafts you approve."
         ),
       featured_professional: featured_professional,
       # Honest, verifiable counts for the hero fact line + evidence section.
       ingredient_count: ingredient_count,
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
    Mehungry.ReferenceCache.fetch(:landing_bundle_v2, fn ->
      %{
        featured_professional: List.first(Mehungry.Professionals.list_public_professionals()),
        ingredient_count: Mehungry.Food.count_ingredients(),
        research_condition_count: Mehungry.FactMining.count_conditions_with_mined_facts(),
        research_paper_count: Mehungry.FactMining.count_publications_with_condition_facts()
      }
    end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="landing-page bg-ink text-parchment">
      <.site_nav current_language={@current_language} />
      <.hero
        current_language={@current_language}
        featured_professional={@featured_professional}
        research_buckets={@research_buckets}
        ingredient_count={@ingredient_count}
        pro_trial_days={@pro_trial_days}
        pro_price={@pro_price}
      />
      <.evidence
        research_condition_count={@research_condition_count}
        research_paper_count={@research_paper_count}
      />
      <.practice current_language={@current_language} featured_professional={@featured_professional} />
      <.ai_drafts pro_limits={@pro_limits} />
      <.difference pro_trial_days={@pro_trial_days} pro_price={@pro_price} />
      <.pricing
        current_language={@current_language}
        pro_trial_days={@pro_trial_days}
        free_meal_plans={@free_meal_plans}
        free_recipe_generations={@free_recipe_generations}
        plus_limits={@plus_limits}
        pro_limits={@pro_limits}
        plus_price={@plus_price}
        plus_yearly_price={@plus_yearly_price}
        pro_price={@pro_price}
        pro_yearly_price={@pro_yearly_price}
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
      class="fixed inset-x-0 top-0 z-50 h-20 border-b border-ink-panel2 bg-ink/90 backdrop-blur-md sm:h-24"
      aria-label={gettext("Main navigation")}
    >
      <div class="mx-auto flex h-full max-w-6xl items-center justify-between gap-3 px-4 sm:px-6">
        <span class="contents" style="--logo-text-color: #F4EEDD; --logo-tagline-color: #A9A08C;">
          <.get_logo
            id="landing-nav"
            class="h-10 w-[190px] shrink-0 sm:h-14 sm:w-[266px]"
            show_tagline
          />
        </span>

        <div class="hidden items-center gap-6 whitespace-nowrap text-sm xl:flex">
          <a :for={{href, label} <- nav_links(@current_language)} href={href} class={nav_link_class()}>
            {label}
          </a>
        </div>

        <div class="flex items-center gap-3">
          <.language_switch current_language={@current_language} class="hidden xl:flex" />
          <a href="/login" class={["whitespace-nowrap text-sm", nav_link_class()]}>
            {gettext("Sign in")}
          </a>
          <a
            href="/register?plan=pro"
            class="hidden whitespace-nowrap rounded-md border border-paprika/40 px-4 py-2 text-sm font-semibold text-paprika-soft transition-colors hover:border-paprika hover:text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika sm:block"
          >
            {gettext("Get started")}
          </a>

          <%!-- Phone / tablet menu. A <details> so it opens without JavaScript and
               its links stay in the crawled markup. --%>
          <details id="landing-menu" class="relative xl:hidden">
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
                :for={{href, label} <- nav_links(@current_language)}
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

  defp nav_links(lang) do
    [
      {"#literature", gettext("Literature assistant")},
      {"#practice", gettext("The practice")},
      {"#difference", gettext("Why switch")},
      {"#pricing", gettext("Pricing")},
      {"/#{lang}/browse", gettext("Browse Recipes")}
    ]
  end

  attr :current_language, :string, required: true
  attr :class, :string, default: "flex"

  # EN / ΕΛ switch. Plain links to the existing no-JS language endpoint, which
  # stores the choice and redirects back to this page under the new locale.
  defp language_switch(assigns) do
    ~H"""
    <div class={[@class, "items-center gap-1 text-sm"]} aria-label={gettext("Language")}>
      <a
        :for={{code, label} <- [{"en", "EN"}, {"el", "ΕΛ"}]}
        href={"/users/language/#{code}?return_to=/#{@current_language}/welcome"}
        hreflang={code}
        aria-current={if(code == @current_language, do: "true")}
        class={[
          "rounded px-2 py-1 transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-paprika",
          if(code == @current_language,
            do: "bg-ink-panel2 font-semibold text-parchment",
            else: "text-parchment-dim hover:text-parchment"
          )
        ]}
      >
        {label}
      </a>
    </div>
    """
  end

  # ── 1. Hero — the evidence ladder ───────────────────────────────────────────

  attr :current_language, :string, required: true
  attr :featured_professional, :any, required: true
  attr :research_buckets, :list, required: true
  attr :ingredient_count, :integer, required: true
  attr :pro_trial_days, :integer, required: true
  attr :pro_price, :string, required: true

  defp hero(assigns) do
    ~H"""
    <section class="relative pb-20 pt-28 sm:pt-40" aria-labelledby="hero-heading">
      <div class="mx-auto grid max-w-6xl grid-cols-1 items-center gap-12 px-4 sm:px-6 lg:grid-cols-[1.05fr_1fr] lg:gap-16">
        <div>
          <p class="mb-5 text-sm font-medium text-basil">
            {gettext("For nutritionists & dietitians")}
          </p>

          <h1
            id="hero-heading"
            class="font-display text-[2.6rem] font-medium leading-[1.08] tracking-tight text-parchment sm:text-6xl"
          >
            {gettext("Grow your nutrition practice.")}
            <span class="block text-paprika-soft">{gettext("Keep it 100% yours.")}</span>
          </h1>

          <p class="mt-6 max-w-xl text-lg leading-relaxed text-parchment-dim">
            {gettext(
              "A public profile that brings clients in, one workspace for their records and appointments, PubMed evidence graded by study quality, and AI that drafts the meal plans. You review, adjust and approve."
            )}
          </p>

          <div class="mt-8 flex flex-col gap-3 sm:flex-row sm:items-center">
            <a href="/register?plan=pro" class={primary_button_class()}>
              {gettext("Start your practice")}
            </a>
            <a
              href={profile_href(@featured_professional, @current_language)}
              class="rounded-lg px-2 py-3 text-center text-base font-medium text-parchment-dim underline decoration-ink-panel2 underline-offset-8 transition-colors hover:text-parchment hover:decoration-parchment-dim focus-visible:outline focus-visible:outline-2 focus-visible:outline-paprika"
            >
              {gettext("See a live profile")}
            </a>
          </div>
          <p class="mt-4 text-sm text-parchment-dim">{pro_terms(@pro_trial_days, @pro_price)}</p>

          <%!-- Fact line — only verifiable numbers. --%>
          <p class="mt-10 border-t border-ink-panel2 pt-5 text-sm text-parchment-dim">
            <span class="font-semibold text-parchment [font-variant-numeric:tabular-nums]">
              {fmt_count(@ingredient_count)}
            </span>
            {gettext("foods in the database")}
            <span class="mx-2 text-ink-panel2" aria-hidden="true">/</span>
            <span class="font-semibold text-parchment [font-variant-numeric:tabular-nums]">168</span>
            {gettext("nutrients tracked")}
            <span class="mx-2 text-ink-panel2" aria-hidden="true">/</span>
            {gettext("USDA FoodData Central")}
          </p>
        </div>

        <%!-- The signature: the real evidence hierarchy, and one finding landing as
             a note on a client. Rungs come from ResearchType.buckets/0. --%>
        <div aria-label={gettext("Evidence hierarchy and a saved note — example")}>
          <div class="rounded-2xl border border-ink-panel2 bg-ink-panel p-5 shadow-2xl shadow-black/40 sm:p-6">
            <div class="mb-4 flex items-center justify-between gap-3 text-xs text-parchment-dim">
              <span class="truncate rounded-md border border-ink-panel2 bg-ink px-3 py-1.5">
                {gettext("Ulcerative colitis")}
              </span>
              <span class="shrink-0">{gettext("Ranked by study quality")}</span>
            </div>

            <ol class="space-y-1.5">
              <li
                :for={{key, _label, order} <- @research_buckets}
                class={[
                  "flex items-center justify-between gap-3 rounded-md border px-3 py-2 text-sm motion-safe:animate-rung-in",
                  if(order == 1,
                    do: "border-paprika/50 bg-paprika/10 font-medium text-parchment",
                    else: "border-ink-panel2 bg-ink text-parchment-dim"
                  )
                ]}
                style={"width: #{max(100 - (order - 1) * 6, 58)}%; animation-delay: #{(order - 1) * 70}ms;"}
              >
                <span class="truncate">{bucket_label(key)}</span>
                <span
                  :if={order == 1}
                  class="shrink-0 text-[10px] font-semibold uppercase tracking-wide text-paprika-soft"
                >
                  {gettext("Strongest")}
                </span>
              </li>
            </ol>

            <div class="mt-5 rounded-xl border border-basil/25 bg-basil/5 p-4 motion-safe:animate-note-land">
              <p class="mb-1 text-xs font-medium text-basil">{gettext("Your saved note")}</p>
              <p class="font-display text-base text-parchment">
                {gettext("\"Low-residue during flares; reintroduce fibre gradually in remission.\"")}
              </p>
              <p class="mt-2 text-xs text-parchment-dim">
                {gettext("Now on the file of every client with ulcerative colitis")}
              </p>
            </div>
          </div>
          <p class="mt-3 text-xs text-parchment-dim/70">
            {gettext("Example. The hierarchy is the one the research search groups findings into.")}
          </p>
        </div>
      </div>
    </section>
    """
  end

  # ── 2. From paper to client ─────────────────────────────────────────────────

  attr :research_condition_count, :integer, required: true
  attr :research_paper_count, :integer, required: true

  defp evidence(assigns) do
    ~H"""
    <section
      id="literature"
      class="scroll-mt-24 border-y border-ink-panel2 bg-ink-panel py-20 sm:py-24"
      aria-labelledby="literature-heading"
    >
      <div class="mx-auto grid max-w-6xl grid-cols-1 gap-12 px-4 sm:px-6 lg:grid-cols-[1.1fr_1fr] lg:gap-16">
        <div>
          <p class="mb-3 text-xs font-semibold uppercase tracking-widest text-basil">
            {gettext("Literature assistant")}
          </p>
          <h2
            id="literature-heading"
            class="font-display text-4xl font-medium leading-tight text-parchment sm:text-5xl"
          >
            {gettext("The evidence, graded.")}
            <span class="block text-paprika-soft">{gettext("The conclusion, yours.")}</span>
          </h2>
          <p class="mt-5 max-w-xl text-parchment-dim">
            {gettext(
              "Pick a condition and get the findings from PubMed, grouped by paper and ordered by study quality: meta-analyses first, then trials, then cohorts. Every finding links to its source. Save what matters as your own notes."
            )}
          </p>

          <%!-- Real proof numbers — shown only once research has been mined. --%>
          <p :if={@research_paper_count > 0} class="mt-5 text-sm text-parchment-dim">
            <span class="font-semibold text-parchment [font-variant-numeric:tabular-nums]">
              {fmt_count(@research_paper_count)}
            </span>
            {gettext("papers cited")}
            <span :if={@research_condition_count > 0}>
              <span class="mx-2 text-ink-panel2" aria-hidden="true">/</span>
              <span class="font-semibold text-parchment [font-variant-numeric:tabular-nums]">
                {fmt_count(@research_condition_count)}
              </span>
              {gettext("conditions covered")}
            </span>
          </p>

          <ol class="mt-10 space-y-5">
            <li
              :for={
                {step, title, text} <- [
                  {1, gettext("Search a condition"),
                   gettext("Ulcerative colitis, PCOS, IBS: start from what your client lives with.")},
                  {2, gettext("Read the findings"),
                   gettext(
                     "Grouped by paper, strongest study designs first, each cited to PubMed. Verbatim quotes where the paper's licence allows."
                   )},
                  {3, gettext("Save a note"),
                   gettext("Keep a finding in your own words, or write a note from scratch.")},
                  {4, gettext("Meet it at the appointment"),
                   gettext("Your notes appear on the file of every client who has that condition.")}
                ]
              }
              class="flex gap-4"
            >
              <span class="flex h-8 w-8 shrink-0 items-center justify-center rounded-full border border-basil/30 font-display text-sm text-basil [font-variant-numeric:tabular-nums]">
                {step}
              </span>
              <div>
                <p class="font-medium text-parchment">{title}</p>
                <p class="mt-0.5 text-sm text-parchment-dim">{text}</p>
              </div>
            </li>
          </ol>
        </div>

        <%!-- Illustrative: a condition on a client file surfacing a saved note. --%>
        <div class="lg:pt-16">
          <div
            class="rounded-2xl border border-ink-panel2 bg-ink p-5 sm:p-6"
            aria-label={gettext("Client record with a saved research note — example")}
          >
            <div class="flex items-center gap-3 border-b border-ink-panel2 pb-4">
              <div
                class="flex h-10 w-10 items-center justify-center rounded-full bg-paprika/10 font-bold text-paprika"
                aria-hidden="true"
              >
                MK
              </div>
              <div>
                <p class="font-display font-medium text-parchment">{gettext("Client file")}</p>
                <p class="text-xs text-parchment-dim">{gettext("Dietary history · Visits")}</p>
              </div>
            </div>
            <p class="mb-2 mt-4 text-xs text-parchment-dim">{gettext("Conditions")}</p>
            <div class="flex flex-wrap gap-2">
              <span class="rounded-md border border-paprika/30 bg-paprika/10 px-2.5 py-1 text-xs text-paprika-soft">
                {gettext("Ulcerative colitis")}
              </span>
              <span class="rounded-md border border-ink-panel2 px-2.5 py-1 text-xs text-parchment-dim">
                {gettext("Iron deficiency")}
              </span>
            </div>
            <div class="mt-4 rounded-xl border border-basil/20 bg-basil/5 p-4">
              <p class="mb-1 text-xs font-medium text-basil">{gettext("Your saved note")}</p>
              <p class="text-sm text-parchment">
                {gettext("\"Low-residue during flares; reintroduce fibre gradually in remission.\"")}
              </p>
              <p class="mt-2 text-xs text-parchment-dim">
                {gettext("Saved from a 2021 systematic review · your words")}
              </p>
            </div>
          </div>
          <p class="mt-5 text-sm text-parchment-dim">
            {gettext(
              "No fabricated verdicts on conditions — we surface the evidence and its provenance. You reach the conclusion, and it stays defensibly yours."
            )}
          </p>
        </div>
      </div>
    </section>
    """
  end

  # ── 3. The practice ─────────────────────────────────────────────────────────

  attr :current_language, :string, required: true
  attr :featured_professional, :any, required: true

  defp practice(assigns) do
    ~H"""
    <section id="practice" class="scroll-mt-24 py-20 sm:py-24" aria-labelledby="practice-heading">
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <div class="max-w-2xl">
          <p class="mb-3 text-xs font-semibold uppercase tracking-widest text-basil">
            {gettext("The practice")}
          </p>
          <h2
            id="practice-heading"
            class="font-display text-4xl font-medium leading-tight text-parchment sm:text-5xl"
          >
            {gettext("Everything in one place.")}
          </h2>
          <p class="mt-4 text-parchment-dim">
            {gettext(
              "One platform runs the whole practice — from getting found, to the first appointment, to the evidence behind every plan."
            )}
          </p>
        </div>

        <div class="mt-12 grid grid-cols-1 gap-6 lg:grid-cols-3">
          <%!-- Getting found: the real published profile when one exists. --%>
          <article class="flex flex-col">
            <div class="flex-1 rounded-2xl border border-ink-panel2 bg-ink-panel p-5">
              <p class="mb-4 truncate rounded-md border border-ink-panel2 bg-ink px-3 py-1.5 text-xs text-parchment-dim">
                m3hungry.com/nutritionists<span :if={
                  @featured_professional && @featured_professional.slug
                }>/{@featured_professional.slug}</span>
              </p>
              <div class="flex items-center gap-4">
                <%= if @featured_professional && @featured_professional.photo_url do %>
                  <img
                    src={@featured_professional.photo_url}
                    alt={profile_display_name(@featured_professional)}
                    class="h-14 w-14 rounded-full object-cover ring-2 ring-basil/30"
                    loading="lazy"
                    width="56"
                    height="56"
                  />
                <% else %>
                  <div
                    class="flex h-14 w-14 shrink-0 items-center justify-center rounded-full bg-paprika/15 font-display text-lg font-bold text-paprika-soft"
                    aria-hidden="true"
                  >
                    {profile_initials(@featured_professional)}
                  </div>
                <% end %>
                <div class="min-w-0">
                  <p class="truncate font-display font-medium text-parchment">
                    {profile_display_name(@featured_professional)}
                  </p>
                  <p class="truncate text-sm text-parchment-dim">
                    {profile_tagline(@featured_professional)}
                  </p>
                </div>
              </div>
              <a
                href={profile_href(@featured_professional, @current_language)}
                class="mt-5 inline-block text-sm font-semibold text-paprika-soft transition-colors hover:text-paprika focus-visible:outline focus-visible:outline-2 focus-visible:outline-paprika"
              >
                {gettext("Open this profile")}
              </a>
            </div>
            <h3 class="mt-5 font-display text-xl font-medium text-parchment">
              {gettext("Discoverable profile")}
            </h3>
            <p class="mt-1 text-sm text-parchment-dim">
              {gettext(
                "A public profile and directory listing that search engines index, so clients looking in your city find you. Publish evidence-referenced articles under your name."
              )}
            </p>
          </article>

          <%!-- Booking (illustrative). --%>
          <article class="flex flex-col">
            <div
              class="flex-1 rounded-2xl border border-ink-panel2 bg-ink-panel p-5"
              aria-hidden="true"
            >
              <p class="mb-3 text-xs text-parchment-dim">{gettext("Thursday")}</p>
              <div class="grid grid-cols-3 gap-2 text-center text-sm [font-variant-numeric:tabular-nums]">
                <span class="rounded-md border border-ink-panel2 py-2 text-parchment-dim/50 line-through">
                  09:00
                </span>
                <span class="rounded-md border border-basil/30 bg-basil/10 py-2 text-basil">10:00</span>
                <span class="rounded-md border border-ink-panel2 py-2 text-parchment">11:00</span>
                <span class="rounded-md border border-ink-panel2 py-2 text-parchment">12:00</span>
                <span class="rounded-md border border-ink-panel2 py-2 text-parchment-dim/50 line-through">
                  16:00
                </span>
                <span class="rounded-md border border-ink-panel2 py-2 text-parchment">17:00</span>
              </div>
              <p class="mt-4 rounded-md border border-basil/20 bg-basil/5 px-3 py-2 text-xs text-basil-soft">
                {gettext("Request for 10:00 — accept to send the calendar invite")}
              </p>
            </div>
            <h3 class="mt-5 font-display text-xl font-medium text-parchment">
              {gettext("Online booking")}
            </h3>
            <p class="mt-1 text-sm text-parchment-dim">
              {gettext(
                "Set your weekly availability. Clients request a slot, you accept, and a calendar invite goes out. Optional two-way Google Calendar sync."
              )}
            </p>
          </article>

          <%!-- Client file (illustrative). --%>
          <article class="flex flex-col">
            <div
              class="flex-1 rounded-2xl border border-ink-panel2 bg-ink-panel p-5"
              aria-hidden="true"
            >
              <div class="flex items-end justify-between">
                <div>
                  <p class="text-xs text-parchment-dim">{gettext("Weight")}</p>
                  <p class="font-display text-2xl text-parchment [font-variant-numeric:tabular-nums]">
                    78.4 <span class="text-sm text-parchment-dim">kg</span>
                  </p>
                </div>
                <svg viewBox="0 0 120 40" class="h-10 w-28 text-basil" fill="none">
                  <polyline
                    points="2,8 22,11 42,10 62,18 82,24 100,27 118,33"
                    stroke="currentColor"
                    stroke-width="2"
                    stroke-linecap="round"
                    stroke-linejoin="round"
                  />
                  <circle cx="118" cy="33" r="3" fill="currentColor" />
                </svg>
              </div>
              <dl class="mt-4 grid grid-cols-3 gap-2 border-t border-ink-panel2 pt-4 text-center">
                <div :for={{label, value} <- [{"BMI", "25.6"}, {"BMR", "1,640"}, {"TDEE", "2,250"}]}>
                  <dt class="text-[11px] uppercase tracking-wide text-parchment-dim">{label}</dt>
                  <dd class="text-sm font-semibold text-parchment [font-variant-numeric:tabular-nums]">
                    {value}
                  </dd>
                </div>
              </dl>
            </div>
            <h3 class="mt-5 font-display text-xl font-medium text-parchment">
              {gettext("Client records")}
            </h3>
            <p class="mt-1 text-sm text-parchment-dim">
              {gettext(
                "A file per client: intake, visits, conditions and measurements over time. BMI, BMR and TDEE are calculated for you."
              )}
            </p>
          </article>
        </div>
        <p class="mt-3 text-xs text-parchment-dim/70">
          {gettext("Booking and client-record figures are examples.")}
        </p>

        <%!-- The client side ships as a real store app. Google's own badge, never a
             paprika call to action. --%>
        <div class="mt-12 flex flex-col items-start gap-4 border-t border-ink-panel2 pt-8 sm:flex-row sm:items-center sm:justify-between">
          <div class="max-w-xl">
            <p class="font-display text-xl text-parchment">
              {gettext("Your clients get it on Google Play.")}
            </p>
            <p class="mt-1 text-sm text-parchment-dim">
              {gettext(
                "They log food, follow the week you planned and keep a shopping list, in the same platform you work in."
              )}
            </p>
          </div>
          <.google_play_badge placement="landing" class="h-16 shrink-0" />
        </div>
      </div>
    </section>
    """
  end

  # ── 4. AI drafts, you approve ───────────────────────────────────────────────

  attr :pro_limits, :map, required: true

  defp ai_drafts(assigns) do
    ~H"""
    <section
      class="border-y border-ink-panel2 bg-ink-panel py-20 sm:py-24"
      aria-labelledby="ai-heading"
    >
      <div class="mx-auto grid max-w-6xl grid-cols-1 items-start gap-12 px-4 sm:px-6 lg:grid-cols-2 lg:gap-16">
        <div>
          <h2
            id="ai-heading"
            class="font-display text-4xl font-medium leading-tight text-parchment sm:text-5xl"
          >
            {gettext("Draft the busywork. You keep the final say.")}
          </h2>
          <p class="mt-5 text-parchment-dim">
            {gettext(
              "Describe a client's goal, a cuisine, a constraint. The AI drafts their week from recipes whose nutrition is calculated from USDA data. You review, adjust and approve before anything reaches the client."
            )}
          </p>
          <ul class="mt-6 space-y-3 text-sm text-parchment">
            <li class="flex items-start gap-2.5">
              <.check_icon class="mt-0.5 h-4 w-4 shrink-0 text-basil-soft" />
              {gettext("%{count} client meal-plan drafts a month on Pro",
                count: @pro_limits.client_drafts
              )}
            </li>
            <li class="flex items-start gap-2.5">
              <.check_icon class="mt-0.5 h-4 w-4 shrink-0 text-basil-soft" />
              {gettext("Respects the client's diet and the foods they avoid")}
            </li>
            <li class="flex items-start gap-2.5">
              <.check_icon class="mt-0.5 h-4 w-4 shrink-0 text-basil-soft" />
              {gettext("Nutrition calculated from USDA FoodData Central, not estimated")}
            </li>
            <li class="flex items-start gap-2.5">
              <.check_icon class="mt-0.5 h-4 w-4 shrink-0 text-basil-soft" />
              {gettext("Nothing reaches a client until you approve it")}
            </li>
          </ul>

          <%!-- USDA depth, folded in. --%>
          <div class="mt-10 space-y-4 border-t border-ink-panel2 pt-8">
            <div>
              <p class="mb-2 text-xs text-parchment-dim">{gettext("What most apps track")}</p>
              <div class="flex flex-wrap gap-1.5">
                <span
                  :for={
                    nutrient <- [
                      gettext("Calories"),
                      gettext("Protein"),
                      gettext("Carbohydrates"),
                      gettext("Total Fat")
                    ]
                  }
                  class="rounded-md bg-ink-panel2 px-2.5 py-1 text-xs text-parchment-dim"
                >
                  {nutrient}
                </span>
              </div>
            </div>
            <div>
              <p class="mb-2 text-xs text-basil">{gettext("What M3Hungry tracks")}</p>
              <div class="flex flex-wrap gap-1.5">
                <span
                  :for={
                    nutrient <- [
                      gettext("Dietary Fiber"),
                      gettext("Saturated Fat"),
                      gettext("Linoleic acid"),
                      "DHA",
                      gettext("Vitamin K"),
                      gettext("Folate"),
                      gettext("Selenium"),
                      gettext("Iron")
                    ]
                  }
                  class="rounded-md border border-basil/20 bg-basil/10 px-2.5 py-1 text-xs text-parchment"
                >
                  {nutrient}
                </span>
                <span class="rounded-md border border-dashed border-basil/30 px-2.5 py-1 text-xs font-medium text-basil [font-variant-numeric:tabular-nums]">
                  {gettext("+ 156 more")}
                </span>
              </div>
            </div>
          </div>
        </div>

        <%!-- Example draft — labelled as an example. --%>
        <div aria-label={gettext("AI meal-plan draft — example")}>
          <div class="rounded-2xl border border-ink-panel2 bg-ink p-5 sm:p-6">
            <div class="flex justify-end">
              <p class="max-w-sm rounded-2xl rounded-tr-sm border border-paprika/20 bg-paprika/10 px-4 py-2.5 text-sm text-parchment">
                {gettext("A week for Maria: 1,900 kcal, Mediterranean, more iron, no shellfish.")}
              </p>
            </div>

            <div class="mt-4 rounded-xl border border-ink-panel2 bg-ink-panel">
              <div class="flex items-center justify-between border-b border-ink-panel2 px-4 py-3">
                <p class="text-sm font-semibold text-parchment">{gettext("Monday")}</p>
                <p class="text-xs text-parchment-dim [font-variant-numeric:tabular-nums]">
                  1,890 kcal
                </p>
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

            <div class="mt-4 flex items-center justify-between gap-3">
              <p class="text-xs text-parchment-dim">{gettext("AI draft — for your review")}</p>
              <div class="flex gap-2 text-xs" aria-hidden="true">
                <span class="rounded-md border border-ink-panel2 px-3 py-1.5 text-parchment-dim">
                  {gettext("Adjust")}
                </span>
                <span class="rounded-md bg-basil px-3 py-1.5 font-semibold text-ink">
                  {gettext("Approve")}
                </span>
              </div>
            </div>
          </div>
          <p class="mt-3 text-xs text-parchment-dim/70">
            {gettext("Example draft. Yours depends on the client and the request.")}
          </p>
        </div>
      </div>
    </section>
    """
  end

  # ── 5. Why switch ───────────────────────────────────────────────────────────

  attr :pro_trial_days, :integer, required: true
  attr :pro_price, :string, required: true

  defp difference(assigns) do
    ~H"""
    <section id="difference" class="scroll-mt-24 py-20 sm:py-24" aria-labelledby="difference-heading">
      <div class="mx-auto max-w-5xl px-4 sm:px-6">
        <div class="max-w-2xl">
          <p class="mb-3 text-xs font-semibold uppercase tracking-widest text-basil">
            {gettext("Why switch")}
          </p>
          <h2
            id="difference-heading"
            class="font-display text-4xl font-medium leading-tight text-parchment sm:text-5xl"
          >
            {gettext("Not another practice manager.")}
            <span class="block text-paprika-soft">{gettext("An evidence engine.")}</span>
          </h2>
          <p class="mt-4 text-parchment-dim">
            {gettext(
              "Conventional nutrition software runs your schedule and your notes. M3Hungry does that too, then adds the layer they leave out: graded science wired straight into the client in front of you."
            )}
          </p>
        </div>

        <div class="mt-12 hidden grid-cols-[1.1fr_1fr_1fr] gap-4 px-5 sm:grid">
          <div></div>
          <p class="text-xs font-semibold uppercase tracking-widest text-parchment-dim">
            {gettext("Conventional software")}
          </p>
          <p class="text-xs font-semibold uppercase tracking-widest text-paprika-soft">M3Hungry</p>
        </div>

        <div class="mt-3 space-y-3 sm:space-y-0">
          <div
            :for={
              {dimension, them, us} <- [
                {gettext("The science"),
                 gettext("A static library of condition handouts, written once."),
                 gettext(
                   "PubMed findings per condition, ordered by study quality and each cited to its paper."
                 )},
                {gettext("At the point of care"),
                 gettext("Research and client records sit in separate tabs."),
                 gettext("The notes you saved surface on the exact client who has that condition.")},
                {gettext("Getting found"),
                 gettext("A closed workspace — you bring your own clients."),
                 gettext("A public, search-indexed profile and directory that brings clients to you.")},
                {gettext("Meal plans"), gettext("Copy-paste templates you adapt by hand."),
                 gettext("AI drafts a first plan from USDA data; you review, adjust, approve.")},
                {gettext("Commitment"), gettext("A four-figure up-front licence."),
                 pro_terms(@pro_trial_days, @pro_price)}
              ]
            }
            class="grid grid-cols-1 overflow-hidden rounded-xl border border-ink-panel2 sm:grid-cols-[1.1fr_1fr_1fr] sm:rounded-none sm:border-x-0 sm:border-b sm:border-t-0"
          >
            <div class="bg-ink-panel px-5 py-4 sm:bg-transparent">
              <p class="font-display font-medium text-parchment">{dimension}</p>
            </div>
            <div class="border-t border-ink-panel2 bg-ink-panel px-5 py-4 sm:border-0 sm:bg-transparent">
              <p class="text-sm text-parchment-dim">
                <span class="mb-1 block text-[11px] uppercase tracking-wide sm:hidden">
                  {gettext("Conventional software")}
                </span>
                {them}
              </p>
            </div>
            <div class="border-t border-ink-panel2 bg-paprika/5 px-5 py-4 sm:border-0">
              <p class="flex items-start gap-2.5 text-sm text-parchment">
                <.check_icon class="mt-0.5 h-4 w-4 shrink-0 text-basil-soft" />
                {us}
              </p>
            </div>
          </div>
        </div>

        <p class="mt-10 max-w-xl text-sm text-parchment-dim">
          {gettext(
            "The schedule and the records are table stakes. The evidence engine is why you switch."
          )}
        </p>
      </div>
    </section>
    """
  end

  # ── 6. Pricing ──────────────────────────────────────────────────────────────

  attr :current_language, :string, required: true
  attr :pro_trial_days, :integer, required: true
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
      class="scroll-mt-24 border-t border-ink-panel2 bg-ink-panel py-20 sm:py-24"
      aria-labelledby="pricing-heading"
    >
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <div class="mb-12 text-center">
          <p class="mb-3 text-xs font-semibold uppercase tracking-widest text-basil">
            {gettext("Pricing")}
          </p>
          <h2
            id="pricing-heading"
            class="font-display text-4xl font-medium text-parchment sm:text-5xl"
          >
            {gettext("Nutritionists work on Pro.")}
          </h2>
          <p class="mt-3 text-parchment-dim">
            {gettext("Your clients can stay on Free for as long as they like.")}
          </p>
        </div>

        <div class="grid grid-cols-1 items-start gap-6 md:grid-cols-3">
          <.plan_card
            name={gettext("Free")}
            audience={gettext("For your clients")}
            price="€0"
            note={gettext("No credit card required")}
            features={free_features(@free_meal_plans, @free_recipe_generations)}
            cta_label={gettext("Create a free account")}
            cta_href="/register"
          />
          <.plan_card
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
            name="Pro"
            audience={gettext("For nutritionists")}
            price={@pro_price}
            note={pro_note(@pro_trial_days, @pro_yearly_price)}
            featured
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
            cta_label={gettext("Start Pro")}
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
    <div class={[
      "rounded-2xl bg-ink p-6",
      if(@featured,
        do: "border-2 border-paprika shadow-xl shadow-black/30",
        else: "border border-ink-panel2"
      )
    ]}>
      <h3 class="font-display text-xl font-medium text-parchment">{@name}</h3>
      <p class={["mt-0.5 text-xs", if(@featured, do: "text-paprika-soft", else: "text-parchment-dim")]}>
        {@audience}
      </p>
      <div class="mt-4 flex items-baseline gap-1">
        <span class="font-display text-4xl text-parchment [font-variant-numeric:tabular-nums]">
          {@price}
        </span>
        <span class="text-sm text-parchment-dim">{gettext("/month")}</span>
      </div>
      <p class="mt-1 text-xs text-parchment-dim">{@note}</p>
      <ul class="my-6 space-y-2.5 text-sm">
        <li :for={feature <- @features} class="flex items-start gap-2 text-parchment">
          <.check_icon class="mt-0.5 h-3.5 w-3.5 shrink-0 text-basil-soft" />
          {feature}
        </li>
      </ul>
      <a
        href={@cta_href}
        class={[
          "block w-full rounded-lg py-2.5 text-center text-sm transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika",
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

  # The free tier's AI allowances are listed only when the code grants them.
  defp free_features(free_meal_plans, free_recipe_generations) do
    [
      gettext("Nutrition tracking across 168 nutrients"),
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

  # ── Closing call to action ──────────────────────────────────────────────────

  attr :pro_trial_days, :integer, required: true
  attr :pro_price, :string, required: true

  defp closing(assigns) do
    ~H"""
    <section class="py-20 sm:py-24" aria-labelledby="cta-heading">
      <div class="mx-auto max-w-2xl px-4 text-center sm:px-6">
        <h2 id="cta-heading" class="font-display text-4xl font-medium text-parchment sm:text-5xl">
          {gettext("Build a practice that's unmistakably yours.")}
        </h2>
        <p class="mt-4 text-parchment-dim">
          {gettext("Create your account, then start Pro to open your profile and workspace.")}
          {pro_terms(@pro_trial_days, @pro_price)}
        </p>
        <a href="/register?plan=pro" class={["mt-8 inline-block", primary_button_class()]}>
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
            class="flex flex-wrap justify-center gap-x-6 gap-y-3 text-sm text-parchment-dim"
            aria-label={gettext("Footer navigation")}
          >
            <a href={"/#{@current_language}/browse"} class="transition-colors hover:text-parchment">
              {gettext("Browse")}
            </a>
            <a
              href={"/#{@current_language}/nutritionists"}
              class="transition-colors hover:text-parchment"
            >
              {gettext("Nutritionists")}
            </a>
            <a href="#pricing" class="transition-colors hover:text-parchment">
              {gettext("Pricing")}
            </a>
            <a href={"/#{@current_language}/about"} class="transition-colors hover:text-parchment">
              {gettext("About")}
            </a>
            <a
              href={"/#{@current_language}/methodology"}
              class="transition-colors hover:text-parchment"
            >
              {gettext("How our data works")}
            </a>
            <a href="/privacy_policy" class="transition-colors hover:text-parchment">
              {gettext("Privacy")}
            </a>
            <a href="/terms" class="transition-colors hover:text-parchment">
              {gettext("Terms")}
            </a>
            <a href="/cookies" class="transition-colors hover:text-parchment">
              {gettext("Cookies")}
            </a>
            <a href="/legal" class="transition-colors hover:text-parchment">
              {gettext("Legal Notice")}
            </a>
            <a
              href={MehungryWeb.AppLinks.android_url("landing_footer")}
              target="_blank"
              rel="noopener"
              class="transition-colors hover:text-parchment"
            >
              {gettext("Android app")}
            </a>
            <a href={"/#{@current_language}/feedback"} class="transition-colors hover:text-parchment">
              {gettext("Feedback")}
            </a>
          </nav>
        </div>
        <div class="mt-8 flex flex-col items-center gap-4 border-t border-ink-panel2 pt-6 text-center text-xs text-parchment-dim/70">
          <.language_switch current_language={@current_language} />
          <p>
            {gettext("© 2026 M3Hungry. Nutrition data from USDA FoodData Central.")}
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
      "rounded-lg bg-paprika px-8 py-3 text-center text-base font-bold text-ink shadow-lg shadow-black/30 transition-colors hover:bg-paprika-soft focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-parchment"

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
