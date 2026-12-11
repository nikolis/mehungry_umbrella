defmodule MehungryWeb.PublicNutritionistLive.Show do
  @moduledoc """
  Public nutritionist profile at `/nutritionists/:slug`. The profile body is
  rendered synchronously so the disconnected ("dead") render Googlebot indexes
  carries the full bio, city and `LocalBusiness`/`Person` JSON-LD (local intent,
  e.g. "nutritionist Rethymno"). Logged-in visitors can request an open slot from
  the nutritionist's weekly availability; the nutritionist must accept before
  anything is confirmed.
  """
  use MehungryWeb, :live_view

  # Recipe save/follow/comment handlers for the created-recipes grid + reused
  # elsewhere via the RecipeDetailsComponent.
  use MehungryWeb.LiveHelpers, :hook_for_update_recipe_details_component

  alias Mehungry.MealBlueprints
  alias Mehungry.Professionals
  alias Mehungry.Users
  alias MehungryWeb.PracticeLabels
  alias MehungryWeb.RecipeComponents

  import MehungryWeb.BlueprintComponents, only: [blueprint_card: 1]

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    case Professionals.get_public_professional_by_slug(slug) do
      nil ->
        # Real 404, never a 302 to the directory: a soft-404 redirect of a dead
        # profile URL wastes crawl budget and can suppress the whole
        # /nutritionists/:slug pattern. Raising Ecto.NoResultsError renders the
        # 404 on the crawler (dead) render via Plug.Exception.
        raise Ecto.NoResultsError, queryable: Mehungry.Professionals.ProfessionalProfile

      profile ->
        {:ok,
         socket
         # Logged-out visitors have no :current_user assigned by MaybeUserAuthLive.
         |> assign_new(:current_user, fn -> nil end)
         |> assign(:profile, profile)
         |> assign(:must_be_loged_in, nil)
         |> assign(:created_recipes, Users.list_user_created_recipes(profile.user, nil))
         |> assign(:articles, Professionals.list_published_articles_for_profile(profile.id))
         |> assign(
           :blueprints,
           profile.user_id
           |> MealBlueprints.list_public_blueprints_for_user()
           |> MealBlueprints.localize_blueprints(Gettext.get_locale(MehungryWeb.Gettext))
         )
         |> assign_viewer_recipe_state()
         |> assign(:payments_enabled, Professionals.consultation_payments_enabled?())
         |> assign(:services, Professionals.list_active_services(profile.user_id))
         # Price, free intro and next free time, near the top (5-I).
         |> assign(:booking, Professionals.booking_summary(profile.user_id))
         |> assign(:resume, nil)
         |> assign(:booking_modal_id, "book-appointment-modal-public-profile-booking")
         |> assign(:viewer_tz, MehungryWeb.LocalTime.viewer_tz(socket))
         |> assign_seo(profile), layout: {MehungryWeb.LayoutView, :directory_live}}
    end
  end

  # Flash on return from Stripe Checkout (success/cancel URLs point back here).
  @impl true
  def handle_params(%{"booking" => "success"}, _uri, socket) do
    {:noreply,
     put_flash(
       socket,
       :info,
       "Your card is on hold — #{display_name(socket.assigns.profile)} will confirm by email. You're only charged once they accept."
     )}
  end

  def handle_params(%{"booking" => "cancelled"}, _uri, socket) do
    {:noreply, put_flash(socket, :error, "Payment was not completed, so no time was requested.")}
  end

  # Back from signing in with the time they picked (see the booking component's
  # `resume_choice/1`): reopen the booking on it.
  def handle_params(%{"slot" => slot} = params, _uri, socket),
    do: {:noreply, assign(socket, :resume, %{slot: slot, service: params["service"]})}

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  # The signed-in viewer's saved-recipe ids + follows drive the recipe cards'
  # save button state (the hook's save_user_recipe reads current_user_recipes).
  defp assign_viewer_recipe_state(%{assigns: %{current_user: nil}} = socket) do
    socket
    |> assign(:user_recipes, [])
    |> assign(:current_user_recipes, [])
    |> assign(:current_user_follows, [])
  end

  defp assign_viewer_recipe_state(%{assigns: %{current_user: user}} = socket) do
    saved = Users.list_user_saved_recipe_ids(user)
    follows = user |> Users.list_user_follows() |> Enum.map(& &1.follow_id)

    socket
    |> assign(:user_recipes, saved)
    |> assign(:current_user_recipes, saved)
    |> assign(:current_user_follows, follows)
  end

  @impl true
  def handle_event("keep_browsing", _params, socket) do
    {:noreply, assign(socket, :must_be_loged_in, nil)}
  end

  # The booking component fires this after a request-only booking succeeds; it
  # reloads its own slots, so nothing further is needed on the public page.
  @impl true
  def handle_info({:appointment_booked, _appt}, socket), do: {:noreply, socket}

  # The credential lines a client checks (P2-07), as `{label, value, link}`.
  # Self-declared; a register we know the public lookup for gets a link to it.
  defp credentials(profile) do
    [
      {gettext("Degree"), present(profile.degree), nil},
      {gettext("Licence to practise"), present(profile.licence_number), nil},
      registration_credential(profile)
    ]
    |> Enum.reject(fn {_label, value, _link} -> is_nil(value) end)
  end

  defp registration_credential(profile) do
    case {present(profile.registration_body), present(profile.registration_number)} do
      {nil, _} ->
        {nil, nil, nil}

      {body, nil} ->
        {gettext("Member of"), body, PracticeLabels.register_lookup_url(body)}

      {body, number} ->
        {gettext("Member of"), "#{body} · #{number}", PracticeLabels.register_lookup_url(body)}
    end
  end

  defp present(nil), do: nil

  defp present(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  # A service's price as the client will pay it. Without online payments the
  # client pays at the session, so the price says so ("pay at the practice").
  defp service_price(%{kind: "intro"}, _paid_online), do: gettext("Free")

  defp service_price(%{price_cents: cents} = service, paid_online)
       when is_integer(cents) and cents > 0 do
    amount = MehungryWeb.NumFmt.euros(cents)

    price =
      if service.kind == "package",
        do:
          gettext("%{amount} for %{count} sessions", amount: amount, count: service.session_count),
        else: amount

    if paid_online, do: price, else: gettext("%{price} · pay at the practice", price: price)
  end

  defp service_price(_service, _paid_online), do: gettext("Free")

  defp paid_online?(profile, payments_enabled),
    do: payments_enabled and Mehungry.Professionals.ProfessionalProfile.payable?(profile)

  defp display_name(profile),
    do: profile.display_name || profile.specialization || gettext("Nutritionist")

  # ── SEO ────────────────────────────────────────────────────────────────────

  defp assign_seo(socket, profile) do
    # In the page's language (5-C): the Greek profile is what Greek searches land on.
    title =
      if profile.city,
        do:
          gettext("%{name} — Nutritionist in %{city}",
            name: display_name(profile),
            city: MehungryWeb.CityNames.localize(profile.city)
          ),
        else: gettext("%{name} — Nutritionist", name: display_name(profile))

    description =
      (profile.bio || "#{display_name(profile)}, #{profile.specialization}")
      |> String.slice(0, 155)

    socket
    |> assign(:page_title, title)
    |> assign(:page_description, description)
    |> assign(:canonical_path, "/nutritionists/#{profile.slug}")
    # The photo is the link-preview image when the profile is shared.
    |> assign(:og_image, profile.photo_url)
    |> assign(:structured_data, structured_data(profile, socket.assigns[:locale]))
  end

  # The JSON-LD `url` is the canonical public address
  # (`https://www.m3hungry.com/<locale>/nutritionists/<slug>`), never the
  # endpoint host this request happened to arrive on.
  defp structured_data(profile, locale) do
    canonical = MehungryWeb.SeoUrls.url(locale, "/nutritionists/#{profile.slug}")
    knows_about = Enum.map(profile.specialties || [], &PracticeLabels.specialty_label/1)
    languages = Enum.map(profile.languages || [], &PracticeLabels.language_label/1)

    business =
      %{
        "@type" => "LocalBusiness",
        "name" => display_name(profile),
        "description" => profile.bio,
        "url" => canonical,
        "image" => profile.photo_url,
        "telephone" => profile.phone,
        "email" => profile.contact_email,
        "areaServed" => profile.city,
        "knowsAbout" => if(knows_about == [], do: profile.specialization, else: knows_about),
        "knowsLanguage" => if(languages == [], do: nil, else: languages),
        "address" => postal_address(profile)
      }
      |> compact()

    person =
      %{
        "@type" => "Person",
        "name" => display_name(profile),
        "jobTitle" => profile.specialization,
        "url" => canonical,
        "hasCredential" => credential_jsonld(profile),
        "image" => profile.photo_url,
        "worksFor" => MehungryWeb.SeoUrls.organization_ref()
      }
      |> compact()

    [business, person]
  end

  defp credential_jsonld(profile) do
    case present(profile.degree) do
      nil ->
        nil

      degree ->
        %{
          "@type" => "EducationalOccupationalCredential",
          "credentialCategory" => "degree",
          "name" => degree
        }
    end
  end

  defp postal_address(profile) do
    %{
      "@type" => "PostalAddress",
      "streetAddress" => profile.office_address,
      "addressLocality" => profile.city,
      "addressRegion" => profile.region
    }
    |> compact()
  end

  defp compact(map) do
    map
    |> Enum.reject(fn {_k, v} -> v in [nil, "", []] end)
    |> Map.new()
  end

  # ── Render ─────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- On a phone, Book stays at the bottom of the screen (5-I), above the
         cookie banner while that is shown (6-G). --%>
    <div
      id="profile-sticky-book"
      style="bottom: var(--cookie-banner-h, 0px)"
      class="lg:hidden fixed inset-x-0 z-30 border-t border-ink-panel2 bg-ink-panel/95 backdrop-blur px-4 py-3 flex items-center justify-between gap-3"
    >
      <span class="min-w-0 text-xs text-parchment-dim truncate">
        {MehungryWeb.BookingSummary.next_slot(@booking)}
      </span>
      <button
        :if={@booking.next_slot}
        type="button"
        phx-click={show_modal(@booking_modal_id)}
        class="flex-shrink-0 inline-flex items-center gap-1.5 rounded-lg bg-paprika px-4 py-2 text-sm font-semibold text-ink"
      >
        {gettext("Book a session")}
      </button>
    </div>
    <div class="max-w-4xl mx-auto px-4 pt-8 pb-28 lg:pb-8">
      <!-- Header -->
      <div class="flex flex-col sm:flex-row gap-6 items-start mb-8">
        <img
          :if={@profile.photo_url}
          src={@profile.photo_url}
          alt={display_name(@profile)}
          class="w-28 h-28 rounded-full object-cover"
        />
        <div
          :if={is_nil(@profile.photo_url)}
          class="w-28 h-28 rounded-full bg-paprika/10 text-paprika flex items-center justify-center font-bold text-3xl"
        >
          {String.first(display_name(@profile))}
        </div>
        <div class="flex-1">
          <h1 class="text-3xl font-display font-bold text-parchment">{display_name(@profile)}</h1>
          <p class="text-lg text-parchment-dim">{@profile.specialization}</p>
          <p :if={@profile.city} class="flex items-center gap-1 text-parchment-dim mt-1">
            <.icon name="hero-map-pin" class="w-4 h-4 flex-none" />
            {[MehungryWeb.CityNames.localize(@profile.city), @profile.region]
            |> Enum.reject(&is_nil/1)
            |> Enum.join(", ")}
          </p>
          <p
            :if={PracticeLabels.modality_label(@profile) || @profile.languages != []}
            id="profile-practice"
            class="text-sm text-parchment-dim mt-1"
          >
            {[
              PracticeLabels.modality_label(@profile),
              @profile.languages |> Enum.map(&PracticeLabels.language_label/1) |> Enum.join(", ")
            ]
            |> Enum.reject(&(&1 in [nil, ""]))
            |> Enum.join(" · ")}
          </p>
          <ul
            :if={@profile.specialties != []}
            id="profile-specialties"
            class="flex flex-wrap gap-2 mt-3"
            aria-label={gettext("Helps with")}
          >
            <li
              :for={topic <- @profile.specialties}
              class="rounded-full border border-ink-panel2 bg-ink-panel px-3 py-1 text-xs text-parchment"
            >
              {PracticeLabels.specialty_label(topic)}
            </li>
          </ul>
          <%!-- What it costs and when they're free, with Book, above the fold (5-I).
               One press opens the booking (9-B). On a wide screen the booking
               card beside this is the button, so this one is for phones. --%>
          <div id="profile-booking-summary" class="mt-4 flex flex-wrap items-center gap-x-4 gap-y-2">
            <button
              :if={@booking.next_slot}
              type="button"
              id="profile-hero-book"
              phx-click={show_modal(@booking_modal_id)}
              class="lg:hidden inline-flex items-center gap-1.5 rounded-lg bg-paprika px-4 py-2 text-sm font-semibold text-ink hover:bg-paprika-soft"
            >
              <.icon name="hero-calendar-days" class="w-4 h-4" /> {gettext("Book a session")}
            </button>
            <span class="text-sm text-parchment">
              {[
                MehungryWeb.BookingSummary.price(@booking, paid_online?(@profile, @payments_enabled)),
                MehungryWeb.BookingSummary.intro(@booking)
              ]
              |> Enum.reject(&is_nil/1)
              |> Enum.join(" · ")}
            </span>
            <span class="text-sm text-parchment-dim">{MehungryWeb.BookingSummary.next_slot(@booking)}</span>
          </div>
          <div class="flex flex-wrap gap-4 mt-3 text-sm">
            <%!-- The number as plain text (copyable, readable), dialable. --%>
            <a
              :if={@profile.phone}
              href={"tel:#{String.replace(@profile.phone, ~r/[^\d+]/, "")}"}
              class="inline-flex items-center gap-1 text-parchment hover:underline tabular-nums"
            >
              <.icon name="hero-phone" class="w-4 h-4 flex-none text-parchment-dim" />
              {@profile.phone}
            </a>
            <a
              :if={@profile.contact_email}
              href={"mailto:#{@profile.contact_email}"}
              class="text-paprika hover:underline"
            >{@profile.contact_email}</a>
            <a
              :if={@profile.website_url}
              href={@profile.website_url}
              rel="noopener"
              target="_blank"
              class="text-paprika hover:underline"
            >Website</a>
          </div>
          <.share_links
            id="share-profile"
            class="mt-4"
            url={
              MehungryWeb.SeoUrls.url(
                Gettext.get_locale(MehungryWeb.Gettext),
                "/nutritionists/#{@profile.slug}"
              )
            }
            title={display_name(@profile)}
            image={@profile.photo_url}
          />
        </div>
      </div>

      <div class="grid grid-cols-1 lg:grid-cols-3 gap-8">
        <!-- Details -->
        <div class="lg:col-span-2 space-y-6">
          <.detail_section :if={@profile.bio} title={gettext("About")}>
            {@profile.bio}
          </.detail_section>

          <section :if={credentials(@profile) != []} id="profile-credentials">
            <h2 class="font-display font-semibold text-parchment mb-2">{gettext("Credentials")}</h2>
            <dl class="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1 text-sm">
              <%= for {label, value, link} <- credentials(@profile) do %>
                <dt class="text-parchment-dim">{label}</dt>
                <dd class="text-parchment">
                  {value}
                  <a
                    :if={link}
                    href={link}
                    target="_blank"
                    rel="noopener"
                    class="ml-2 text-paprika hover:underline"
                  >{gettext("Check the register")}</a>
                </dd>
              <% end %>
            </dl>
          </section>

          <section :if={@services != []} id="profile-services">
            <h2 class="font-display font-semibold text-parchment mb-2">
              {gettext("Services and prices")}
            </h2>
            <ul class="divide-y divide-ink-panel2 border border-ink-panel2 rounded-xl">
              <li
                :for={service <- @services}
                class="flex flex-wrap items-baseline justify-between gap-x-4 gap-y-1 px-4 py-3"
              >
                <span class="min-w-0">
                  <span class="block text-parchment font-medium">
                    {MehungryWeb.SessionTitle.service_label(service)}
                  </span>
                  <span :if={service.duration_minutes} class="text-xs text-parchment-dim">
                    {gettext("%{minutes} min", minutes: service.duration_minutes)}
                  </span>
                  <span :if={service.description} class="block text-sm text-parchment-dim">
                    {MehungryWeb.SessionTitle.service_description(service)}
                  </span>
                </span>
                <span class="text-sm text-parchment tabular-nums">
                  {service_price(service, paid_online?(@profile, @payments_enabled))}
                </span>
              </li>
            </ul>
          </section>
          <.detail_section :if={@profile.education} title={gettext("Education")}>
            {@profile.education}
          </.detail_section>
          <.detail_section
            :if={@profile.professional_achievements}
            title={gettext("Professional achievements")}
          >
            {@profile.professional_achievements}
          </.detail_section>
          <.detail_section
            :if={@profile.scientific_contributions}
            title={gettext("Scientific contributions")}
          >
            {@profile.scientific_contributions}
          </.detail_section>
          <p :if={@profile.office_address} class="text-sm text-parchment-dim">
            {gettext("Office: %{address}", address: @profile.office_address)}
          </p>
        </div>

        <!-- Booking: stays in view on a wide screen (5-I). On a phone the card
             is hidden (the hero and the bottom bar open the booking directly);
             its modal still renders. -->
        <div id="booking" class="lg:col-span-1 scroll-mt-6 lg:sticky lg:top-6 lg:self-start">
          <.live_component
            module={MehungryWeb.AppointmentBookingComponent}
            id="public-profile-booking"
            variant={:card}
            card_class="hidden lg:block"
            viewer_tz={@viewer_tz}
            profile={@profile}
            current_user={@current_user}
            payments_enabled={@payments_enabled}
            resume={@resume}
            return_path={~p"/nutritionists/#{@profile.slug}"}
          />
        </div>
      </div>

      <!-- Articles by this nutritionist -->
      <section :if={@articles != []} class="mt-12">
        <h2 class="text-2xl font-display font-bold text-parchment mb-6">
          Articles by {display_name(@profile)}
        </h2>
        <ul class="space-y-3">
          <li
            :for={article <- @articles}
            class="bg-ink-panel border border-ink-panel2 rounded-xl p-4 hover:border-paprika transition"
          >
            <a href={~p"/nutritionists/#{@profile.slug}/articles/#{article.slug}"} class="block">
              <h3 class="font-display font-semibold text-parchment">{article.title}</h3>
              <p :if={article.summary} class="text-parchment-dim text-sm mt-1">{article.summary}</p>
            </a>
          </li>
        </ul>
      </section>

      <!-- Meal blueprints published by this nutritionist -->
      <section :if={@blueprints != []} class="mt-12">
        <h2 class="text-2xl font-display font-bold text-parchment mb-6">
          Meal blueprints by {display_name(@profile)}
        </h2>
        <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-6">
          <.blueprint_card :for={bp <- @blueprints} blueprint={bp} />
        </div>
      </section>

      <!-- Recipes created by this nutritionist -->
      <section :if={@created_recipes != []} class="mt-12">
        <h2 class="text-2xl font-display font-bold text-parchment mb-6">
          Recipes by {display_name(@profile)}
        </h2>
        <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-6">
          <RecipeComponents.recipe_card
            :for={recipe <- @created_recipes}
            recipe={recipe}
            type="browse"
            user_recipes={@user_recipes}
            navigate_details={true}
            path_to_details={~p"/#{@locale}/browse/#{recipe.id}"}
            id={"recipe" <> Integer.to_string(recipe.id)}
          />
        </div>
      </section>

      <.modal
        :if={!is_nil(@must_be_loged_in)}
        id="nutritionist_must_be_login"
        show
        on_cancel={JS.push("keep_browsing")}
      >
        <.live_component
          module={MehungryWeb.MustBeLoginComponent}
          id={:new}
          patch={~p"/#{@locale}/browse"}
        />
      </.modal>

      <%!-- No "Are you a nutritionist?" recruiting banner here: this is the
           practitioner's own page (worklist 3-C 8). The directory keeps it. --%>
    </div>
    """
  end

  attr(:title, :string, required: true)
  slot(:inner_block, required: true)

  defp detail_section(assigns) do
    ~H"""
    <section>
      <h2 class="font-display font-semibold text-parchment mb-1">{@title}</h2>
      <p class="text-parchment-dim whitespace-pre-line">{render_slot(@inner_block)}</p>
    </section>
    """
  end
end
