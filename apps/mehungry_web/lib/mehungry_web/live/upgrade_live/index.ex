defmodule MehungryWeb.UpgradeLive.Index do
  use MehungryWeb, :live_view

  alias Mehungry.Accounts
  alias Mehungry.Subscriptions
  alias Mehungry.Billing.StripeHandler

  use MehungryWeb.Presence, :user_tracking

  @monthly_price_display "€9.99"
  @yearly_price_display "€99"

  @nutritionist_monthly_price_display "€29.90"
  @nutritionist_yearly_price_display "€290"

  @monthly_price_value 9.99
  @yearly_price_value 99
  @nutritionist_monthly_price_value 29.90
  @nutritionist_yearly_price_value 290

  @activation_check_ms 2_000
  @activation_max_checks 15

  @impl true
  def mount(_params, session, socket) do
    user = Accounts.get_user_by_session_token(session["user_token"])
    subscription = Subscriptions.get_subscription(user.id)

    {recipe_used, recipe_limit} = Subscriptions.quota_status(user.id, "recipe_generation")
    {plan_used, plan_limit} = Subscriptions.quota_status(user.id, "meal_plan")

    {:ok,
     socket
     |> assign(:user, user)
     |> assign(:subscription, subscription)
     |> assign(:nutritionist_trial_days, Subscriptions.nutritionist_trial_days(user.id))
     |> assign(:lead, :consumer)
     |> assign(:limits, limits())
     |> assign(:recipe_used, recipe_used)
     |> assign(:recipe_limit, recipe_limit)
     |> assign(search_query: "")
     |> assign(search_results: [])
     |> assign(:plan_used, plan_used)
     |> assign(:plan_limit, plan_limit)
     |> assign(:stripe_status, nil)
     |> assign(:purchased_tier, nil)
     |> assign(:activating, false)
     |> assign(:activation_timed_out, false)
     |> assign(:activation_checks, 0)
     |> assign(:page_title, "Plans & subscriptions")}
  end

  @impl true
  def handle_params(%{"stripe_status" => "success"} = params, _uri, socket) do
    subscription = Subscriptions.get_subscription(socket.assigns.user.id)

    socket =
      socket
      |> assign(:subscription, subscription)
      |> assign(:stripe_status, :success)
      |> assign(:purchased_tier, purchased_tier(params))
      |> assign_lead(params)
      |> watch_activation()
      |> finish_checkout_return(params, subscription)

    {:noreply, socket}
  end

  def handle_params(%{"stripe_status" => "cancel"} = params, _uri, socket) do
    {:noreply, socket |> assign(:stripe_status, :cancel) |> assign_lead(params)}
  end

  def handle_params(params, _uri, socket) do
    {:noreply, assign_lead(socket, params)}
  end

  # The checkout webhook (`Billing.StripeHandler`) writes the tier; the browser
  # can get back from Stripe before it does. While that is the case the page is
  # `:activating`: no subscribe buttons, and the subscription is re-read every
  # 2 seconds until the tier lands or the checks run out.
  @impl true
  def handle_info(:check_subscription, %{assigns: %{activating: true}} = socket) do
    subscription = Subscriptions.get_subscription(socket.assigns.user.id)
    checks = socket.assigns.activation_checks + 1

    socket =
      socket
      |> assign(:subscription, subscription)
      |> assign(:activation_checks, checks)

    cond do
      subscription.tier == socket.assigns.purchased_tier ->
        {:noreply,
         socket
         |> assign(:activating, false)
         |> assign(
           :nutritionist_trial_days,
           Subscriptions.nutritionist_trial_days(socket.assigns.user.id)
         )
         |> assign_lead(%{})}

      checks >= @activation_max_checks ->
        {:noreply, assign(socket, :activation_timed_out, true)}

      true ->
        Process.send_after(self(), :check_subscription, @activation_check_ms)
        {:noreply, socket}
    end
  end

  def handle_info(:check_subscription, socket), do: {:noreply, socket}

  defp purchased_tier(%{"tier" => tier}) when tier in ["pro", "m3hungry_plus"], do: tier
  defp purchased_tier(_params), do: nil

  defp watch_activation(socket) do
    %{purchased_tier: purchased, subscription: subscription} = socket.assigns
    activating? = purchased != nil and subscription.tier != purchased

    if activating? and connected?(socket) do
      Process.send_after(self(), :check_subscription, @activation_check_ms)
    end

    assign(socket, :activating, activating?)
  end

  # Fire the purchase event and strip stripe_status/tier/interval from the URL
  # so a browser refresh doesn't re-fire it. Only on the connected render: the
  # event needs the socket, and a patch during the first (HTTP) render would
  # redirect and drop the banner. A Pro purchase keeps `plan=pro` so the page
  # does not flip back to the consumer layout while the tier is still pending.
  defp finish_checkout_return(socket, params, subscription) do
    if connected?(socket) do
      socket
      |> track_purchase(params, subscription)
      |> push_patch(to: if(params["tier"] == "pro", do: "/upgrade?plan=pro", else: "/upgrade"))
    else
      socket
    end
  end

  # Which audience the page leads with. A nutritionist arrives from the
  # landing-page funnel on `/upgrade?plan=pro` (`UserRegistrationController`,
  # `UserAuth.log_in_user/3`) and must see the plan the ad page sold first, not
  # the consumer cards. An existing Pro subscriber gets the same layout.
  defp assign_lead(socket, params) do
    pro? =
      params["plan"] == "pro" or params["tier"] == "pro" or
        socket.assigns.purchased_tier == "pro" or socket.assigns.subscription.tier == "pro"

    assign(socket, :lead, if(pro?, do: :pro, else: :consumer))
  end

  # Every allowance the cards list, read from the enforced limits so the page
  # cannot drift from what the quota check grants.
  defp limits do
    %{
      free_recipes: Subscriptions.monthly_limit("free", "recipe_generation"),
      free_trial_meal_plans: Subscriptions.free_trial_meal_plans(),
      plus_recipes: Subscriptions.monthly_limit("m3hungry_plus", "recipe_generation"),
      plus_meal_plans: Subscriptions.monthly_limit("m3hungry_plus", "meal_plan"),
      pro_recipes: Subscriptions.monthly_limit("pro", "recipe_generation"),
      pro_meal_plans: Subscriptions.monthly_limit("pro", "meal_plan"),
      pro_client_drafts: Subscriptions.monthly_limit("pro", "nutritionist_meal_plan")
    }
  end

  def handle_event("subscribe", %{"interval" => interval}, socket) do
    if socket.assigns.subscription.tier == "pro" do
      {:noreply,
       put_flash(
         socket,
         :error,
         "Your Pro plan already includes everything in M3Hungry Plus."
       )}
    else
      do_subscribe(socket, interval)
    end
  end

  def handle_event("subscribe_nutritionist", %{"interval" => interval}, socket) do
    user = socket.assigns.user
    price_id = get_nutritionist_price_id(interval)
    base_url = MehungryWeb.Endpoint.url()

    success_url = base_url <> "/upgrade?stripe_status=success&tier=pro&interval=#{interval}"
    cancel_url = base_url <> "/upgrade?stripe_status=cancel&plan=pro"

    case StripeHandler.create_checkout_session(
           user.id,
           user.email,
           price_id,
           success_url,
           cancel_url,
           "pro",
           trial_days: Subscriptions.nutritionist_trial_days(user.id)
         ) do
      {:ok, checkout_url} ->
        socket =
          MehungryWeb.GoogleAnalytics.track(socket, "begin_checkout", %{
            currency: "EUR",
            value: price_value("pro", interval),
            items: [%{item_name: "pro"}]
          })

        {:noreply, redirect(socket, external: checkout_url)}

      {:error, :stripe_not_configured} ->
        {:noreply, put_flash(socket, :error, "Payment system is not configured yet.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Could not start checkout: #{reason}")}
    end
  end

  def handle_event("manage_subscription", _params, socket) do
    sub = socket.assigns.subscription
    base_url = MehungryWeb.Endpoint.url()

    case StripeHandler.create_billing_portal_session(
           sub.stripe_customer_id,
           base_url <> "/upgrade"
         ) do
      {:ok, portal_url} ->
        {:noreply, redirect(socket, external: portal_url)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Could not open billing portal: #{reason}")}
    end
  end

  defp do_subscribe(socket, interval) do
    user = socket.assigns.user
    price_id = get_price_id(interval)
    base_url = MehungryWeb.Endpoint.url()

    success_url =
      base_url <> "/upgrade?stripe_status=success&tier=m3hungry_plus&interval=#{interval}"

    cancel_url = base_url <> "/upgrade?stripe_status=cancel"

    case StripeHandler.create_checkout_session(
           user.id,
           user.email,
           price_id,
           success_url,
           cancel_url,
           "m3hungry_plus"
         ) do
      {:ok, checkout_url} ->
        socket =
          MehungryWeb.GoogleAnalytics.track(socket, "begin_checkout", %{
            currency: "EUR",
            value: price_value("m3hungry_plus", interval),
            items: [%{item_name: "m3hungry_plus"}]
          })

        {:noreply, redirect(socket, external: checkout_url)}

      {:error, :stripe_not_configured} ->
        {:noreply, put_flash(socket, :error, "Payment system is not configured yet.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Could not start checkout: #{reason}")}
    end
  end

  attr :text, :string, required: true
  attr :included, :boolean, required: true

  def feature_row(assigns) do
    ~H"""
    <li class="flex items-center gap-2.5">
      <%= if @included do %>
        <svg
          class="w-4 h-4 text-green-400 flex-shrink-0"
          fill="none"
          stroke="currentColor"
          viewBox="0 0 24 24"
        >
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2.5" d="M5 13l4 4L19 7" />
        </svg>
        <span class="text-parchment">{@text}</span>
      <% else %>
        <svg
          class="w-4 h-4 text-parchment-dim/40 flex-shrink-0"
          fill="none"
          stroke="currentColor"
          viewBox="0 0 24 24"
        >
          <path
            stroke-linecap="round"
            stroke-linejoin="round"
            stroke-width="2"
            d="M6 18L18 6M6 6l12 12"
          />
        </svg>
        <span class="text-parchment-dim/40">{@text}</span>
      <% end %>
    </li>
    """
  end

  attr :subscription, :map, required: true
  attr :limits, :map, required: true
  attr :lead, :atom, required: true
  attr :activating, :boolean, default: false

  def consumer_cards(assigns) do
    ~H"""
    <div class="grid md:grid-cols-2 gap-6 mb-8">
      <div class="bg-ink-panel border border-ink-panel2 rounded-2xl p-6">
        <div class="flex items-center justify-between mb-4">
          <h2 class="text-parchment font-bold text-lg">Free</h2>
          <%= if @subscription.tier == "free" do %>
            <span class="px-2.5 py-0.5 rounded-full bg-ink-panel2 text-parchment-dim text-xs font-medium">
              Current plan
            </span>
          <% end %>
        </div>
        <div class="text-3xl font-bold text-basil [font-variant-numeric:tabular-nums] mb-1">
          €0<span class="text-parchment-dim text-base font-normal">/mo</span>
        </div>
        <p class="text-parchment-dim text-sm mb-6">Try out AI features</p>
        <ul class="space-y-2.5 text-sm">
          <.feature_row text="All social features" included={true} />
          <.feature_row text="Unlimited manual recipe creation" included={true} />
          <.feature_row text="Calendar & nutrition tracking" included={true} />
          <.feature_row
            :if={@limits.free_recipes > 0}
            text={"#{@limits.free_recipes} AI recipe generations / month"}
            included={true}
          />
          <.feature_row
            text={"#{@limits.free_trial_meal_plans} free AI meal plans (confirmed email)"}
            included={true}
          />
        </ul>
      </div>

      <div class="bg-ink-panel border border-ink-panel2 rounded-2xl p-6 relative">
        <div :if={@lead == :consumer} class="absolute -top-3 left-1/2 -translate-x-1/2">
          <span class="px-3 py-1 rounded-full bg-paprika text-ink text-xs font-semibold">
            Most popular
          </span>
        </div>
        <div class="flex items-center justify-between mb-4">
          <h2 class="text-parchment font-bold text-lg">M3Hungry Plus</h2>
          <%= if @subscription.tier == "m3hungry_plus" do %>
            <span class="px-2.5 py-0.5 rounded-full bg-ink-panel2 text-parchment-dim text-xs font-medium">
              Current plan
            </span>
          <% end %>
        </div>
        <div class="text-3xl font-bold text-basil [font-variant-numeric:tabular-nums] mb-1">
          {monthly_price()}<span class="text-parchment-dim text-base font-normal">/mo</span>
        </div>
        <p class="text-parchment-dim text-sm mb-6">
          or {yearly_price()}/year <span class="text-green-400 text-xs ml-1">save 17%</span>
        </p>
        <ul class="space-y-2.5 text-sm mb-6">
          <.feature_row text="Everything in Free" included={true} />
          <.feature_row
            text={"#{@limits.plus_recipes} AI recipe generations / month"}
            included={true}
          />
          <.feature_row text={"#{@limits.plus_meal_plans} AI meal plans / month"} included={true} />
        </ul>

        <%= cond do %>
          <% @activating -> %>
            <.activating_note />
          <% @subscription.tier == "m3hungry_plus" -> %>
            <button
              phx-click="manage_subscription"
              class="w-full py-2.5 rounded-xl border border-ink-panel2 text-parchment hover:border-parchment-dim text-sm font-medium transition-colors"
            >
              Manage subscription
            </button>
          <% @subscription.tier == "pro" -> %>
            <p class="text-parchment-dim text-sm text-center py-2.5">
              Included in your Pro plan
            </p>
          <% true -> %>
            <div class="flex flex-col gap-2">
              <button
                phx-click="subscribe"
                phx-value-interval="monthly"
                class="w-full py-2.5 rounded-xl bg-paprika hover:bg-paprika-soft text-ink text-sm font-bold transition-colors"
              >
                Subscribe monthly — {monthly_price()}/mo
              </button>
              <button
                phx-click="subscribe"
                phx-value-interval="yearly"
                class="w-full py-2.5 rounded-xl border border-ink-panel2 text-parchment hover:border-parchment-dim text-sm font-medium transition-colors"
              >
                Subscribe yearly — {yearly_price()}/yr
              </button>
            </div>
        <% end %>
      </div>
    </div>
    """
  end

  attr :subscription, :map, required: true
  attr :trial_days, :integer, required: true
  attr :limits, :map, required: true
  attr :lead, :atom, required: true
  attr :activating, :boolean, default: false

  # The feature list is the one the nutritionist landing page's Pro card shows
  # (`ForNutritionistsLive`), so step 2 of the funnel repeats what step 1 sold.
  def pro_card(assigns) do
    ~H"""
    <div
      id="pro"
      class={[
        "scroll-mt-24 bg-ink-panel border rounded-2xl p-6 mb-8",
        if(@lead == :pro, do: "border-paprika/60", else: "border-ink-panel2")
      ]}
    >
      <div class="flex items-center justify-between mb-4">
        <div>
          <h2 class="text-parchment font-bold text-lg">Pro</h2>
          <p class="text-parchment-dim text-sm">
            For nutritionists — your whole practice in one place
          </p>
        </div>
        <%= cond do %>
          <% @subscription.tier == "pro" -> %>
            <span class="px-2.5 py-0.5 rounded-full bg-ink-panel2 text-parchment-dim text-xs font-medium">
              Current plan
            </span>
          <% @trial_days > 0 -> %>
            <span class="px-2.5 py-0.5 rounded-full bg-basil/15 text-basil text-xs font-semibold">
              First month free
            </span>
          <% true -> %>
        <% end %>
      </div>
      <div class="text-3xl font-bold text-basil [font-variant-numeric:tabular-nums] mb-1">
        {nutritionist_monthly_price()}<span class="text-parchment-dim text-base font-normal">/mo</span>
      </div>
      <p class="text-parchment-dim text-sm mb-1">
        or {nutritionist_yearly_price()}/year
      </p>
      <p class="text-parchment-dim text-xs mb-6">
        Billed in euros (EUR); your bank converts at its own rate.
      </p>
      <ul class="grid sm:grid-cols-2 gap-x-6 gap-y-2.5 text-sm mb-6">
        <.feature_row text="Public profile and directory listing" included={true} />
        <.feature_row text="Booking & appointment calendar" included={true} />
        <.feature_row text="Client records & dietary history" included={true} />
        <.feature_row text="Literature assistant + research notes" included={true} />
        <.feature_row
          text={"#{@limits.pro_client_drafts} client meal-plan drafts / month"}
          included={true}
        />
        <.feature_row text={"#{@limits.pro_recipes} AI recipe generations / month"} included={true} />
        <.feature_row text={"#{@limits.pro_meal_plans} AI meal plans / month"} included={true} />
      </ul>

      <%= cond do %>
        <% @activating -> %>
          <.activating_note />
        <% @subscription.tier == "pro" -> %>
          <button
            phx-click="manage_subscription"
            class="w-full py-2.5 rounded-xl border border-ink-panel2 text-parchment hover:border-parchment-dim text-sm font-medium transition-colors"
          >
            Manage subscription
          </button>
        <% true -> %>
          <div class="flex flex-col gap-2">
            <button
              phx-click="subscribe_nutritionist"
              phx-value-interval="monthly"
              class={[
                "w-full py-2.5 rounded-xl text-sm transition-colors",
                if(@lead == :pro,
                  do: "bg-paprika hover:bg-paprika-soft text-ink font-bold",
                  else:
                    "border border-ink-panel2 text-parchment hover:border-parchment-dim font-medium"
                )
              ]}
            >
              <%= if @trial_days > 0 do %>
                Start free month — then {nutritionist_monthly_price()}/mo
              <% else %>
                Subscribe monthly — {nutritionist_monthly_price()}/mo
              <% end %>
            </button>
            <button
              phx-click="subscribe_nutritionist"
              phx-value-interval="yearly"
              class="w-full py-2.5 rounded-xl border border-ink-panel2 text-parchment hover:border-parchment-dim text-sm font-medium transition-colors"
            >
              <%= if @trial_days > 0 do %>
                Start free month — then {nutritionist_yearly_price()}/yr
              <% else %>
                Subscribe yearly — {nutritionist_yearly_price()}/yr
              <% end %>
            </button>
            <%= if @trial_days > 0 do %>
              <p class="text-parchment-dim text-xs text-center mt-1">
                No charge for {@trial_days} days. Your card is billed when the free month ends — cancel any time before then and you pay nothing.
              </p>
            <% end %>
          </div>
      <% end %>
    </div>
    """
  end

  # Shown in place of every subscribe button between the return from Stripe and
  # the webhook writing the tier, so a paid plan is never offered a second time.
  def activating_note(assigns) do
    ~H"""
    <p class="text-parchment-dim text-sm text-center py-2.5" data-role="activating-note">
      Activating your plan…
    </p>
    """
  end

  defp get_price_id("monthly") do
    Application.get_env(:mehungry, :stripe_pro_price_id, "")
  end

  defp get_price_id("yearly") do
    Application.get_env(:mehungry, :stripe_pro_yearly_price_id, "")
  end

  defp get_nutritionist_price_id("monthly") do
    Application.get_env(:mehungry, :stripe_nutritionist_price_id, "")
  end

  defp get_nutritionist_price_id("yearly") do
    Application.get_env(:mehungry, :stripe_nutritionist_yearly_price_id, "")
  end

  def monthly_price, do: @monthly_price_display
  def yearly_price, do: @yearly_price_display
  def nutritionist_monthly_price, do: @nutritionist_monthly_price_display
  def nutritionist_yearly_price, do: @nutritionist_yearly_price_display

  defp price_value("m3hungry_plus", "monthly"), do: @monthly_price_value
  defp price_value("m3hungry_plus", "yearly"), do: @yearly_price_value
  defp price_value("pro", "monthly"), do: @nutritionist_monthly_price_value
  defp price_value("pro", "yearly"), do: @nutritionist_yearly_price_value
  defp price_value(_tier, _interval), do: nil

  defp track_purchase(socket, params, subscription) do
    transaction_id = subscription.stripe_subscription_id || to_string(subscription.id)

    MehungryWeb.GoogleAnalytics.track(socket, "purchase", %{
      currency: "EUR",
      value: price_value(params["tier"], params["interval"]),
      transaction_id: transaction_id
    })
  end
end
