defmodule Mehungry.Professionals.PayoutCountries do
  @moduledoc """
  The countries a nutritionist's practice can be registered in to take online
  payment through M3Hungry (Stripe Connect). The nutritionist picks one before
  starting Stripe onboarding, and it becomes the connected account's country,
  which Stripe never lets change afterwards.

  EU member states only at launch: our platform account is Greek and the
  bookings are charged `on_behalf_of` the nutritionist, which Stripe supports
  across the EU. The UK is left out until that cross-border case is confirmed
  with Stripe (see the go-live runbook).
  """

  # {ISO-3166 alpha-2, English name}, ordered by name with Greece first.
  @countries [
    {"GR", "Greece"},
    {"AT", "Austria"},
    {"BE", "Belgium"},
    {"BG", "Bulgaria"},
    {"HR", "Croatia"},
    {"CY", "Cyprus"},
    {"CZ", "Czechia"},
    {"DK", "Denmark"},
    {"EE", "Estonia"},
    {"FI", "Finland"},
    {"FR", "France"},
    {"DE", "Germany"},
    {"HU", "Hungary"},
    {"IE", "Ireland"},
    {"IT", "Italy"},
    {"LV", "Latvia"},
    {"LT", "Lithuania"},
    {"LU", "Luxembourg"},
    {"MT", "Malta"},
    {"NL", "Netherlands"},
    {"PL", "Poland"},
    {"PT", "Portugal"},
    {"RO", "Romania"},
    {"SK", "Slovakia"},
    {"SI", "Slovenia"},
    {"ES", "Spain"},
    {"SE", "Sweden"}
  ]

  @codes Enum.map(@countries, &elem(&1, 0))

  @doc "`{code, name}` pairs, Greece first, for a select."
  def all, do: @countries

  @doc "The allowed ISO-2 codes."
  def codes, do: @codes

  @doc "Whether `code` is an allowed payout country."
  def allowed?(code) when is_binary(code), do: String.upcase(code) in @codes
  def allowed?(_), do: false
end
