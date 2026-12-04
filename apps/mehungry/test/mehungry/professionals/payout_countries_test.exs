defmodule Mehungry.Professionals.PayoutCountriesTest do
  use ExUnit.Case, async: true

  alias Mehungry.Professionals.PayoutCountries

  test "the 27 EU member states, Greece first, no UK" do
    assert length(PayoutCountries.codes()) == 27
    assert hd(PayoutCountries.all()) == {"GR", "Greece"}
    refute "GB" in PayoutCountries.codes()
  end

  test "allowed?/1 is case-insensitive and rejects anything else" do
    assert PayoutCountries.allowed?("ie")
    refute PayoutCountries.allowed?("GB")
    refute PayoutCountries.allowed?(nil)
  end
end
