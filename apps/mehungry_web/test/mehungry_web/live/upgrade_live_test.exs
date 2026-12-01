defmodule MehungryWeb.UpgradeLiveTest do
  @moduledoc false

  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  alias Mehungry.Subscriptions

  setup [:register_and_log_in_user]

  test "pro (nutritionist) users do not see M3Hungry Plus subscribe buttons", %{
    conn: conn,
    user: user
  } do
    {:ok, _sub} =
      Subscriptions.upsert_subscription(user.id, %{
        tier: "pro",
        status: "active"
      })

    {:ok, _index_live, html} = live(conn, "/upgrade")

    assert html =~ "Included in your Pro plan"
    refute html =~ "Subscribe monthly — "
  end

  test "pro users cannot trigger the subscribe event for M3Hungry Plus", %{
    conn: conn,
    user: user
  } do
    {:ok, _sub} =
      Subscriptions.upsert_subscription(user.id, %{
        tier: "pro",
        status: "active"
      })

    {:ok, index_live, _html} = live(conn, "/upgrade")

    html =
      index_live
      |> render_hook("subscribe", %{"interval" => "monthly"})

    assert html =~ "Your Pro plan already includes everything in M3Hungry Plus."
  end

  test "free users see M3Hungry Plus subscribe buttons", %{conn: conn} do
    {:ok, _index_live, html} = live(conn, "/upgrade")

    assert html =~ "Subscribe monthly — "
    refute html =~ "Included in your Pro plan"
  end

  test "a nutritionist who never had pro is offered the free month", %{conn: conn} do
    {:ok, _index_live, html} = live(conn, "/upgrade")

    assert html =~ "First month free"
    assert html =~ "Start free month — then €29.90/mo"
  end

  test "a user who already used the free month is not offered it again", %{
    conn: conn,
    user: user
  } do
    {:ok, _} = Subscriptions.activate_nutritionist(user.id, "cus_x", "sub_x", nil, "trialing")
    {:ok, _} = Subscriptions.cancel_subscription("sub_x")

    {:ok, _index_live, html} = live(conn, "/upgrade")

    refute html =~ "First month free"
    assert html =~ "Subscribe monthly — €29.90/mo"
  end

  describe "which audience the page leads with" do
    test "a consumer gets the AI headline with the Pro card last", %{conn: conn} do
      {:ok, _index_live, html} = live(conn, "/upgrade")

      assert html =~ "Unlock AI Features"
      refute html =~ "Start your practice"
      assert position(html, "M3Hungry Plus</h2>") < position(html, ~s(id="pro"))
    end

    test "a nutritionist from the landing funnel gets the Pro card first", %{conn: conn} do
      {:ok, _index_live, html} = live(conn, "/upgrade?plan=pro")

      assert html =~ "Start your practice"
      refute html =~ "Unlock AI Features"
      refute html =~ "Most popular"
      assert position(html, ~s(id="pro")) < position(html, "M3Hungry Plus</h2>")
    end

    test "a Pro subscriber gets the Pro-led page without the query", %{conn: conn, user: user} do
      {:ok, _sub} = Subscriptions.upsert_subscription(user.id, %{tier: "pro", status: "active"})

      {:ok, _index_live, html} = live(conn, "/upgrade")

      assert html =~ "Your Pro plan"
      assert position(html, ~s(id="pro")) < position(html, "M3Hungry Plus</h2>")
    end

    test "the Pro card lists what the nutritionist landing page sold", %{conn: conn} do
      {:ok, _index_live, html} = live(conn, "/upgrade?plan=pro")

      assert html =~ "Public profile and directory listing"
      assert html =~ "Literature assistant + research notes"

      assert html =~
               "#{Subscriptions.monthly_limit("pro", "nutritionist_meal_plan")} client meal-plan drafts / month"
    end

    test "neither layout advertises payouts or the old brand spelling", %{conn: conn} do
      for path <- ["/upgrade", "/upgrade?plan=pro"] do
        {:ok, _index_live, html} = live(conn, path)

        refute html =~ ~r/payout/i
        refute html =~ "Mehungry Plus"
      end
    end

    test "the Free card does not promise AI recipes the quota does not grant", %{conn: conn} do
      {:ok, _index_live, html} = live(conn, "/upgrade")

      assert Subscriptions.monthly_limit("free", "recipe_generation") == 0
      refute html =~ "3 AI recipe generations"
    end
  end

  defp position(html, needle) do
    {index, _length} = :binary.match(html, needle)
    index
  end
end
