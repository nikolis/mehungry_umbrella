defmodule MehungryWeb.PublicPagesDontBlockTest do
  @moduledoc """
  Worklist 6-G: on the public nutritionist pages the language choice is a strip
  that covers nothing (not a full-screen dialog), booking has one label, the
  phone's Book bar sits above the cookie banner, and cities are written in the
  page's language.
  """
  use MehungryWeb.ConnCase

  alias Mehungry.Professionals
  alias MehungryWeb.CityNames

  defp public_profile do
    user = Mehungry.AccountsFixtures.user_fixture()

    {:ok, profile} =
      Professionals.create_professional_profile(%{
        user_id: user.id,
        specialization: "Clinical Dietitian",
        display_name: "Maria Papadaki",
        city: "Rethymno",
        bio: "Twenty years helping families in Crete eat well.",
        is_public: true,
        degree: "BSc Nutrition and Dietetics"
      })

    rows =
      for dow <- 0..6, do: %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[11:00:00]}

    {:ok, _} = Professionals.replace_availabilities(user.id, rows)
    profile
  end

  test "the directory offers languages in a strip, not a dialog over the page", %{conn: conn} do
    public_profile()
    html = conn |> get("/nutritionists") |> html_response(200)

    [chooser] = Regex.run(~r/<div[^>]*id="language-chooser"[^>]*>/, html)
    refute chooser =~ "role=\"dialog\""
    refute chooser =~ "fixed inset-0"
    # Above the site header, in the page flow.
    assert :binary.match(html, ~s(id="language-chooser")) < :binary.match(html, "<header")
  end

  test "the profile uses one label for booking", %{conn: conn} do
    profile = public_profile()
    html = conn |> get("/nutritionists/#{profile.slug}") |> html_response(200)

    assert html =~ "Book a session"

    for other <- ["Book a consultation", "Request an appointment", "Book an appointment"],
        do: refute(html =~ other, "found #{other}")
  end

  test "the phone's Book bar sits above the cookie banner", %{conn: conn} do
    profile = public_profile()
    html = conn |> get("/nutritionists/#{profile.slug}") |> html_response(200)

    assert html =~ ~s(id="profile-sticky-book")
    assert html =~ "bottom: var(--cookie-banner-h, 0px)"
    # The banner publishes its height while it is shown.
    assert html =~ ~s(id="cookie-consent-banner")
    assert html =~ "--cookie-banner-h"
  end

  test "cities in the page's language; the stored value stays the filter", %{conn: conn} do
    public_profile()

    html = conn |> get("/el/nutritionists?city=Rethymno") |> html_response(200)
    assert html =~ "Ρέθυμνο"
    assert html =~ ~s(value="Rethymno")

    html = build_conn() |> get("/en/nutritionists") |> html_response(200)
    assert html =~ "Rethymno"
  end

  test "CityNames writes the main cities in either script" do
    assert CityNames.localize("Rethymno", "el") == "Ρέθυμνο"
    assert CityNames.localize("rethimno", "el") == "Ρέθυμνο"
    assert CityNames.localize("Ηράκλειο", "en") == "Heraklion"
    assert CityNames.localize("Iraklio", "el") == "Ηράκλειο"
    assert CityNames.localize("Θεσσαλονικη", "el") == "Θεσσαλονίκη"
    assert CityNames.localize("Smallville", "el") == "Smallville"
    assert CityNames.localize(nil, "el") == nil
  end
end
