defmodule Mehungry.Subscriptions do
  @moduledoc """
  Manages user subscription tiers and AI feature quota enforcement.

  Tiers: "free"          (0 recipe / 0 meal_plan per month; a confirmed user gets 2 meal plans total as a free trial),
         "m3hungry_plus" (15 recipe / 4 meal_plan per month — consumer premium),
         "pro"           (30 recipe / 10 meal_plan per month — professional/nutritionist).

  Two meal-plan features are metered separately:

    * `"meal_plan"` — a person's **own** plan (`UserMealPlanAgent`: calendar,
      blueprint plans, mobile "Plan with AI").
    * `"nutritionist_meal_plan"` — a nutritionist drafting a **client's** week
      (`NutritionistMealPlanAgent`). Pro only: 40 per month.

  **Free trial:** a free-tier user with a **confirmed** email gets
  2 own meal-plan generations **in total** (lifetime, not per month) before
  they need M3Hungry Plus — see `check_quota/3` / `quota_status/2`.
  """

  import Ecto.Query
  alias Mehungry.Repo
  alias Mehungry.Subscriptions.{UserSubscription, AiUsage}

  @monthly_limits %{
    "free" => %{
      "recipe_generation" => 0,
      "meal_plan" => 0,
      "nutritionist_meal_plan" => 0,
      "graphic_generation" => 0
    },
    "m3hungry_plus" => %{
      "recipe_generation" => 15,
      "meal_plan" => 4,
      "nutritionist_meal_plan" => 0,
      "graphic_generation" => 10
    },
    "pro" => %{
      "recipe_generation" => 30,
      "meal_plan" => 10,
      "nutritionist_meal_plan" => 40,
      "graphic_generation" => 30
    }
  }

  # ── Subscription ──────────────────────────────────────────────────────────────

  def get_subscription(user_id) do
    case Repo.get_by(UserSubscription, user_id: user_id) do
      nil -> %UserSubscription{user_id: user_id, tier: "free", status: "active"}
      sub -> sub
    end
  end

  def upsert_subscription(user_id, attrs) do
    case Repo.get_by(UserSubscription, user_id: user_id) do
      nil ->
        %UserSubscription{}
        |> UserSubscription.changeset(Map.put(attrs, :user_id, user_id))
        |> Repo.insert()

      existing ->
        existing
        |> UserSubscription.changeset(attrs)
        |> Repo.update()
    end
  end

  def activate_pro(user_id, stripe_customer_id, stripe_subscription_id, period_end) do
    upsert_subscription(user_id, %{
      tier: "m3hungry_plus",
      status: "active",
      stripe_customer_id: stripe_customer_id,
      stripe_subscription_id: stripe_subscription_id,
      period_start: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second),
      period_end: period_end
    })
  end

  @doc """
  Activates the nutritionist ("pro") tier after a Stripe checkout.

  `status` is the Stripe subscription status (`"trialing"` during the free
  month, else `"active"`). Any Stripe `pro` activation uses up the free month
  (`nutritionist_trial_used_at` is stamped if still nil), so cancelling and
  re-subscribing later never yields a second trial.
  """
  def activate_nutritionist(
        user_id,
        stripe_customer_id,
        stripe_subscription_id,
        period_end,
        status \\ "active"
      ) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
    existing = Repo.get_by(UserSubscription, user_id: user_id)

    upsert_subscription(user_id, %{
      tier: "pro",
      status: status,
      stripe_customer_id: stripe_customer_id,
      stripe_subscription_id: stripe_subscription_id,
      period_start: now,
      period_end: period_end,
      nutritionist_trial_used_at: (existing && existing.nutritionist_trial_used_at) || now
    })
  end

  @nutritionist_trial_days 30

  @doc """
  Length in days of the nutritionist ("pro") free trial a first-time subscriber
  gets — the figure public pages (the landing page) advertise. Per-user
  eligibility is `nutritionist_trial_days/1`.
  """
  def nutritionist_trial_length_days, do: @nutritionist_trial_days

  @doc """
  Days of free trial a user's next nutritionist ("pro") checkout should get:
  `#{@nutritionist_trial_days}` if they have never activated `pro` through Stripe
  and are not on `pro` now, else `0`. One free month per user, ever.
  """
  def nutritionist_trial_days(user_id) do
    case Repo.get_by(UserSubscription, user_id: user_id) do
      nil -> @nutritionist_trial_days
      %UserSubscription{tier: "pro"} -> 0
      %UserSubscription{nutritionist_trial_used_at: nil} -> @nutritionist_trial_days
      _ -> 0
    end
  end

  @doc """
  Grants a user the nutritionist ("pro") tier manually, without Stripe billing.

  Used by admins to comp nutritionist access from the user management page.
  Leaves the Stripe fields untouched so an admin grant is distinguishable from a
  paid subscription (no `stripe_subscription_id`).
  """
  def grant_nutritionist(user_id) do
    grant_tier(user_id, "pro")
  end

  @doc """
  Grants a user the consumer "m3hungry_plus" tier manually, without Stripe billing.

  Used by admins to comp Plus access from the user management page. Like
  `grant_nutritionist/1`, Stripe fields stay untouched so the grant is
  distinguishable from a paid subscription.
  """
  def grant_plus(user_id) do
    grant_tier(user_id, "m3hungry_plus")
  end

  defp grant_tier(user_id, tier) do
    upsert_subscription(user_id, %{
      tier: tier,
      status: "active",
      period_start: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
    })
  end

  @doc """
  Revokes a user's subscription, dropping them back to the free tier.

  For admin-granted (comped) access this is a clean removal; for a Stripe-billed
  subscription the billing side should be canceled in Stripe separately.
  """
  def revoke_subscription(user_id) do
    upsert_subscription(user_id, %{tier: "free", status: "canceled"})
  end

  def cancel_subscription(stripe_subscription_id) do
    case Repo.get_by(UserSubscription, stripe_subscription_id: stripe_subscription_id) do
      nil ->
        {:error, :not_found}

      sub ->
        sub
        |> UserSubscription.changeset(%{tier: "free", status: "canceled"})
        |> Repo.update()
    end
  end

  def update_subscription_status(stripe_subscription_id, status, period_end \\ nil) do
    case Repo.get_by(UserSubscription, stripe_subscription_id: stripe_subscription_id) do
      nil ->
        {:error, :not_found}

      sub ->
        attrs =
          if period_end do
            %{status: status, period_end: period_end}
          else
            %{status: status}
          end

        sub |> UserSubscription.changeset(attrs) |> Repo.update()
    end
  end

  @owner_email "nikolisgal@gmail.com"

  @doc "The platform owner's email (always treated as Pro)."
  def owner_email, do: @owner_email

  # Lifetime (not monthly) own-meal-plan generations a confirmed free user gets
  # before having to subscribe to M3Hungry Plus.
  @free_trial_meal_plans 2

  def free_trial_meal_plans, do: @free_trial_meal_plans

  # ── Quota ─────────────────────────────────────────────────────────────────────

  @doc """
  Returns :ok if the user has remaining quota for feature this month,
  or {:error, :quota_exceeded}.
  """
  def check_quota(user_id, feature, in_flight \\ 0) do
    user = Mehungry.Accounts.get_user!(user_id)

    if user.email == @owner_email do
      :ok
    else
      {used, limit} = allowance(user, get_subscription(user_id), feature)

      cond do
        limit == 0 -> {:error, :quota_exceeded}
        used + in_flight < limit -> :ok
        true -> {:error, :quota_exceeded}
      end
    end
  end

  # {used, limit} for the user's current allowance. A confirmed free-tier user's
  # own meal plans are a lifetime trial (counted over all time); every other
  # tier/feature is the monthly limit counted over the current month.
  defp allowance(user, subscription, feature) do
    if free_trial?(user, subscription, feature) do
      {get_usage_all_time(user.id, feature), @free_trial_meal_plans}
    else
      case monthly_limit(subscription.tier, feature) do
        0 -> {0, 0}
        limit -> {get_usage_this_month(user.id, feature), limit}
      end
    end
  end

  defp free_trial?(user, subscription, "meal_plan") do
    monthly_limit(subscription.tier, "meal_plan") == 0 and not is_nil(user.confirmed_at)
  end

  defp free_trial?(_user, _subscription, _feature), do: false

  @doc "How many times a user has ever used a feature."
  def get_usage_all_time(user_id, feature) do
    Repo.one(
      from u in AiUsage,
        where: u.user_id == ^user_id and u.feature == ^feature,
        select: count(u.id)
    )
  end

  @doc "Records one use of a feature for the user."
  def record_usage(user_id, feature) do
    %AiUsage{}
    |> AiUsage.changeset(%{
      user_id: user_id,
      feature: feature,
      used_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
    })
    |> Repo.insert()
  end

  @doc "How many times a user has used a feature in the current calendar month."
  def get_usage_this_month(user_id, feature) do
    start_of_month = Date.beginning_of_month(Date.utc_today())
    {:ok, start_dt} = NaiveDateTime.new(start_of_month, ~T[00:00:00])

    Repo.one(
      from u in AiUsage,
        where:
          u.user_id == ^user_id and
            u.feature == ^feature and
            u.used_at >= ^start_dt,
        select: count(u.id)
    )
  end

  @doc """
  Returns {used, limit} for a user+feature: this month's usage against the
  monthly limit, or — for a confirmed free user's `"meal_plan"` — lifetime usage
  against the free trial allowance.
  """
  def quota_status(user_id, feature) do
    case Repo.get(Mehungry.Accounts.User, user_id) do
      nil -> {0, 0}
      user -> allowance(user, get_subscription(user_id), feature)
    end
  end

  def monthly_limit(tier, feature) do
    @monthly_limits
    |> Map.get(tier, @monthly_limits["free"])
    |> Map.get(feature, 0)
  end

  def pro?(user_id) do
    owner?(user_id) or get_subscription(user_id).tier in ["m3hungry_plus", "pro"]
  end

  @doc """
  Whether `user_id` was a nutritionist whose Pro subscription has ended: a
  subscription record exists and is no longer on the Pro tier (Stripe's
  `customer.subscription.deleted` sets it to free). Never the owner. Their
  public profile is hidden and they can't be booked (P1-08).
  """
  def lapsed_nutritionist?(user_id) do
    not owner?(user_id) and
      match?(
        %UserSubscription{tier: tier} when tier != "pro",
        Repo.get_by(UserSubscription, user_id: user_id)
      )
  end

  def nutritionist?(user_id) do
    owner?(user_id) or get_subscription(user_id).tier == "pro"
  end

  defp owner?(user_id) do
    case Repo.get(Mehungry.Accounts.User, user_id) do
      nil -> false
      user -> user.email == @owner_email
    end
  end

  @doc "Returns a map of %{user_id => UserSubscription} for all users that have a subscription row."
  def subscriptions_by_user_id do
    Repo.all(UserSubscription)
    |> Map.new(fn sub -> {sub.user_id, sub} end)
  end
end
