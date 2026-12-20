defmodule MehungryWeb.LayoutView do
  use MehungryWeb, :html
  alias Phoenix.LiveView.JS
  alias MehungryWeb.SvgComponents

  embed_templates("templates/*")
  embed_templates("templates/menu/*")

  def get_main_content_container_class(_conn) do
    "main-content-container"
  end

  @doc """
  Whether to show the first-visit language chooser to an unrecognized visitor.

  Shown only on public live surfaces when **all** hold: not logged in, the
  visitor has not already picked a language this session, the page is not
  already in the language the browser asks for (`Accept-Language`, marked by
  `SetLocale` as `"locale_from_browser"` — 9-B), the request URL
  carries no explicit `/:locale` prefix (a bare entry — a prefixed URL already
  expresses a language) *or* the visitor was sent to a prefixed URL by `/` on a
  guessed locale (`:offer_language_choice`), and a supported locale is in play (nil on the
  English-only admin/nutritionist surfaces, which never prompt).
  """
  def show_language_chooser?(assigns) do
    is_nil(assigns[:current_user]) and
      assigns[:locale_selected] != true and
      assigns[:locale_from_browser] != true and
      (assigns[:url_locale_present] != true or assigns[:offer_language_choice] == true) and
      MehungryWeb.Locale.supported?(assigns[:locale])
  end

  @doc """
  First-visit language selection modal for unrecognized visitors.

  Each option is a real anchor to `/users/language/:lang` (the existing public
  switcher, which persists the choice + swaps the current path's locale prefix),
  so it works without JS and stays crawlable. `return_to` is bound client-side
  to the current path so the visitor lands back on the same page in their
  chosen language even when the `Referer` header is stripped. A client-side
  `localStorage` flag keeps a dismissed/chosen chooser from reappearing on
  subsequent bare navigations within the browser.
  """
  attr(:current_user, :any, default: nil)
  attr(:locale, :string, default: nil)
  attr(:locale_selected, :boolean, default: false)
  attr(:url_locale_present, :boolean, default: false)
  attr(:offer_language_choice, :boolean, default: false)
  attr(:locale_from_browser, :boolean, default: false)

  attr(:variant, :atom,
    default: :dialog,
    doc:
      ":dialog (full screen) or :banner — a strip at the top in the page flow that " <>
        "covers nothing (public nutritionist pages, 6-G: a visitor from Google saw a wall first)"
  )

  def language_chooser(%{variant: :banner} = assigns) do
    ~H"""
    <div
      :if={show_language_chooser?(assigns)}
      id="language-chooser"
      x-data="{ open: !window.localStorage.getItem('langChosen'), choose() { window.localStorage.setItem('langChosen', '1') } }"
      x-show="open"
      x-cloak
      role="region"
      aria-label="Language / Γλώσσα"
      class="border-b border-line bg-ink-panel2/60"
    >
      <div class="mx-auto flex max-w-6xl flex-wrap items-center gap-x-3 gap-y-1 px-4 py-2 text-sm">
        <span class="text-parchment-dim">Read in · Διαβάστε στα</span>
        <a
          href="/users/language/en"
          x-bind:href="'/users/language/en?return_to=' + encodeURIComponent(window.location.pathname + window.location.search)"
          @click="choose()"
          lang="en"
          class="font-semibold text-paprika hover:underline"
        >
          English
        </a>
        <a
          href="/users/language/el"
          x-bind:href="'/users/language/el?return_to=' + encodeURIComponent(window.location.pathname + window.location.search)"
          @click="choose()"
          lang="el"
          class="font-semibold text-paprika hover:underline"
        >
          Ελληνικά
        </a>
        <button
          type="button"
          @click="choose(); open = false"
          aria-label="Close / Κλείσιμο"
          class="ml-auto rounded p-1 text-parchment-dim hover:text-parchment"
        >
          <.icon name="hero-x-mark" class="h-4 w-4" />
        </button>
      </div>
    </div>
    """
  end

  def language_chooser(assigns) do
    ~H"""
    <div
      :if={show_language_chooser?(assigns)}
      id="language-chooser"
      x-data="{ open: !window.localStorage.getItem('langChosen'), choose() { window.localStorage.setItem('langChosen', '1') } }"
      x-show="open"
      x-cloak
      role="dialog"
      aria-modal="true"
      aria-label="Choose your language"
      class="fixed inset-0 z-[60] flex items-center justify-center bg-ink/80 backdrop-blur-sm px-4"
    >
      <div class="relative w-full max-w-sm rounded-2xl border border-ink-panel2 bg-ink-panel p-6 shadow-2xl text-center">
        <button
          type="button"
          @click="choose(); open = false"
          aria-label="Close"
          class="absolute right-4 top-4 text-parchment-dim hover:text-parchment transition-colors"
        >
          <.icon name="hero-x-mark" class="h-5 w-5" />
        </button>

        <div class="mb-1 text-3xl">🍅</div>
        <h2 class="text-lg font-semibold text-parchment">Choose your language</h2>
        <p class="mt-1 text-sm text-parchment-dim">Επιλέξτε τη γλώσσα σας</p>

        <div class="mt-5 grid grid-cols-2 gap-3">
          <a
            href="/users/language/en"
            x-bind:href="'/users/language/en?return_to=' + encodeURIComponent(window.location.pathname + window.location.search)"
            @click="choose()"
            class="flex flex-col items-center gap-1 rounded-xl border border-ink-panel2 bg-ink px-4 py-4 text-parchment hover:border-paprika hover:bg-ink-panel2 transition-colors"
          >
            <span class="text-2xl">🇬🇧</span>
            <span class="text-sm font-semibold">English</span>
          </a>
          <a
            href="/users/language/el"
            x-bind:href="'/users/language/el?return_to=' + encodeURIComponent(window.location.pathname + window.location.search)"
            @click="choose()"
            class="flex flex-col items-center gap-1 rounded-xl border border-ink-panel2 bg-ink px-4 py-4 text-parchment hover:border-paprika hover:bg-ink-panel2 transition-colors"
          >
            <span class="text-2xl">🇬🇷</span>
            <span class="text-sm font-semibold">Ελληνικά</span>
          </a>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Whether the cookie banner is on this page: consent not yet given, and not the
  nutritionist workspace.
  """
  def cookie_banner_shown?(conn) do
    conn.assigns[:cookie_consent] == :pending and not workspace_path?(conn.request_path)
  end

  # The nutritionist workspace — not the public `/nutritionists` directory and
  # profiles, which a plain `starts_with?("/nutritionist")` also caught (6-G).
  defp workspace_path?(path),
    do: path == "/nutritionist" or String.starts_with?(path, "/nutritionist/")

  attr(:conn, :any, required: true)

  @doc """
  Empty block as tall as the fixed cookie banner, placed after the page content
  so a page that only just fills the screen (register, log in) can be scrolled
  until its last link is clear of the banner.
  """
  def cookie_consent_spacer(assigns) do
    ~H"""
    <div
      :if={cookie_banner_shown?(@conn)}
      id="cookie-consent-spacer"
      class="h-44 sm:h-20"
      aria-hidden="true"
    >
    </div>
    """
  end

  attr(:conn, :any, required: true)

  def cookie_consent_banner(assigns) do
    ~H"""
    <%= if cookie_banner_shown?(@conn) do %>
      <div
        id="cookie-consent-banner"
        role="dialog"
        aria-label="Cookie consent"
        class="fixed bottom-0 left-0 right-0 z-50 flex flex-col gap-2 border-t border-ink-panel2 bg-ink-panel/95 px-4 py-3 backdrop-blur-sm sm:flex-row sm:items-center sm:justify-between sm:gap-3 sm:px-8 sm:py-4"
      >
        <p class="text-xs sm:text-sm text-parchment-dim">
          {gettext(
            "We use cookies to keep you logged in, to understand how the site is used, and to measure which of our ads work."
          )}
          <a href="/cookies" class="ml-1 text-parchment underline hover:text-paprika-soft">
            {gettext("Cookie Policy")}
          </a>
        </p>
        <div class="flex shrink-0 gap-3 [&>form]:flex-1 sm:[&>form]:flex-none [&_button]:w-full">
          <form action="/cookie-consent/decline" method="post">
            <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
            <button
              type="submit"
              class="rounded-md border border-parchment-dim/40 px-4 py-2 text-sm font-medium text-parchment transition-colors hover:border-parchment focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika"
            >
              {gettext("Decline")}
            </button>
          </form>
          <form action="/cookie-consent/accept" method="post">
            <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
            <button
              type="submit"
              class="rounded-md border border-parchment bg-parchment px-4 py-2 text-sm font-semibold text-ink transition-colors hover:bg-white focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika"
            >
              {gettext("Accept")}
            </button>
          </form>
        </div>
      </div>
      <%!-- The banner's height as --cookie-banner-h, so bars fixed to the
           bottom (the profile's Book bar on a phone, 6-G) sit above it. --%>
      <script>
        (function () {
          var el = document.getElementById("cookie-consent-banner");
          if (!el) return;
          // On a phone the app's bottom nav stays usable: the banner sits on
          // top of it, not over it (8-E).
          var nav = document.getElementById("nav_bar_mobile");
          var set = function () {
            // (offsetParent is always null for a fixed element: measure instead.)
            var navH = nav && getComputedStyle(nav).display !== "none" ? nav.getBoundingClientRect().height : 0;
            el.style.bottom = navH + "px";
            // The page can scroll its last line clear of the banner.
            var spacer = document.getElementById("cookie-consent-spacer");
            if (spacer) spacer.style.height = el.offsetHeight + navH + 16 + "px";
            document.documentElement.style.setProperty("--cookie-banner-h", el.offsetHeight + navH + "px");
          };
          set();
          window.addEventListener("resize", set);
          if (window.ResizeObserver) new ResizeObserver(set).observe(el);
        })();
      </script>
    <% end %>
    """
  end

  attr(:current_user, :any)
  attr(:current_language, :string, default: "en")
  attr(:inner_content, :any, default: nil)

  def get_menu(assigns) do
    ~H"""
    <.main_menu
      current_user={@current_user}
      current_language={@current_language}
      inner_content={@inner_content}
    />
    <.mobile_menu current_user={@current_user} current_language={@current_language} />
    <a
      href={"/#{@current_language || MehungryWeb.Locale.default()}/feedback"}
      aria-label={gettext("Feedback")}
      title={gettext("Feedback")}
      class="md:hidden fixed bottom-20 right-3 z-50 flex items-center justify-center w-11 h-11 rounded-full bg-ink-panel2 text-parchment shadow-lg hover:bg-ink-panel2 transition-colors"
    >
      <.icon name="hero-chat-bubble-left-ellipsis" class="h-5 w-5" />
    </a>
    """
  end

  def sidebar_nav_links(assigns) do
    ~H"""
    <div x-data="{ open: false }">
      <!-- Mobile top bar: the discoverable menu affordance on small screens.
           The sidebar itself lives in the root layout (outside the LiveView DOM),
           so the open/close toggle uses Alpine — phx-click/JS would never fire here. -->
      <header class="md:hidden fixed top-0 inset-x-0 z-40 flex items-center justify-between h-14 px-4 bg-ink border-b border-ink-panel2/60">
        <a href="/" class="block w-28">
          {SvgComponents.get_logo(%{id: "admin-topbar"})}
        </a>
        <button
          type="button"
          @click="open = true"
          aria-label="Open admin menu"
          class="flex items-center gap-2 py-2 pl-3 pr-2 -mr-2 rounded-lg text-parchment hover:bg-ink-panel transition"
        >
          <span class="text-sm font-semibold">Admin</span>
          <svg class="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path
              stroke-linecap="round"
              stroke-linejoin="round"
              stroke-width="2"
              d="M4 6h16M4 12h16M4 18h16"
            />
          </svg>
        </button>
      </header>

      <!-- Backdrop (mobile only; desktop sidebar is persistent) -->
      <div
        x-show="open"
        x-transition.opacity
        @click="open = false"
        class="md:hidden fixed inset-0 bg-black/50 z-40"
        x-cloak
      />

      <!-- Sidebar: persistent on desktop, slide-in drawer on mobile.
           The slide transform is driven by the #nav_bar_admin CSS rules
           (which beat Tailwind's utility specificity); Alpine toggles .open. -->
      <nav
        id="nav_bar_admin"
        x-bind:class="{ 'open': open }"
        class="fixed top-0 left-0 h-full w-64 bg-ink border-r border-ink-panel2/60 z-50 flex flex-col shadow-2xl transition-transform duration-300"
      >
        <!-- Logo -->
        <div class="flex items-center justify-between px-5 py-5 border-b border-ink-panel2/60">
          <a href="/" class="block w-32">
            {SvgComponents.get_logo(%{id: "admin-sidebar"})}
          </a>
          <button
            type="button"
            class="md:hidden p-1.5 rounded-lg text-parchment-dim hover:text-parchment hover:bg-ink-panel transition"
            @click="open = false"
            aria-label="Close admin menu"
          >
            <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                stroke-width="2"
                d="M6 18L18 6M6 6l12 12"
              />
            </svg>
          </button>
        </div>

        <!-- Label -->
        <div class="px-5 py-3">
          <span class="text-xs font-semibold text-parchment-dim uppercase tracking-wider">Admin Panel</span>
        </div>

        <!-- Nav links (tapping one closes the drawer on mobile) -->
        <div class="flex-1 px-3 space-y-1 overflow-y-auto" @click="open = false">
          <.admin_link href="/professional/analytics" icon="hero-chart-bar" label="Analytics" />
          <.admin_link href="/professional/users" icon="hero-users" label="Users" />
          <.admin_link href="/professional/recipes" icon="hero-book-open" label="Recipes" />
          <.admin_link href="/professional/ingredients" icon="hero-beaker" label="Ingredients" />
          <.admin_link href="/professional/measurement_units" icon="hero-scale" label="Units" />
          <.admin_link
            href="/professional/onboarding-questions/user"
            icon="hero-queue-list"
            label="Onboarding Qs"
          />
          <.admin_link href="/professional/languages" icon="hero-language" label="Languages" />
          <.admin_link href="/professional/translations" icon="hero-globe-alt" label="Translations" />
          <.admin_link href="/professional/files" icon="hero-folder-open" label="Files" />
          <.admin_link
            href="/professional/feedback"
            icon="hero-chat-bubble-left-ellipsis"
            label="Feedback"
          />
          <.admin_link
            href="/professional/moderation"
            icon="hero-flag"
            label="Moderation"
            badge={Mehungry.Moderation.open_report_count()}
          />
          <.admin_link href="/professional/ai-bot" icon="hero-cpu-chip" label="AI Bot" />
          <.admin_link
            href="/professional/android-beta"
            icon="hero-device-phone-mobile"
            label="Android Beta"
          />
          <.admin_link
            href="/professional/nutritionist-waitlist"
            icon="hero-user-group"
            label="Nutritionist waitlist"
            badge={Mehungry.NutritionistWaitlist.waiting_count()}
          />
          <.admin_link
            href="/professional/taxonomy/review"
            icon="hero-rectangle-stack"
            label="Taxonomy"
          />
          <.admin_link
            href="/professional/recipe-meal-roles"
            icon="hero-tag"
            label="Meal roles"
          />
          <.admin_link
            href="/professional/recipe-times"
            icon="hero-clock"
            label="Recipe times"
          />
          <.admin_link
            href="/professional/reference-dishes"
            icon="hero-book-open"
            label="Greek dishes"
          />
          <.admin_link
            href="/professional/snack-nuts"
            icon="hero-sparkles"
            label="Snack foods"
          />
          <.admin_link
            href="/professional/preference-foods"
            icon="hero-hand-thumb-up"
            label="Preference foods"
          />
          <.admin_link href="/professional/health" icon="hero-heart" label="Health" />
          <.admin_link
            href="/professional/ingredients/reconciliation"
            icon="hero-arrow-path"
            label="Reconcile"
          />
          <.admin_link
            href="/professional/usda-schema"
            icon="hero-squares-2x2"
            label="USDA Schema"
          />
          <.admin_link
            href="/professional/compound-pipeline"
            icon="hero-document-magnifying-glass"
            label="Fact mining"
          />
          <.admin_link
            href="/professional/species-enrichment"
            icon="hero-sparkles"
            label="Species enrichment"
          />
          <.admin_link
            href="/professional/seasonality"
            icon="hero-calendar-days"
            label="Seasonality"
          />
        </div>

        <!-- Footer -->
        <div class="px-5 py-4 border-t border-ink-panel2/60">
          <a
            href="/"
            class="flex items-center gap-2 text-parchment-dim hover:text-parchment text-sm transition"
          >
            <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                stroke-width="2"
                d="M10 19l-7-7m0 0l7-7m-7 7h18"
              />
            </svg>
            Back to app
          </a>
        </div>
      </nav>
    </div>
    """
  end

  # The phone menu: the sidebar slides in over a backdrop. Opening moves focus
  # into it; Esc, the backdrop and the close button shut it.
  defp open_nutritionist_nav do
    JS.add_class("open", to: "#nav_bar_nutritionist")
    |> JS.remove_class("hidden", to: "#nutritionist_backdrop")
    |> JS.set_attribute({"aria-expanded", "true"}, to: "#nutritionist_menu_button")
    |> JS.focus_first(to: "#nav_bar_nutritionist")
  end

  defp close_nutritionist_nav do
    JS.remove_class("open", to: "#nav_bar_nutritionist")
    |> JS.add_class("hidden", to: "#nutritionist_backdrop")
    |> JS.set_attribute({"aria-expanded", "false"}, to: "#nutritionist_menu_button")
  end

  attr(:nav_path, :string, default: nil)

  @doc """
  The phone's top app bar (below `md`): the menu button and the current
  section's name. From `md` up the sidebar is always visible instead.
  """
  def nutritionist_topbar(assigns) do
    ~H"""
    <header class="workspace-nav md:hidden sticky top-0 z-30 flex items-center gap-3 px-3 h-14 bg-ink-panel text-parchment border-b border-ink-panel2">
      <button
        id="nutritionist_menu_button"
        type="button"
        aria-label={gettext("Open menu")}
        aria-controls="nav_bar_nutritionist"
        aria-expanded="false"
        class="p-2 -ml-1 rounded-lg text-parchment hover:bg-ink-panel2 transition"
        phx-click={open_nutritionist_nav()}
      >
        <.icon name="hero-bars-3" class="w-6 h-6" />
      </button>
      <span class="flex-1 min-w-0 truncate font-semibold text-parchment">
        {MehungryWeb.NutritionistNav.active_label(@nav_path)}
      </span>
    </header>
    """
  end

  attr(:current_user, :any, default: nil)
  attr(:nav_path, :string, default: nil)
  attr(:badges, :map, default: nil, doc: "%{unread, pending} from NutritionistAuthLive")

  @doc """
  The phone's bottom tab bar (worklist 5-K): Today, Schedule, Clients,
  Messages, and More, which opens the full sidebar.
  """
  def nutritionist_tabbar(assigns) do
    assigns =
      assigns
      |> assign(:tabs, MehungryWeb.NutritionistNav.tabs())
      |> assign(:active, MehungryWeb.NutritionistNav.active_href(assigns.nav_path))
      |> assign(:badges, assigns.badges || %{})

    ~H"""
    <nav
      id="nutritionist_tabbar"
      aria-label={gettext("Main")}
      class="workspace-nav md:hidden fixed inset-x-0 bottom-0 z-30 grid grid-cols-5 border-t border-ink-panel2 bg-ink-panel text-parchment pb-[env(safe-area-inset-bottom)]"
    >
      <.link
        :for={tab <- @tabs}
        navigate={tab.href}
        aria-current={tab.href == @active && "page"}
        class={[
          "relative flex flex-col items-center gap-0.5 py-2 text-xs font-medium",
          if(tab.href == @active, do: "text-paprika", else: "text-parchment-dim")
        ]}
      >
        <.icon name={tab.icon} class="w-5 h-5" />
        <span>{tab.label}</span>
        <span
          :if={Map.get(@badges, tab.badge, 0) > 0}
          class="absolute top-1 right-1/4 min-w-5 rounded-full bg-paprika px-1 text-xs font-bold text-ink tabular-nums"
        >
          {Map.get(@badges, tab.badge)}
        </span>
      </.link>
      <button
        type="button"
        id="nutritionist_more_button"
        aria-controls="nav_bar_nutritionist"
        class="flex flex-col items-center gap-0.5 py-2 text-xs font-medium text-parchment-dim"
        phx-click={open_nutritionist_nav()}
      >
        <.icon name="hero-ellipsis-horizontal" class="w-5 h-5" />
        <span>{gettext("More")}</span>
      </button>
    </nav>
    """
  end

  attr(:current_user, :any, default: nil)
  attr(:current_language, :string, default: "en")
  attr(:nav_path, :string, default: nil)
  attr(:badges, :map, default: nil, doc: "%{unread, pending} from NutritionistAuthLive")

  def nutritionist_sidebar(assigns) do
    assigns =
      assigns
      |> assign(:entries, MehungryWeb.NutritionistNav.entries())
      |> assign(:active, MehungryWeb.NutritionistNav.active_href(assigns.nav_path))
      |> assign(:badges, assigns.badges || %{})

    ~H"""
    <!-- Backdrop (phone) -->
    <div
      id="nutritionist_backdrop"
      class="fixed inset-0 bg-black/50 z-40 hidden md:hidden"
      phx-click={close_nutritionist_nav()}
    />

    <!-- Sidebar -->
    <nav
      id="nav_bar_nutritionist"
      aria-label={gettext("Workspace")}
      class="workspace-nav fixed top-0 left-0 h-full w-64 bg-ink-panel text-parchment border-r border-ink-panel2 z-50 flex flex-col [&.open]:shadow-2xl transition-transform duration-300 -translate-x-full md:translate-x-0"
      phx-window-keydown={close_nutritionist_nav()}
      phx-key="Escape"
    >
      <div class="flex items-center justify-between px-5 py-5 border-b border-ink-panel2">
        <.link
          navigate="/nutritionist"
          class="block w-32"
          style="--logo-text-color: rgb(var(--c-parchment)); --logo-tagline-color: transparent;"
        >
          {SvgComponents.get_logo(%{id: "nutritionist-sidebar"})}
        </.link>
        <button
          type="button"
          aria-label={gettext("Close menu")}
          class="md:hidden p-1.5 rounded-lg text-parchment-dim hover:text-parchment hover:bg-ink-panel2 transition"
          phx-click={close_nutritionist_nav() |> JS.focus(to: "#nutritionist_menu_button")}
        >
          <.icon name="hero-x-mark" class="w-5 h-5" />
        </button>
      </div>

      <div class="flex-1 px-3 py-3 space-y-4 overflow-y-auto">
        <%!-- Worklist 7-G: pages with their sub-pages indented beneath, then
             two headings. Nothing folds away. --%>
        <ul class="space-y-0.5">
          <li :for={entry <- @entries}>
            <%= if Map.has_key?(entry, :group) do %>
              <section
                class="pt-2"
                id={"nav-group-#{entry.icon}"}
                aria-labelledby={"nav-group-#{entry.icon}-label"}
              >
                <h2
                  id={"nav-group-#{entry.icon}-label"}
                  class="px-3 pb-1 text-xs font-semibold text-parchment-dim"
                >
                  {entry.group}
                </h2>
                <ul class="space-y-0.5">
                  <li :for={item <- entry.items}>
                    <.nutritionist_link
                      href={item.href}
                      icon={item.icon}
                      label={item.label}
                      active={item.href == @active}
                      badge={Map.get(@badges, item.badge, 0)}
                    />
                  </li>
                </ul>
              </section>
            <% else %>
              <.nutritionist_link
                href={entry.href}
                icon={entry.icon}
                label={entry.label}
                active={entry.href == @active}
                badge={Map.get(@badges, entry.badge, 0)}
              />
              <ul :if={entry.children != []} class="mt-0.5 space-y-0.5 pl-8">
                <li :for={child <- entry.children}>
                  <.nutritionist_link
                    href={child.href}
                    label={child.label}
                    active={child.href == @active}
                    badge={Map.get(@badges, child.badge, 0)}
                  />
                </li>
              </ul>
            <% end %>
          </li>
        </ul>
      </div>

      <div class="px-5 py-4 border-t border-ink-panel2 space-y-3">
        <div class="flex items-center gap-2">
          <.theme_toggle />
          <%!-- Compact density (worklist 3-B): assets/js/theme.js --%>
          <button
            type="button"
            data-density-toggle
            aria-pressed="false"
            aria-label={gettext("Compact layout")}
            title={gettext("Compact layout")}
            class="inline-flex h-9 w-9 flex-shrink-0 items-center justify-center rounded-full text-parchment-dim transition-colors hover:bg-ink-panel2 hover:text-parchment aria-pressed:bg-ink-panel2 aria-pressed:text-parchment"
          >
            <.icon name="hero-arrows-pointing-in" class="w-5 h-5" />
          </button>
          <div class="flex-1 flex items-center justify-center gap-1 bg-ink-panel2 rounded-full p-0.5">
            <a
              href="/users/language/en"
              onclick="this.href = '/users/language/en?return_to=' + encodeURIComponent(location.pathname + location.search)"
              class={"flex-1 text-center px-2 py-2 rounded-full text-xs font-semibold transition-colors #{if @current_language == "en", do: "bg-parchment text-ink", else: "text-parchment-dim hover:text-parchment"}"}
            >
              EN
            </a>
            <a
              href="/users/language/el"
              onclick="this.href = '/users/language/el?return_to=' + encodeURIComponent(location.pathname + location.search)"
              class={"flex-1 text-center px-2 py-2 rounded-full text-xs font-semibold transition-colors #{if @current_language == "el", do: "bg-parchment text-ink", else: "text-parchment-dim hover:text-parchment"}"}
            >
              ΕΛ
            </a>
          </div>
        </div>
        <div class="flex flex-wrap items-center justify-between gap-2 text-sm">
          <a
            :if={password_account?(@current_user)}
            href="/users/settings"
            id="nav-account"
            class="inline-flex items-center gap-2 text-parchment-dim hover:text-parchment transition"
          >
            <.icon name="hero-user-circle" class="w-4 h-4" />
            {gettext("Account")}
          </a>
          <a
            href={MehungryWeb.Tutorials.playlist_url(Gettext.get_locale(MehungryWeb.Gettext))}
            id="nav-tutorials"
            target="_blank"
            rel="noopener"
            class="inline-flex items-center gap-2 text-parchment-dim hover:text-parchment transition"
          >
            <.icon name="hero-play-circle" class="w-4 h-4" />
            {gettext("Tutorials")}
          </a>
          <a
            href="/home"
            id="nav-consumer-site"
            class="inline-flex items-center gap-2 text-parchment-dim hover:text-parchment transition"
          >
            {gettext("Consumer site")}
            <.icon name="hero-arrow-top-right-on-square" class="w-4 h-4" />
          </a>
        </div>
      </div>
    </nav>
    """
  end

  # The Account page (email / password) is only for accounts with a password: a
  # Google or Facebook login has none, its email is managed there.
  defp password_account?(%{hashed_password: hp}), do: is_binary(hp)
  defp password_account?(_), do: false

  attr(:href, :string, required: true)
  attr(:icon, :string, default: nil, doc: "nil for a sub-page, indented under its page")
  attr(:label, :string, required: true)
  attr(:active, :boolean, default: false)
  attr(:badge, :integer, default: 0)

  defp nutritionist_link(assigns) do
    ~H"""
    <.link
      navigate={@href}
      aria-current={@active && "page"}
      class={[
        "flex items-center gap-3 px-3 rounded-r-lg border-l-[3px] transition-colors text-sm font-medium",
        if(@icon, do: "py-2", else: "py-1.5"),
        if(@active,
          do: "bg-ink-panel2 text-parchment border-paprika",
          else: "border-transparent text-parchment-dim hover:text-parchment hover:bg-ink-panel2"
        )
      ]}
    >
      <.icon
        :if={@icon}
        name={@icon}
        class={"w-5 h-5 flex-shrink-0 #{if @active, do: "text-paprika"}"}
      />
      {@label}
      <span
        :if={@badge > 0}
        class="ml-auto min-w-5 h-5 px-1.5 inline-flex items-center justify-center rounded-full bg-status-crit text-white text-xs font-bold tabular-nums"
      >
        {@badge}<span class="sr-only">{gettext("new")}</span>
      </span>
    </.link>
    """
  end

  attr(:href, :string, required: true)
  attr(:icon, :string, required: true)
  attr(:label, :string, required: true)
  attr(:badge, :integer, default: 0)

  defp admin_link(assigns) do
    ~H"""
    <a
      href={@href}
      class="flex items-center gap-3 px-3 py-2.5 rounded-lg text-parchment hover:text-parchment hover:bg-ink-panel transition text-sm font-medium group"
    >
      <.icon
        name={@icon}
        class="w-5 h-5 text-parchment-dim group-hover:text-paprika-soft transition flex-shrink-0"
      />
      {@label}
      <span
        :if={@badge > 0}
        class="ml-auto text-xs font-semibold bg-paprika text-white px-2 py-0.5 rounded-full"
      >
        {@badge}
      </span>
    </a>
    """
  end
end
