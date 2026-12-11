defmodule MehungryWeb.PublicNutritionistLive.Index do
  @moduledoc """
  Public, SEO-indexed nutritionist directory at `/nutritionists`. Lists
  published professional profiles and lets visitors filter by city and free
  text — the city filter drives local-intent queries like "nutritionist Rethymno".

  When a search finds nobody the page shows the nutritionist **waitlist** form
  instead of a dead end — `MehungryWeb.PublicNutritionistLive.WaitlistForm`,
  stored via `Mehungry.NutritionistWaitlist`. Food pages link to it at
  `#find-help` with `?from=food`.

  **Empty directory** (no public profile at all, no filter set): the page says
  so plainly instead of promising profiles to browse — a "just opening" heading,
  no filter form (there is nothing to filter), the waitlist for people looking
  for a nutritionist, and a block inviting professionals to be among the first
  listed. It names no country: visitors arrive from several markets.
  """
  use MehungryWeb, :live_view

  alias Mehungry.{Accounts, NutritionistWaitlist, Professionals}
  alias Mehungry.Professionals.ProfessionalProfile
  alias MehungryWeb.PracticeLabels
  alias MehungryWeb.PublicNutritionistLive.WaitlistForm
  alias MehungryWeb.Turnstile

  # Per-IP cap on waitlist submissions (on top of Turnstile).
  @waitlist_limit 5
  @waitlist_window :timer.hours(1)

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:cities, Professionals.list_professional_cities())
     |> assign(:payments_enabled, Professionals.consultation_payments_enabled?())
     |> assign(:client_ip, client_ip(socket))
     |> assign(:turnstile_site_key, Turnstile.site_key())
     |> assign(:waitlist_submitted, false)
     |> assign(:waitlist_form, nil), layout: {MehungryWeb.LayoutView, :directory_live}}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = %{
      city: blank_to_nil(params["city"]),
      q: blank_to_nil(params["q"]),
      topic: allowed(params["topic"], ProfessionalProfile.specialties()),
      language: allowed(params["language"], ProfessionalProfile.languages()),
      mode: allowed(params["mode"], ~w(in_person online))
    }

    city = filters.city
    q = filters.q
    profiles = Professionals.list_public_professionals(filters)
    filtered? = Enum.any?(filters, fn {_k, v} -> not is_nil(v) end)
    # No public profile at all (as opposed to a search that matched nobody).
    directory_empty? = profiles == [] and not filtered?

    {:noreply,
     socket
     |> assign(:city, city)
     |> assign(:q, q)
     |> assign(:filters, filters)
     |> assign(:filtered?, filtered?)
     |> assign(:profiles, profiles)
     # Price, free intro and next free time on each card (5-I).
     |> assign(
       :bookings,
       Map.new(profiles, &{&1.user_id, Professionals.booking_summary(&1.user_id)})
     )
     |> assign(:directory_empty?, directory_empty?)
     |> assign(:waitlist_source, if(params["from"] == "food", do: "food_page", else: "directory"))
     |> maybe_init_waitlist(profiles, filters)
     |> assign_seo(city, q, profiles)}
  end

  @impl true
  def handle_event("filter", params, socket) do
    # Hand the verified-route sigil the key/value pairs directly — it encodes the
    # query itself. Pre-encoding with URI.encode_query/1 and interpolating the
    # string double-encodes the "=" (→ "?city%3DAthens"), a malformed query that
    # silently drops the filter on reload.
    query =
      Map.take(params, ~w(city q topic language mode))
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)

    to = if query == [], do: ~p"/nutritionists", else: ~p"/nutritionists?#{query}"
    {:noreply, push_patch(socket, to: to)}
  end

  def handle_event("waitlist_validate", %{"entry" => params}, socket) do
    form =
      params
      |> NutritionistWaitlist.change_entry()
      |> Map.put(:action, :validate)
      |> to_form(as: :entry)

    {:noreply, assign(socket, :waitlist_form, form)}
  end

  def handle_event("waitlist_submit", %{"entry" => params} = payload, socket) do
    with :ok <- rate_limit(socket),
         :ok <- Turnstile.verify(payload["cf-turnstile-response"], socket.assigns.client_ip) do
      join_waitlist(socket, params)
    else
      {:error, :rate_limited} ->
        {:noreply,
         put_flash(socket, :error, gettext("Too many requests. Please try again later."))}

      {:error, _captcha} ->
        {:noreply,
         put_flash(socket, :error, gettext("Captcha verification failed. Please try again."))}
    end
  end

  defp join_waitlist(socket, params) do
    attrs =
      Map.merge(params, %{
        "locale" => if(socket.assigns[:locale] == "el", do: "el", else: "en"),
        "source" => socket.assigns.waitlist_source
      })

    case NutritionistWaitlist.join(attrs) do
      {:ok, entry} ->
        Accounts.deliver_nutritionist_waitlist_confirmation(
          entry.email,
          entry.locale,
          MehungryWeb.Endpoint.url() <>
            "/nutritionist-waitlist/remove/" <> entry.unsubscribe_token
        )

        {:noreply, assign(socket, :waitlist_submitted, true)}

      {:error, changeset} ->
        {:noreply, assign(socket, :waitlist_form, to_form(changeset, as: :entry))}
    end
  end

  defp rate_limit(socket) do
    key = "nutritionist_waitlist:" <> (socket.assigns.client_ip || "unknown")
    Mehungry.RateLimit.hit(key, @waitlist_limit, @waitlist_window)
  end

  # Only build the form when it will show, and don't clobber what the visitor
  # has typed when a filter patch re-runs handle_params.
  # A search that found nobody starts the waitlist form from what was searched:
  # the city, the topic, and "online is fine" when online was asked for.
  defp maybe_init_waitlist(socket, [], filters) do
    case socket.assigns.waitlist_form do
      nil ->
        form =
          %{
            "city" => filters.city,
            "topics" => if(filters.topic, do: [filters.topic], else: []),
            "online_ok" => filters.mode == "online"
          }
          |> NutritionistWaitlist.change_entry()
          |> to_form(as: :entry)

        assign(socket, :waitlist_form, form)

      _ ->
        socket
    end
  end

  defp maybe_init_waitlist(socket, _profiles, _filters), do: socket

  # Behind Fly's proxy the socket peer is the proxy, so prefer the first hop of
  # x-forwarded-for (same rule as MehungryWeb.Presence). connect_info is only
  # readable during mount and only on the connected render.
  defp client_ip(socket) do
    if connected?(socket) do
      x_headers = get_connect_info(socket, :x_headers) || []

      forwarded =
        case List.keyfind(x_headers, "x-forwarded-for", 0) do
          {_, value} -> value |> String.split(",") |> List.first() |> String.trim()
          _ -> nil
        end

      forwarded || peer_ip(get_connect_info(socket, :peer_data))
    end
  end

  defp peer_ip(%{address: address}) when is_tuple(address),
    do: address |> :inet.ntoa() |> to_string()

  defp peer_ip(_), do: nil

  defp allowed(value, vocabulary), do: if(value in vocabulary, do: value)

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(s), do: s

  defp assign_seo(socket, city, q, profiles) do
    {title, description} =
      cond do
        city ->
          {gettext("Nutritionists in %{city}", city: MehungryWeb.CityNames.localize(city)),
           gettext(
             "Find qualified nutritionists and dietitians in %{city}. Browse profiles, specializations and book a consultation on M3Hungry.",
             city: city
           )}

        profiles == [] and is_nil(q) ->
          {gettext("Nutritionists on M3Hungry"),
           gettext(
             "The M3Hungry nutritionist directory is just opening. Tell us what you need and we'll email you when a nutritionist who fits joins."
           )}

        true ->
          {gettext("Find a Nutritionist"),
           gettext(
             "Browse qualified nutritionists and dietitians by city and specialization, and book a consultation on M3Hungry."
           )}
      end

    socket
    |> assign(:page_title, title)
    |> assign(:page_description, description)
    |> assign(:canonical_path, "/nutritionists")
    # An ItemList with no items is noise to a validator — omit it until there
    # are public profiles to list.
    |> assign(
      :structured_data,
      if(profiles == [], do: nil, else: [item_list_jsonld(profiles, socket.assigns[:locale])])
    )
  end

  defp item_list_jsonld(profiles, locale) do
    %{
      "@type" => "ItemList",
      "itemListElement" =>
        profiles
        |> Enum.with_index(1)
        |> Enum.map(fn {p, i} ->
          %{
            "@type" => "ListItem",
            "position" => i,
            "url" => MehungryWeb.SeoUrls.url(locale, "/nutritionists/#{p.slug}"),
            "name" => p.display_name || p.specialization
          }
        end)
    }
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-5xl mx-auto px-4 py-8">
      <%= if @directory_empty? do %>
        <h1 class="text-3xl font-display font-bold text-parchment mb-2">
          {gettext("Nutritionists on M3Hungry")}
        </h1>
        <p class="text-parchment-dim mb-8">
          {gettext("The directory is just opening. No profiles are public yet.")}
        </p>
      <% else %>
        <h1 class="text-3xl font-display font-bold text-parchment mb-2">
          {(@city &&
              gettext("Nutritionists in %{city}", city: MehungryWeb.CityNames.localize(@city))) ||
            gettext("Find a Nutritionist")}
        </h1>
        <p class="text-parchment-dim mb-6">
          {gettext("Browse qualified nutritionists and dietitians and book a consultation.")}
        </p>
      <% end %>

      <form
        :if={!@directory_empty?}
        id="nutritionist-filter-form"
        phx-change="filter"
        phx-submit="filter"
        class="flex flex-wrap gap-3 mb-8"
      >
        <select
          name="city"
          aria-label={gettext("City")}
          class="border border-ink-panel2 rounded-lg px-3 py-2 text-sm bg-ink-panel text-parchment focus:outline-none focus:border-paprika"
        >
          <option value="">{gettext("All cities")}</option>
          <option :for={c <- @cities} value={c} selected={c == @city}>
            {MehungryWeb.CityNames.localize(c)}
          </option>
        </select>
        <select
          name="topic"
          aria-label={gettext("Helps with")}
          class="border border-ink-panel2 rounded-lg px-3 py-2 text-sm bg-ink-panel text-parchment focus:outline-none focus:border-paprika"
        >
          <option value="">{gettext("Any topic")}</option>
          <option
            :for={t <- ProfessionalProfile.specialties()}
            value={t}
            selected={t == @filters.topic}
          >
            {PracticeLabels.specialty_label(t)}
          </option>
        </select>
        <select
          name="language"
          aria-label={gettext("Language")}
          class="border border-ink-panel2 rounded-lg px-3 py-2 text-sm bg-ink-panel text-parchment focus:outline-none focus:border-paprika"
        >
          <option value="">{gettext("Any language")}</option>
          <option
            :for={l <- ProfessionalProfile.languages()}
            value={l}
            selected={l == @filters.language}
          >
            {PracticeLabels.language_label(l)}
          </option>
        </select>
        <select
          name="mode"
          aria-label={gettext("In person or online")}
          class="border border-ink-panel2 rounded-lg px-3 py-2 text-sm bg-ink-panel text-parchment focus:outline-none focus:border-paprika"
        >
          <option value="">{gettext("In person or online")}</option>
          <option
            :for={{label, value} <- PracticeLabels.mode_options()}
            value={value}
            selected={value == @filters.mode}
          >
            {label}
          </option>
        </select>
        <input
          type="text"
          name="q"
          value={@q}
          aria-label={gettext("Search name or specialization")}
          placeholder={gettext("Search name or specialization")}
          class="flex-1 min-w-[12rem] border border-ink-panel2 rounded-lg px-3 py-2 text-sm bg-ink-panel text-parchment placeholder-parchment-dim focus:outline-none focus:border-paprika"
        />
      </form>

      <%= if @profiles == [] do %>
        <WaitlistForm.waitlist
          form={@waitlist_form}
          submitted={@waitlist_submitted}
          city={@city}
          filtered={@filtered?}
          locale={@locale}
          turnstile_site_key={@turnstile_site_key}
        />
        <.first_profiles_invite
          :if={@directory_empty?}
          current_user={assigns[:current_user]}
          locale={@locale}
        />
      <% else %>
        <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-5">
          <.nutritionist_card
            :for={p <- @profiles}
            profile={p}
            variant={:directory_link}
            booking={Map.get(@bookings, p.user_id)}
            paid_online={@payments_enabled and Mehungry.Professionals.ProfessionalProfile.payable?(p)}
          />
        </div>
      <% end %>

      <%!-- The pitch to nutritionists comes after the people a visitor came
           for, so a phone opens on practitioners, not on sales copy (9-B). --%>
      <div :if={!@directory_empty?} class="mt-10">
        <.nutritionist_recruit_cta current_user={assigns[:current_user]} variant={:banner} />
      </div>
    </div>
    """
  end

  # Shown only on the empty directory: a professional who lands here (from the
  # footer, the front door or a search) gets a way forward instead of a form
  # written for clients. Hidden from people who already have the Pro workspace.
  attr(:current_user, :any, default: nil)
  attr(:locale, :string, default: "en")

  defp first_profiles_invite(assigns) do
    assigns = assign(assigns, :pro?, pro?(assigns.current_user))

    ~H"""
    <section
      :if={!@pro?}
      id="first-profiles"
      aria-labelledby="first-profiles-heading"
      class="mt-6 max-w-2xl rounded-2xl border border-basil/30 bg-basil/10 p-6 sm:p-8"
    >
      <h2 id="first-profiles-heading" class="text-xl font-display font-bold text-parchment mb-2">
        {gettext("Are you a dietitian or nutritionist?")}
      </h2>
      <p class="text-parchment-dim mb-5">
        {gettext(
          "Be one of the first profiles here. Your page is public, search engines can index it, and clients can request an appointment from it."
        )}
      </p>
      <div class="flex flex-wrap items-center gap-x-5 gap-y-3">
        <a
          href={if @current_user, do: "/#{@locale}/upgrade?plan=pro", else: "/register?plan=pro"}
          class="inline-flex min-h-[44px] items-center rounded-lg bg-paprika px-4 py-2 text-sm font-semibold text-ink hover:bg-paprika-soft transition-colors"
        >
          {gettext("Create your profile")}
        </a>
        <a
          href={"/#{@locale}/for-nutritionists"}
          class="inline-flex min-h-[44px] items-center text-sm font-medium text-paprika hover:underline"
        >
          {gettext("See what Pro includes →")}
        </a>
      </div>
    </section>
    """
  end

  defp pro?(nil), do: false
  defp pro?(user), do: Mehungry.Subscriptions.nutritionist?(user.id)
end
