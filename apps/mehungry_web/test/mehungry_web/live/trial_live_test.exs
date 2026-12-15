defmodule MehungryWeb.TrialLiveTest do
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.BetaSignups

  describe "public trial signup page" do
    test "leads with the published apps, then the signup form", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/trial")
      assert html =~ "The M3Hungry app is live"
      assert html =~ "play.google.com/store/apps/details?id=com.mehungry.app"
      assert html =~ "utm_medium%3Dtrial"
      assert html =~ "/images/google-play-badge-en.png"
      assert html =~ "trademarks of Google LLC"
      assert html =~ "apps.apple.com/app/m3hungry/id6829215390?ct=web-trial"
      assert html =~ "/images/app-store-badge-en.svg"
      assert html =~ "trademarks of Apple Inc."
      assert html =~ "mailto:nikolisgal@gmail.com"
      assert html =~ "Keep me posted"
    end

    test "registering stores the email and shows a thank-you", %{conn: conn} do
      {:ok, lv, _html} = live(conn, "/trial")

      html =
        lv
        |> form("form[phx-submit='submit']", beta_signup: %{email: "newtester@example.com"})
        |> render_submit()

      assert html =~ "on the list!"
      assert BetaSignups.count() == 1
    end

    test "registering stores the selected platforms", %{conn: conn} do
      {:ok, lv, _html} = live(conn, "/trial")

      lv
      |> form("form[phx-submit='submit']",
        beta_signup: %{email: "picky@example.com", platforms: ["ios", "web"]}
      )
      |> render_submit()

      signup = Enum.find(BetaSignups.list_beta_signups(), &(&1.email == "picky@example.com"))
      assert signup.platforms == ["ios", "web"]
    end

    test "registering the same email twice stays friendly (idempotent)", %{conn: conn} do
      {:ok, _} = BetaSignups.create_beta_signup(%{"email" => "dupe@example.com"})

      {:ok, lv, _html} = live(conn, "/trial")

      html =
        lv
        |> form("form[phx-submit='submit']", beta_signup: %{email: "dupe@example.com"})
        |> render_submit()

      assert html =~ "on the list!"
      assert BetaSignups.count() == 1
    end

    test "the remove-me box removes a registered email", %{conn: conn} do
      {:ok, _} = BetaSignups.create_beta_signup(%{"email" => "leaving@example.com"})

      {:ok, lv, _html} = live(conn, "/trial")

      html =
        lv
        |> form("form[phx-submit='remove']", remove: %{email: "leaving@example.com"})
        |> render_submit()

      assert html =~ "been removed from the list."
      assert BetaSignups.count() == 0
    end
  end

  describe "unsubscribe link (controller)" do
    test "removes the signup for a valid token and redirects with a flash", %{conn: conn} do
      {:ok, s} = BetaSignups.create_beta_signup(%{"email" => "bye@example.com"})

      conn = get(conn, "/trial/unsubscribe/#{s.unsubscribe_token}")

      assert redirected_to(conn) == "/trial"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "bye@example.com"
      assert BetaSignups.count() == 0
    end

    test "shows an error flash for an invalid token", %{conn: conn} do
      conn = get(conn, "/trial/unsubscribe/bogus-token")

      assert redirected_to(conn) == "/trial"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "invalid"
    end
  end
end
