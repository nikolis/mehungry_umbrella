defmodule MehungryWeb.LandingComponents do
  @moduledoc """
  The shared building blocks of the public landing pages:

    * `/welcome` — `MehungryWeb.LandingLive`, the neutral front door;
    * `/for-nutritionists` — `MehungryWeb.ForNutritionistsLive`;
    * `/eat-well` — `MehungryWeb.SelfGuidedLive`.

  Same visual system everywhere: the `LandingScroll` hook (`assets/js/hooks.js`)
  drives reveals (`data-reveal`), pinned sequences (`data-track="pin"`) and the
  lighting-up statement (`data-track="words"`); the styles live in
  `assets/css/landing.css`. The dead render is always the complete page.
  """
  use Phoenix.Component
  use Gettext, backend: MehungryWeb.Gettext

  import MehungryWeb.SvgComponents, only: [get_logo: 1]

  import MehungryWeb.CoreComponents,
    only: [google_play_trademark: 1, app_store_trademark: 1, theme_toggle: 1]

  @plate_r 176

  # ── Buttons ─────────────────────────────────────────────────────────────────

  def primary_button_class,
    do:
      "rounded-full bg-paprika px-8 py-3.5 text-center text-base font-bold text-ink shadow-lg shadow-black/30 transition-colors hover:bg-paprika-soft focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-parchment"

  def secondary_button_class,
    do:
      "rounded-full border border-parchment/25 px-8 py-3.5 text-center text-base font-semibold text-parchment transition-colors hover:border-parchment hover:bg-parchment hover:text-ink focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-parchment"

  defp nav_link_class,
    do:
      "text-parchment-dim transition-colors hover:text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"

  # Footer links: 44px tall so they are comfortable to tap on a phone.
  defp footer_link_class,
    do:
      "inline-flex min-h-[44px] items-center transition-colors hover:text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika"

  # ── Nav ─────────────────────────────────────────────────────────────────────

  @doc """
  The fixed top bar. `links` are `{href, label, :bar | :menu}`: `:bar` links show
  on desktop, every link shows in the phone/tablet menu. `return_path` is the
  page the language switch comes back to (without the locale prefix).
  """
  attr :current_language, :string, required: true
  attr :home_path, :string, required: true
  attr :return_path, :string, required: true
  attr :links, :list, required: true
  attr :cta_label, :string, required: true
  attr :cta_href, :string, required: true

  def site_nav(assigns) do
    ~H"""
    <nav
      class="fixed inset-x-0 top-0 z-50 h-16 border-b border-ink-panel2 bg-ink/90 backdrop-blur-md sm:h-[72px]"
      aria-label={gettext("Main navigation")}
    >
      <div class="mx-auto flex h-full max-w-6xl items-center justify-between gap-3 px-4 sm:px-6">
        <a
          href={"/#{@current_language}#{@home_path}"}
          class="contents"
          style="--logo-text-color: rgb(var(--c-parchment)); --logo-tagline-color: rgb(var(--c-parchment-dim));"
          aria-label="M3Hungry"
        >
          <%!-- The tagline is only legible at the larger size, so it shows from xl. --%>
          <.get_logo id="landing-nav" class="h-9 w-[171px] shrink-0 sm:h-11 sm:w-[209px] xl:hidden" />
          <.get_logo
            id="landing-nav-wide"
            class="hidden h-12 w-[228px] shrink-0 xl:block"
            show_tagline
          />
        </a>

        <div class="hidden items-center gap-4 whitespace-nowrap text-sm lg:flex xl:gap-6">
          <a :for={{href, label, :bar} <- @links} href={href} class={nav_link_class()}>
            {label}
          </a>
        </div>

        <div class="flex items-center gap-3">
          <.theme_toggle />
          <.language_switch
            current_language={@current_language}
            return_path={@return_path}
            class="hidden lg:flex"
          />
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
            href={@cta_href}
            class="hidden whitespace-nowrap rounded-md border border-paprika/40 px-4 py-2 text-sm font-semibold text-paprika-soft transition-colors hover:border-paprika hover:text-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika sm:block"
          >
            {@cta_label}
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
                :for={{href, label, _where} <- @links}
                href={href}
                onclick="this.closest('details').removeAttribute('open')"
                class="flex min-h-[44px] items-center rounded-lg px-3 text-sm text-parchment transition-colors hover:bg-ink-panel2"
              >
                {label}
              </a>
              <a
                href={@cta_href}
                class="mt-1 flex min-h-[44px] items-center justify-center rounded-lg bg-paprika px-3 text-sm font-bold text-ink sm:hidden"
              >
                {@cta_label}
              </a>
              <div class="mt-2 border-t border-ink-panel2 px-3 pb-1 pt-3">
                <.language_switch
                  current_language={@current_language}
                  return_path={@return_path}
                  class="flex"
                />
              </div>
            </div>
          </details>
        </div>
      </div>
    </nav>
    """
  end

  @doc """
  EN / ΕΛ switch. Plain links to the no-JS language endpoint, which stores the
  choice and redirects back to `return_path` under the new locale.
  """
  attr :current_language, :string, required: true
  attr :return_path, :string, required: true
  attr :class, :string, default: "flex"

  def language_switch(assigns) do
    ~H"""
    <div class={[@class, "items-center gap-1 text-sm"]} role="group" aria-label={gettext("Language")}>
      <a
        :for={{code, label} <- [{"en", "EN"}, {"el", "ΕΛ"}]}
        href={"/users/language/#{code}?return_to=/#{@current_language}#{@return_path}"}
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

  # ── Hero backdrop ───────────────────────────────────────────────────────────

  @doc "The concentric rings behind every hero, with the arc that draws on load."
  def hero_rings(assigns) do
    ~H"""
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
    """
  end

  # ── Story — the plate ring draws as you scroll ──────────────────────────────

  @doc """
  The pinned story sequence. `steps` are `{title, body}`; the last title is the
  turn ("This is where M3Hungry comes in.") and is set in paprika. The
  checkpoints are ordinary flowing blocks (indexable, readable without JS); the
  hook writes the scroll progress to `--p` and marks the active step.
  """
  attr :id, :string, required: true
  attr :aria_label, :string, required: true
  attr :steps, :list, required: true

  def story(assigns) do
    count = length(assigns.steps)

    assigns =
      assign(assigns,
        indexed: Enum.with_index(assigns.steps),
        count: count,
        ticks: plate_ticks(count),
        plate_r: @plate_r
      )

    ~H"""
    <section
      id={@id}
      class="lp-story relative scroll-mt-20 border-t border-ink-panel2"
      data-track="pin"
      data-steps={@count}
      aria-label={@aria_label}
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
                  :for={{_step, i} <- @indexed}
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
            :for={{{title, body}, i} <- @indexed}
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

  # One tick per story step, spaced evenly round the rim, starting at 12 o'clock.
  defp plate_ticks(count) do
    for i <- 0..(count - 1) do
      angle = -:math.pi() / 2 + 2 * :math.pi() * i / count

      {Float.round(200 + @plate_r * :math.cos(angle), 2),
       Float.round(200 + @plate_r * :math.sin(angle), 2), i}
    end
  end

  # ── Statement — the words light up as you scroll ────────────────────────────

  attr :sentence, :string, required: true

  def statement(assigns) do
    words = String.split(assigns.sentence, ~r/\s+/, trim: true)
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
          <%!-- Each word carries its own trailing space, so any text extractor
               (crawler, screen reader) reads separate words. That space is not
               drawn inside an inline-block; the visible gap is the whitespace
               between the spans, which this block layout keeps. --%>
          <%= for {word, i} <- @words do %>
            <span class="lp-word" style={"--i: #{i}"}>{word}{" "}</span>
          <% end %>
        </h2>
      </div>
    </section>
    """
  end

  # ── Benefit slide (inside a pinned `lp-benefits` track) ─────────────────────

  attr :step, :integer, required: true
  attr :id, :string, default: nil
  attr :eyebrow, :string, required: true
  attr :title, :string, required: true
  attr :title_accent, :string, default: nil
  slot :visual, required: true
  slot :inner_block, required: true

  def benefit_slide(assigns) do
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

  attr :href, :string, required: true
  slot :inner_block, required: true

  def arrow_link(assigns) do
    ~H"""
    <a
      href={@href}
      class="lp-arrow-link mt-3 inline-flex min-h-[44px] items-center gap-2 text-sm font-semibold text-paprika-soft focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-paprika"
    >
      {render_slot(@inner_block)}<span aria-hidden="true" class="lp-arrow">→</span>
    </a>
    """
  end

  # ── Pricing card ────────────────────────────────────────────────────────────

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

  def plan_card(assigns) do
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

  # ── Questions ───────────────────────────────────────────────────────────────
  # <details> so the answers open without JavaScript and stay in the crawled page.

  attr :current_language, :string, required: true
  attr :items, :list, required: true

  def faq_section(assigns) do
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

  # ── Footer ──────────────────────────────────────────────────────────────────

  attr :current_language, :string, required: true
  attr :return_path, :string, required: true

  # The page whose `#pricing` section the footer's "Pricing" link opens. The
  # nutritionist page by default; `/eat-well` points it at its own section.
  attr :pricing_path, :string, default: "/for-nutritionists"

  def site_footer(assigns) do
    ~H"""
    <footer class="border-t border-ink-panel2 bg-ink py-10" aria-label={gettext("Site footer")}>
      <div class="mx-auto max-w-6xl px-4 sm:px-6">
        <div class="flex flex-col items-center justify-between gap-6 sm:flex-row">
          <div>
            <span
              id="footer-logo-wrap"
              class="contents"
              style="--logo-text-color: rgb(var(--c-parchment)); --logo-tagline-color: rgb(var(--c-parchment-dim));"
            >
              <.get_logo id="footer-logo" class="mb-1 h-8 w-[152px]" />
            </span>
            <p class="text-xs text-parchment-dim">{gettext("Know what's on your plate.")}</p>
          </div>
          <nav
            class="flex flex-wrap justify-center gap-x-6 gap-y-0 text-sm text-parchment-dim"
            aria-label={gettext("Footer navigation")}
          >
            <a href={"/#{@current_language}/for-nutritionists"} class={footer_link_class()}>
              {gettext("For nutritionists")}
            </a>
            <a href={"/#{@current_language}#{@pricing_path}#pricing"} class={footer_link_class()}>
              {gettext("Pricing")}
            </a>
            <a href={"/#{@current_language}/eat-well"} class={footer_link_class()}>
              {gettext("Eat well")}
            </a>
            <a href={"/#{@current_language}/nutritionists"} class={footer_link_class()}>
              {gettext("Nutritionists")}
            </a>
            <a href={"/#{@current_language}/browse"} class={footer_link_class()}>
              {gettext("Browse")}
            </a>
            <a href={"/#{@current_language}/foods"} class={footer_link_class()}>
              {gettext("Foods")}
            </a>
            <a href={"/#{@current_language}/features"} class={footer_link_class()}>
              {gettext("What M3Hungry does")}
            </a>
            <a href={"/#{@current_language}/about"} class={footer_link_class()}>
              {gettext("About")}
            </a>
            <a href={"/#{@current_language}/methodology"} class={footer_link_class()}>
              {gettext("How our data works")}
            </a>
            <a href="/privacy_policy" class={footer_link_class()}>{gettext("Privacy")}</a>
            <a href="/terms" class={footer_link_class()}>{gettext("Terms")}</a>
            <a href="/cookies" class={footer_link_class()}>{gettext("Cookies")}</a>
            <a href="/legal" class={footer_link_class()}>{gettext("Legal Notice")}</a>
            <a
              href={MehungryWeb.AppLinks.android_url("landing_footer")}
              target="_blank"
              rel="noopener"
              class={footer_link_class()}
            >
              {gettext("Android app")}
            </a>
            <a
              href={MehungryWeb.AppLinks.ios_url("landing_footer")}
              target="_blank"
              rel="noopener"
              class={footer_link_class()}
            >
              {gettext("iPhone app")}
            </a>
            <a href={"/#{@current_language}/feedback"} class={footer_link_class()}>
              {gettext("Feedback")}
            </a>
          </nav>
        </div>
        <div class="mt-8 flex flex-col items-center gap-4 border-t border-ink-panel2 pt-6 text-center text-xs text-parchment-dim/70">
          <.language_switch current_language={@current_language} return_path={@return_path} />
          <p :if={MehungryWeb.SeoUrls.social_profiles() != []} class="flex flex-wrap gap-x-4">
            <a
              :for={profile <- MehungryWeb.SeoUrls.social_profiles()}
              href={profile.url}
              target="_blank"
              rel="me noopener"
              class={footer_link_class()}
            >
              {profile.name}
            </a>
          </p>
          <p>
            {gettext("© %{year} M3Hungry. Nutrition data from USDA FoodData Central.",
              year: Date.utc_today().year
            )}
            <.google_play_trademark class="mt-1 block" />
            <.app_store_trademark class="mt-1 block" />
          </p>
        </div>
      </div>
    </footer>
    """
  end

  # ── Small pieces ────────────────────────────────────────────────────────────

  attr :class, :string, default: "h-4 w-4 text-basil-soft"

  @doc "The checkmark used across feature lists."
  def check_icon(assigns) do
    ~H"""
    <svg class={@class} fill="none" stroke="currentColor" viewBox="0 0 24 24" aria-hidden="true">
      <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M5 13l4 4L19 7" />
    </svg>
    """
  end

  @doc "Sample food page card (front-door audience card, self-guided foods slide)."
  def food_card(assigns) do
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

  # ── Nutritionist profile card ───────────────────────────────────────────────
  # Falls back to an honest "your profile" template when no public nutritionist
  # exists yet, so the page never invents a person.

  attr :featured_professional, :any, required: true

  def profile_card(assigns) do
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

  @doc """
  Whether there is a public nutritionist profile to link to. The "See a live
  profile" link is rendered only then: with none, there is nothing honest to
  point at (the directory would be empty).
  """
  def live_profile?(%{slug: slug}) when is_binary(slug) and slug != "", do: true
  def live_profile?(_), do: false

  @doc "The featured nutritionist's public page (call only when `live_profile?/1`)."
  def profile_href(%{slug: slug}, lang), do: "/#{lang}/nutritionists/#{slug}"

  @doc "Label of the link to the featured nutritionist's public page."
  def profile_link_label(_), do: gettext("See a live profile")

  # ── Offers, read from the code that enforces them ───────────────────────────

  @doc """
  The Pro terms in one sentence. Advertises the free trial checkout grants a
  first-time subscriber (`Subscriptions.nutritionist_trial_length_days/0`) and
  says up front that the trial needs a card, so checkout holds no surprise.
  """
  def pro_terms(trial_days, price) when trial_days > 0,
    do:
      gettext(
        "First %{days} days free, then %{price} a month. Card required to start; cancel before then and you pay nothing.",
        days: trial_days,
        price: price
      )

  def pro_terms(_trial_days, price),
    do: gettext("Pro is %{price} a month. Cancel anytime.", price: price)

  @doc "The free tier, as the code grants it; AI allowances appear only when > 0."
  def free_features(nutrient_count, free_meal_plans, free_recipe_generations) do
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
end
