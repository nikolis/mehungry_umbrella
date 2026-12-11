defmodule Mehungry.Subscriptions.Pricing do
  @moduledoc """
  The one table of subscription prices, per tier × interval × currency.

  Every surface that shows or reports a subscription price reads it from here
  (the `/upgrade` page, the landing pages, the mobile plans endpoint, the GA4
  purchase events) and `Billing.StripeHandler.ensure_currency_options/0` writes
  the same amounts onto the Stripe prices, so what a visitor sees is what
  Checkout charges.

  The euro amount is each Stripe price's own amount. Every other currency is a
  *currency option* on that same price (no extra price IDs). A currency is only
  offered when it is listed in `config :mehungry, :subscription_currencies`
  (`SUBSCRIPTION_CURRENCIES`, default `eur`) — turn one on only after its
  amounts are on the Stripe prices, or checkout in that currency fails.
  """

  @default_currency "eur"

  # Minor units (cents / pence).
  @prices %{
    {"m3hungry_plus", "monthly"} => %{"eur" => 999, "gbp" => 899},
    {"m3hungry_plus", "yearly"} => %{"eur" => 9900, "gbp" => 8900},
    {"pro", "monthly"} => %{"eur" => 2990, "gbp" => 2590},
    {"pro", "yearly"} => %{"eur" => 29_000, "gbp" => 24_900}
  }

  @symbols %{"eur" => "€", "gbp" => "£"}

  @doc "The currency every price exists in (the Stripe prices' own currency)."
  def default_currency, do: @default_currency

  @doc "Currencies a visitor can be shown and charged in, default first."
  def currencies do
    enabled =
      :mehungry
      |> Application.get_env(:subscription_currencies, [@default_currency])
      |> Enum.filter(&Map.has_key?(@symbols, &1))

    Enum.uniq([@default_currency | enabled])
  end

  @doc "Normalize any input to an enabled currency code; unknown → the default."
  def normalize(currency) when is_binary(currency) do
    code = String.downcase(currency)
    if code in currencies(), do: code, else: @default_currency
  end

  def normalize(_), do: @default_currency

  @doc "The symbol for `currency` (\"€\", \"£\")."
  def symbol(currency), do: Map.fetch!(@symbols, normalize(currency))

  @doc "Price in minor units, or nil for an unknown tier/interval."
  def cents(tier, interval, currency \\ @default_currency) do
    case @prices[{tier, interval}] do
      nil -> nil
      by_currency -> Map.get(by_currency, normalize(currency))
    end
  end

  @doc """
  Display string: symbol + amount, decimals only when there are any
  (`"€29.90"`, `"£249"`). Nil for an unknown tier/interval.

  With `locale` `"el"` it is written the Greek way: decimal comma, symbol
  after the amount (`"29,90 €"`).
  """
  def display(tier, interval, currency \\ @default_currency, locale \\ "en") do
    case cents(tier, interval, currency) do
      nil -> nil
      cents -> written(cents, symbol(currency), locale)
    end
  end

  defp written(cents, symbol, "el"),
    do: String.replace(format(cents), ".", ",") <> "\u00A0" <> symbol

  defp written(cents, symbol, _locale), do: symbol <> format(cents)

  @doc "Price as a number in major units (for analytics events), or nil."
  def value(tier, interval, currency \\ @default_currency) do
    case cents(tier, interval, currency) do
      nil -> nil
      cents when rem(cents, 100) == 0 -> div(cents, 100)
      cents -> cents / 100
    end
  end

  @doc """
  Every non-default amount, as `[{tier, interval, currency, cents}]` — what has
  to exist as currency options on the Stripe prices.
  """
  def currency_options do
    for {{tier, interval}, by_currency} <- @prices,
        {currency, cents} <- by_currency,
        currency != @default_currency,
        do: {tier, interval, currency, cents}
  end

  defp format(cents) when rem(cents, 100) == 0, do: Integer.to_string(div(cents, 100))
  defp format(cents), do: :erlang.float_to_binary(cents / 100, decimals: 2)
end
