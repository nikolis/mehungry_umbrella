defmodule MehungryWeb.LandingLiveTest do
  # Not async: these tests read (and one clears) the shared `ReferenceCache`
  # landing bundle.
  use MehungryWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  describe "GET /welcome (front door)" do
    test "renders the story, the three audiences, questions and closing", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/welcome")

      assert html =~ "Every change on your plate"
      assert html =~ "begins with a reason."
      assert html =~ ~s(id="story")
      assert html =~ "This is where M3Hungry comes in."
      assert html =~ ~s(id="for-you")
      assert html =~ "Made for the way you eat."
      assert html =~ "Nutritionists"
      assert html =~ "Clients"
      assert html =~ "Self-guided"
      assert html =~ ~s(id="faq")
      assert html =~ "Start where you are."
    end

    test "is a front door: no practice slider, no pricing, no Pro sign-up", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/welcome")

      refute html =~ ~s(id="practice")
      refute html =~ ~s(id="pricing")
      refute html =~ "register?plan=pro"
      refute html =~ "€29.90"
    end

    test "each audience has its own way in", %{conn: conn} do
      {:ok, lv, _html} = live(conn, "/en/welcome")

      assert has_element?(lv, ~s(#for-you a[href="/en/for-nutritionists"]))
      assert has_element?(lv, ~s(#for-you a[href="/en/nutritionists"]))
      assert has_element?(lv, ~s(#for-you a[href="/en/eat-well"]))

      for scope <- [
            ~s(section[aria-labelledby="hero-heading"]),
            ~s(section[aria-labelledby="cta-heading"])
          ] do
        assert has_element?(
                 lv,
                 ~s(#{scope} a[href="/en/for-nutritionists"]),
                 "I'm a nutritionist"
               )

        assert has_element?(lv, ~s(#{scope} a[href="/en/eat-well"]), "changing how I eat")
        assert has_element?(lv, ~s(#{scope} a[href="/en/nutritionists"]))
      end
    end

    test "scroll motion is a hook over a complete static page", %{conn: conn} do
      {:ok, lv, html} = live(conn, "/welcome")

      assert has_element?(lv, ~s(#landing[phx-hook="LandingScroll"]))
      # The dead render carries no hidden-until-JS state.
      refute html =~ "lp-enhanced"
    end

    test "shows the Android app on the clients card and in the footer, not as a CTA", %{
      conn: conn
    } do
      {:ok, _lv, html} = live(conn, "/welcome")

      assert html =~ "/images/google-play-badge-en.png"
      assert html =~ "utm_medium%3Dlanding"
      assert html =~ "utm_medium%3Dlanding_footer"
      assert html =~ "trademarks of Google LLC"
    end

    test "the nutrient figure is counted, never typed in", %{conn: conn} do
      Mehungry.ReferenceCache.clear()
      {:ok, _lv, html} = live(conn, "/welcome")

      case Mehungry.Food.count_tracked_nutrients() do
        0 -> assert html =~ "Nutrients tracked from USDA data"
        count -> assert html =~ "#{count} nutrients tracked, from USDA data"
      end
    end

    test "nav offers sign in, a menu and a language switch; footer logo is legible", %{conn: conn} do
      {:ok, lv, html} = live(conn, "/welcome")

      assert has_element?(lv, ~s(nav a[href="/login"]))
      assert has_element?(lv, ~s(details#landing-menu a[href="#for-you"]))
      assert html =~ "/users/language/el?return_to="
      assert html =~ "/users/language/en?return_to="
      assert has_element?(lv, ~s(#footer-logo-wrap[style*="--logo-text-color"]))
    end

    test "the Greek page is translated", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/el/welcome")

      assert html =~ "Φτιαγμένο για τον τρόπο που τρώτε."
      assert html =~ "Εδώ μπαίνει το M3Hungry."
      refute html =~ "Made for the way you eat."
      refute html =~ "This is where M3Hungry comes in."
      refute html =~ "Start where you are."
    end
  end
end
