defmodule MehungryWeb.SelfGuidedLiveTest do
  # Not async: reads the shared ReferenceCache bundle.
  use MehungryWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Mehungry.Subscriptions

  setup do
    Mehungry.ReferenceCache.invalidate(:self_guided_bundle_v1)
    :ok
  end

  test "renders the self-guided story, features, pricing and questions", %{conn: conn} do
    {:ok, lv, html} = live(conn, "/en/eat-well")

    # The footer's "Pricing" opens this page's own prices, not the nutritionist ones.
    assert has_element?(lv, ~s(footer a[href="/en/eat-well#pricing"]), "Pricing")
    refute has_element?(lv, ~s(footer a[href="/en/for-nutritionists#pricing"]))
    assert html =~ "Know what&#39;s on your plate."
    assert html =~ "Then plan around it."
    assert html =~ ~s(id="how")
    assert html =~ "This is where M3Hungry comes in."
    assert html =~ ~s(id="features")
    assert html =~ "One list for the shop."
    assert html =~ ~s(id="nutritionist")
    assert html =~ ~s(id="pricing")
    assert html =~ "M3Hungry Plus"
    assert html =~ ~s(id="faq")
    assert html =~ "Is this medical advice?"
  end

  test "every sign-up button goes to plain /register, never the Pro flow", %{conn: conn} do
    {:ok, _lv, html} = live(conn, "/en/eat-well")
    assert html =~ ~s(href="/register")
    refute html =~ "/register?plan=pro"
    # Nutritionists are sent to their own page, not the front door.
    assert html =~ ~s(href="/en/for-nutritionists")
  end

  test "does not promise a nutritionist to find, or link the section to the directory", %{
    conn: conn
  } do
    {:ok, lv, html} = live(conn, "/en/eat-well")

    refute html =~ "you can find one on M3Hungry"
    refute has_element?(lv, ~s(#nutritionist a[href="/en/nutritionists"]))
    assert html =~ "If yours works on M3Hungry"
  end

  test "offers are read from the code that enforces them", %{conn: conn} do
    {:ok, _lv, html} = live(conn, "/en/eat-well")
    free_plans = Subscriptions.free_trial_meal_plans()
    assert html =~ "#{free_plans} AI meal plans to try"

    assert html =~
             "#{Subscriptions.monthly_limit("m3hungry_plus", "meal_plan")} AI meal plans / month"

    assert html =~ Mehungry.Subscriptions.Pricing.display("m3hungry_plus", "monthly")
  end

  test "with no tracked nutrients the copy drops the number", %{conn: conn} do
    {:ok, _lv, html} = live(conn, "/en/eat-well")

    if Mehungry.Food.count_tracked_nutrients() == 0 do
      assert html =~ "broken down nutrient by nutrient"
      refute html =~ "0 nutrients"
    end
  end

  test "renders in Greek under /el", %{conn: conn} do
    {:ok, _lv, html} = live(conn, "/el/eat-well")
    assert html =~ ~s(id="features")
    assert html =~ "/el/foods"
    assert html =~ "Και οργανωθείτε γύρω από αυτό."
    assert html =~ "Είναι αυτό ιατρική συμβουλή;"
  end
end
