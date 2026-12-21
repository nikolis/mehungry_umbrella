defmodule MehungryWeb.NutritionistLive.Payments do
  @moduledoc """
  The nutritionist's Payments workspace: guided Stripe Connect onboarding (the
  payout connection + status badge), the service/package price list, and the
  free-intro switch (optional, off by default — P2-08).

  Stripe onboarding lives here (moved out of the profile editor) so all payment
  concerns are in one place. The status badge is still binary in this phase;
  Phase C upgrades it to the multi-state `stripe_status/1` machine.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Professionals
  alias Mehungry.Accounts
  alias Mehungry.Professionals.{PayoutCountries, ProfessionalProfile, ProfessionalService}
  alias Mehungry.Billing.StripeHandler

  # ═══════════════════════════════════════════════════════════════════════════
  # Update (mount / events)
  # ═══════════════════════════════════════════════════════════════════════════

  @impl true
  def mount(params, _session, socket) do
    user = socket.assigns.current_user

    profile =
      Professionals.get_professional_profile(user.id) || %ProfessionalProfile{user_id: user.id}

    # Guarantee the locked free-intro row exists before listing.
    Professionals.ensure_intro_service(user.id)

    {:ok,
     socket
     |> assign(:page_title, gettext("Services & payments"))
     |> assign(:profile, profile)
     |> assign(:service_form, nil)
     |> assign(:editing_id, nil)
     |> assign(:payments_enabled, Professionals.consultation_payments_enabled?())
     |> assign(:payout_countries, PayoutCountries.all())
     |> assign(:payout_country, default_payout_country(user))
     |> maybe_sync_stripe(profile, params)
     |> load_services()}
  end

  @impl true
  def handle_event("toggle_intro", _params, socket) do
    user_id = socket.assigns.current_user.id

    {:ok, _} =
      Professionals.set_intro_offered(user_id, not intro_offered?(socket.assigns.services))

    {:noreply, load_services(socket)}
  end

  def handle_event("connect_stripe", params, socket) do
    user = socket.assigns.current_user
    profile = socket.assigns.profile

    cond do
      # Online payment is switched off: don't send anyone through Stripe's
      # identity checks for payouts that cannot happen yet.
      not socket.assigns.payments_enabled ->
        {:noreply, socket}

      is_nil(profile.id) ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Create your public profile first, then connect payouts here.")
         )}

      true ->
        with {:ok, account_id} <- ensure_stripe_account(profile, user, params["country"]),
             {:ok, url} <-
               StripeHandler.create_account_link(
                 account_id,
                 url(~p"/nutritionist/payments?stripe=refresh"),
                 url(~p"/nutritionist/payments?stripe=return")
               ) do
          {:noreply, redirect(socket, external: url)}
        else
          {:error, reason} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext("Could not start payout onboarding: %{reason}", reason: inspect(reason))
             )}
        end
    end
  end

  @impl true
  def handle_event("new_service", %{"kind" => kind}, socket) when kind in ~w(session package) do
    user = socket.assigns.current_user

    service = %ProfessionalService{
      professional_id: user.id,
      kind: kind,
      position: next_position(socket.assigns.services)
    }

    {:noreply,
     socket
     |> assign(:editing_id, nil)
     |> assign(:service_form, Professionals.change_service(service))}
  end

  @impl true
  def handle_event("edit_service", %{"id" => id}, socket) do
    user = socket.assigns.current_user

    case Professionals.get_service_for_professional(user.id, id) do
      nil ->
        {:noreply, socket}

      service ->
        {:noreply,
         socket
         |> assign(:editing_id, service.id)
         |> assign(:service_form, Professionals.change_service(service))}
    end
  end

  @impl true
  def handle_event("cancel_service", _params, socket) do
    {:noreply, socket |> assign(:service_form, nil) |> assign(:editing_id, nil)}
  end

  @impl true
  def handle_event("validate_service", %{"professional_service" => params}, socket) do
    changeset =
      socket.assigns.service_form.data
      |> Professionals.change_service(with_professional_id(params, socket))
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :service_form, changeset)}
  end

  @impl true
  def handle_event("save_service", %{"professional_service" => params}, socket) do
    user = socket.assigns.current_user
    params = with_professional_id(params, socket)

    result =
      case socket.assigns.editing_id do
        nil ->
          # kind + position are server-controlled (set when the form opened),
          # not submitted by the form — inject them from the changeset's struct.
          data = socket.assigns.service_form.data

          params
          |> Map.put("kind", data.kind)
          |> Map.put("position", data.position)
          |> Professionals.create_service()

        id ->
          case Professionals.get_service_for_professional(user.id, id) do
            nil -> {:error, :not_found}
            service -> Professionals.update_service(service, params)
          end
      end

    case result do
      {:ok, _service} ->
        {:noreply,
         socket
         |> assign(:service_form, nil)
         |> assign(:editing_id, nil)
         |> load_services()
         |> put_flash(:info, gettext("Service saved."))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :service_form, Map.put(changeset, :action, :insert))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save the service."))}
    end
  end

  @impl true
  def handle_event("archive_service", %{"id" => id}, socket) do
    user = socket.assigns.current_user

    with service when not is_nil(service) <-
           Professionals.get_service_for_professional(user.id, id),
         {:ok, _} <- Professionals.archive_service(service) do
      {:noreply, load_services(socket)}
    else
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("delete_service", %{"id" => id}, socket) do
    user = socket.assigns.current_user

    case Professionals.get_service_for_professional(user.id, id) do
      nil ->
        {:noreply, socket}

      service ->
        case Professionals.delete_service(service) do
          {:ok, _} ->
            {:noreply, socket |> load_services() |> put_flash(:info, gettext("Service removed."))}

          {:error, :intro_undeletable} ->
            {:noreply, socket}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, gettext("Could not remove the service."))}
        end
    end
  end

  # ── Private: data + stripe ──────────────────────────────────────────────────

  defp intro_offered?(services), do: Enum.any?(services, &(&1.kind == "intro" and &1.active))

  defp load_services(socket) do
    assign(socket, :services, Professionals.list_services(socket.assigns.current_user.id))
  end

  defp with_professional_id(params, socket),
    do: Map.put(params, "professional_id", socket.assigns.current_user.id)

  defp next_position([]), do: 0
  defp next_position(services), do: (services |> Enum.map(& &1.position) |> Enum.max()) + 1

  # Create the Connect account on first use and persist its id. The country is
  # only read here, at creation: Stripe fixes it on the account for good.
  defp ensure_stripe_account(%{stripe_connect_account_id: id} = _p, _user, _country)
       when is_binary(id) and id != "",
       do: {:ok, id}

  defp ensure_stripe_account(profile, user, country) do
    with {:ok, account_id} <- StripeHandler.create_connect_account(user.email, country),
         {:ok, _} <-
           Professionals.update_professional_stripe(profile, %{
             stripe_connect_account_id: account_id
           }) do
      {:ok, account_id}
    end
  end

  # After Stripe redirects back, refresh charges_enabled from the API.
  defp maybe_sync_stripe(socket, %{stripe_connect_account_id: id} = profile, %{
         "stripe" => "return"
       })
       when is_binary(id) and id != "" do
    case StripeHandler.get_connect_account(id) do
      {:ok, %{charges_enabled: enabled}} ->
        {:ok, updated} =
          Professionals.update_professional_stripe(profile, %{stripe_charges_enabled: enabled})

        assign(socket, :profile, updated)

      _ ->
        socket
    end
  end

  defp maybe_sync_stripe(socket, _profile, _params), do: socket

  # Preselect the country from the person's own profile when it is one we take
  # payments in; Greece otherwise.
  defp default_payout_country(user) do
    case Accounts.get_user_profile_by_user_id(user.id) do
      %{country: country} when is_binary(country) ->
        if PayoutCountries.allowed?(country), do: String.upcase(country), else: "GR"

      _ ->
        "GR"
    end
  end

  # ═══════════════════════════════════════════════════════════════════════════
  # Render
  # ═══════════════════════════════════════════════════════════════════════════

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-3xl pb-16">
      <.page_header title={gettext("Services & payments")} />

      <!-- Online payment is not live yet: say so, and offer no payout setup -->
      <section
        :if={not @payments_enabled}
        id="payments-coming-soon"
        class="bg-ink-panel border border-ink-panel2 rounded-xl p-6 space-y-2 mb-6"
      >
        <h2 class="text-lg font-semibold text-parchment">
          {gettext("Online payment is coming soon")}
        </h2>
        <p class="text-parchment-dim text-sm">
          {gettext(
            "For now, clients send you a booking request and nothing is charged through M3Hungry — you take payment the way you do today. The prices you list below are shown on your public profile."
          )}
        </p>
      </section>

      <!-- Stripe onboarding -->
      <section
        :if={@payments_enabled}
        class="bg-ink-panel border border-ink-panel2 rounded-xl p-6 space-y-4 mb-6"
      >
        <h2 class="text-lg font-semibold text-parchment">
          {gettext("Get paid through M3Hungry")}
        </h2>
        <p id="platform-fee-note" class="text-parchment-dim text-xs">
          {gettext(
            "On each booking paid online, M3Hungry keeps a platform fee of 5% of the price plus €0.50 (%{example} on a €50 session) and covers Stripe's processing costs. The fee is not returned on a cancellation: if you cancel a paid session, the client gets everything back and the fee comes out of your payouts.",
            example: MehungryWeb.NumFmt.euros(Mehungry.Professionals.platform_fee_cents(5000))
          )}
        </p>
        <%!-- The rule a client cancels under (D-12); chosen on the availability page. --%>
        <p id="cancellation-rule-note" class="text-parchment-dim text-xs">
          {gettext("Your cancellation rule: %{rule}",
            rule:
              MehungryWeb.CancellationRuleText.sentence(
                Professionals.cancellation_policy_for_profile(@profile)
              )
          )}
          <.link
            navigate={~p"/nutritionist/availability#cancellation-rule"}
            class="text-paprika hover:text-paprika-soft"
          >
            {gettext("Change")}
          </.link>
        </p>
        <%= if is_nil(@profile.id) do %>
          <p class="text-parchment-dim text-sm">
            {gettext("Set up your")}
            <a href="/nutritionist/profile" class="text-paprika hover:text-paprika-soft">{gettext(
              "public profile"
            )}</a>
            {gettext("first, then connect payouts here.")}
          </p>
        <% else %>
          <div class="flex items-center gap-3">
            <%= cond do %>
              <% @profile.stripe_charges_enabled -> %>
                <span class="inline-flex items-center gap-1 text-status-ok text-sm">
                  <.icon name="hero-check-circle" class="w-5 h-5" /> {gettext("Accepting payments")}
                </span>
              <% is_nil(@profile.stripe_connect_account_id) -> %>
                <form id="connect-stripe-form" phx-submit="connect_stripe" class="space-y-3 w-full">
                  <div>
                    <label for="payout-country" class="block text-sm text-parchment-dim mb-1">
                      {gettext("Country where your practice is registered")}
                    </label>
                    <select
                      id="payout-country"
                      name="country"
                      class="w-full sm:w-72 rounded-lg bg-ink border border-ink-panel2 text-parchment text-sm"
                    >
                      <option
                        :for={{code, name} <- @payout_countries}
                        value={code}
                        selected={code == @payout_country}
                      >
                        {MehungryWeb.CountryOptions.name(code, name)}
                      </option>
                    </select>
                    <p class="text-parchment-dim text-xs mt-1">
                      {gettext(
                        "Stripe sets this once and it can't be changed later. Online payment is available in EU countries for now."
                      )}
                    </p>
                  </div>
                  <button
                    type="submit"
                    class="px-4 py-2 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm transition"
                  >
                    {gettext("Connect payouts with Stripe")}
                  </button>
                </form>
              <% true -> %>
                <button
                  type="button"
                  phx-click="connect_stripe"
                  class="px-4 py-2 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm transition"
                >
                  {gettext("Finish setting up payouts with Stripe")}
                </button>
            <% end %>
          </div>
          <p class="text-parchment-dim text-xs">
            {gettext(
              "Stripe handles identity verification and bank details securely — M3Hungry never sees them."
            )}
          </p>
        <% end %>
      </section>

      <!-- Free intro: optional, off unless the nutritionist turns it on -->
      <section
        id="free-intro"
        class="bg-ink-panel border border-ink-panel2 rounded-xl p-4 mb-6 flex flex-wrap items-center justify-between gap-3"
      >
        <div class="min-w-0">
          <p class="text-parchment font-medium">{gettext("Free 15-minute intro")}</p>
          <p class="text-parchment-dim text-sm">
            <%= if intro_offered?(@services) do %>
              {gettext(
                "On: clients can request a free 15-minute call from your profile; you accept or decline it like any booking."
              )}
            <% else %>
              {gettext(
                "Off. Turn it on to let new clients request a free 15-minute call before their first paid session."
              )}
            <% end %>
          </p>
        </div>
        <button
          type="button"
          phx-click="toggle_intro"
          class={[
            "px-3 py-1.5 rounded-lg text-sm transition",
            if(intro_offered?(@services),
              do: "border border-ink-panel2 text-parchment hover:border-paprika",
              else: "bg-paprika text-ink hover:bg-paprika-soft"
            )
          ]}
        >
          {if intro_offered?(@services), do: gettext("Stop offering"), else: gettext("Offer it")}
        </button>
      </section>

      <!-- Services & pricing -->
      <section class="bg-ink-panel border border-ink-panel2 rounded-xl p-6 space-y-4">
        <div class="flex items-center justify-between">
          <h2 class="text-lg font-semibold text-parchment">
            {gettext("Services & pricing")}
          </h2>
          <div :if={is_nil(@service_form)} class="flex gap-2">
            <button
              type="button"
              phx-click="new_service"
              phx-value-kind="session"
              class="px-3 py-1.5 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm transition"
            >
              {gettext("+ Session")}
            </button>
            <button
              type="button"
              phx-click="new_service"
              phx-value-kind="package"
              class="px-3 py-1.5 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm transition"
            >
              {gettext("+ Package")}
            </button>
          </div>
        </div>

        <%= if @service_form do %>
          {service_form(assigns)}
        <% else %>
          <div class="space-y-3">
            <div
              :for={service <- @services}
              class="flex items-start justify-between gap-4 p-4 rounded-lg border border-ink-panel2"
            >
              <div class="min-w-0">
                <div class="flex items-center gap-2 flex-wrap">
                  <span class="text-parchment font-medium">
                    {MehungryWeb.SessionTitle.service_label(service)}
                  </span>
                  {kind_badge(service)}
                  <span :if={not service.active} class="text-parchment-dim text-xs">
                    {if service.kind == "intro", do: gettext("(off)"), else: gettext("(hidden)")}
                  </span>
                </div>
                <p :if={service.description} class="text-parchment-dim text-sm mt-1">
                  {MehungryWeb.SessionTitle.service_description(service)}
                </p>
                <p class="text-parchment-dim text-xs mt-1">
                  {service_meta(service)}
                </p>
              </div>
              <div class="flex items-center gap-2 flex-shrink-0">
                <button
                  type="button"
                  phx-click="edit_service"
                  phx-value-id={service.id}
                  class="text-paprika hover:text-paprika-soft text-sm"
                >
                  {gettext("Edit")}
                </button>
                <%= if service.kind != "intro" do %>
                  <button
                    :if={service.active}
                    type="button"
                    phx-click="archive_service"
                    phx-value-id={service.id}
                    class="text-parchment-dim hover:text-parchment text-sm"
                  >
                    {gettext("Hide")}
                  </button>
                  <button
                    type="button"
                    phx-click="delete_service"
                    phx-value-id={service.id}
                    data-confirm={gettext("Remove this service permanently?")}
                    class="text-parchment-dim hover:text-paprika text-sm"
                  >
                    {gettext("Delete")}
                  </button>
                <% end %>
              </div>
            </div>
          </div>
        <% end %>
      </section>
    </div>
    """
  end

  # The add/edit form. Intro shows only name/description (price + duration are
  # locked); packages add a session count; sessions add a duration.
  defp service_form(assigns) do
    assigns = assign(assigns, :kind, Ecto.Changeset.get_field(assigns.service_form, :kind))

    ~H"""
    <.form
      :let={f}
      for={@service_form}
      id="service-form"
      phx-change="validate_service"
      phx-submit="save_service"
      class="space-y-4"
    >
      <p class="text-parchment-dim text-sm">
        {form_heading(@kind, @editing_id)}
      </p>

      <.field label={gettext("Name")}>
        <.input
          field={f[:name]}
          type="text"
          placeholder={gettext("e.g. Initial consultation")}
          class="w-full"
        />
      </.field>

      <.field label={gettext("Description")}>
        <.input field={f[:description]} type="textarea" rows="2" class="w-full" />
      </.field>

      <div :if={@kind != "intro"} class="grid grid-cols-1 sm:grid-cols-3 gap-4">
        <.field label={gettext("Price (EUR)")}>
          <.input field={f[:price_eur]} type="number" min="0" step="0.01" class="w-full" />
        </.field>
        <.field :if={@kind == "session"} label={gettext("Duration (minutes)")}>
          <.input field={f[:duration_minutes]} type="number" min="5" step="5" class="w-full" />
        </.field>
        <.field :if={@kind == "package"} label={gettext("Sessions included")}>
          <.input field={f[:session_count]} type="number" min="1" step="1" class="w-full" />
        </.field>
      </div>

      <p :if={@kind == "intro"} class="text-parchment-dim text-xs">
        {gettext(
          "The intro is always free and 15 minutes — only its name and description can change."
        )}
      </p>

      <div class="flex justify-end gap-2">
        <button
          type="button"
          phx-click="cancel_service"
          class="px-4 py-2 rounded-lg border border-ink-panel2 text-parchment-dim hover:text-parchment text-sm transition"
        >
          {gettext("Cancel")}
        </button>
        <button
          type="submit"
          class="px-5 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-ink font-medium text-sm transition"
        >
          {gettext("Save")}
        </button>
      </div>
    </.form>
    """
  end

  defp form_heading("intro", _), do: gettext("Free intro session")
  defp form_heading("package", nil), do: gettext("New package")
  defp form_heading("package", _id), do: gettext("Edit package")
  defp form_heading(_kind, nil), do: gettext("New session")
  defp form_heading(_kind, _id), do: gettext("Edit session")

  defp kind_badge(%{kind: "intro"}),
    do:
      Phoenix.HTML.raw(
        ~s(<span class="text-parchment-dim text-xs border border-line rounded px-1.5 py-0.5">) <>
          gettext("Free intro") <> ~s(</span>)
      )

  defp kind_badge(%{kind: "package"}),
    do:
      Phoenix.HTML.raw(
        ~s(<span class="text-parchment-dim text-xs border border-line rounded px-1.5 py-0.5">) <>
          gettext("Package") <> ~s(</span>)
      )

  defp kind_badge(_), do: Phoenix.HTML.raw("")

  defp service_meta(%{kind: "intro"}), do: gettext("Free · 15′")

  defp service_meta(%{kind: "package"} = s),
    do:
      gettext("%{price} · %{count} sessions",
        price: euros(s.price_cents),
        count: s.session_count
      )

  defp service_meta(%{kind: "session"} = s) do
    duration =
      if s.duration_minutes, do: gettext(" · %{count} min", count: s.duration_minutes), else: ""

    "#{euros(s.price_cents)}#{duration}"
  end

  defp euros(cents), do: MehungryWeb.NumFmt.euros(cents)
end
