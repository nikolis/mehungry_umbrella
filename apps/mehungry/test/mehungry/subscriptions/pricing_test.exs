defmodule Mehungry.Subscriptions.PricingTest do
  use ExUnit.Case, async: false

  alias Mehungry.Subscriptions.Pricing

  setup do
    prev = Application.get_env(:mehungry, :subscription_currencies)
    Application.put_env(:mehungry, :subscription_currencies, ["eur", "gbp"])

    on_exit(fn ->
      if prev,
        do: Application.put_env(:mehungry, :subscription_currencies, prev),
        else: Application.delete_env(:mehungry, :subscription_currencies)
    end)
  end

  test "euro prices are the ones the Stripe prices carry" do
    assert Pricing.display("pro", "monthly") == "€29.90"
    assert Pricing.display("pro", "yearly") == "€290"
    assert Pricing.display("m3hungry_plus", "monthly") == "€9.99"
    assert Pricing.display("m3hungry_plus", "yearly") == "€99"
  end

  test "pound prices" do
    assert Pricing.display("pro", "monthly", "gbp") == "£25.90"
    assert Pricing.display("pro", "yearly", "GBP") == "£249"
    assert Pricing.display("m3hungry_plus", "monthly", "gbp") == "£8.99"
    assert Pricing.display("m3hungry_plus", "yearly", "gbp") == "£89"
    assert Pricing.cents("pro", "monthly", "gbp") == 2590
  end

  test "Greek prices: decimal comma, symbol after the amount" do
    assert Pricing.display("pro", "monthly", "eur", "el") == "29,90\u00A0€"
    assert Pricing.display("pro", "yearly", "eur", "el") == "290\u00A0€"
    assert Pricing.display("pro", "monthly", "gbp", "el") == "25,90\u00A0£"
    assert Pricing.display("pro", "monthly", "eur", "en") == "€29.90"
  end

  test "value/3 is a number in major units" do
    assert Pricing.value("pro", "monthly", "gbp") == 25.9
    assert Pricing.value("pro", "yearly", "gbp") == 249
    assert Pricing.value("nope", "monthly") == nil
  end

  test "an unknown or disabled currency falls back to euros" do
    assert Pricing.display("pro", "monthly", "usd") == "€29.90"

    Application.put_env(:mehungry, :subscription_currencies, ["eur"])
    assert Pricing.currencies() == ["eur"]
    assert Pricing.normalize("gbp") == "eur"
    assert Pricing.display("pro", "monthly", "gbp") == "€29.90"
  end

  test "currency_options/0 lists every non-euro amount for the Stripe prices" do
    assert {"pro", "monthly", "gbp", 2590} in Pricing.currency_options()
    assert length(Pricing.currency_options()) == 4
  end
end
