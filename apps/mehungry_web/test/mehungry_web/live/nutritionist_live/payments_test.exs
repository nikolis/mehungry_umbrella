defmodule MehungryWeb.NutritionistLive.PaymentsTest do
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Subscriptions}

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist}
  end

  test "the free intro is off by default and can be switched on and off",
       %{conn: conn, nutritionist: n} do
    {:ok, view, html} = live(conn, "/nutritionist/payments")

    assert html =~ "Free 15-minute intro"
    assert html =~ "Offer it"
    # Seeded on mount, but off.
    assert [%{kind: "intro", active: false}] =
             Enum.filter(Professionals.list_services(n.id), &(&1.kind == "intro"))

    assert view |> element("#free-intro button") |> render_click() =~ "Stop offering"
    assert [%{kind: "intro"}] = Professionals.list_active_services(n.id)

    view |> element("#free-intro button") |> render_click()
    assert Professionals.list_active_services(n.id) == []
  end

  test "while online payment is off, the page says so and offers no payout setup", %{conn: conn} do
    {:ok, view, html} = live(conn, "/nutritionist/payments")

    assert html =~ "Online payment is coming soon"
    refute html =~ "Get paid through M3Hungry"
    refute html =~ "Connect payouts with Stripe"

    # A hand-sent event must not start Stripe onboarding either.
    assert render_click(view, "connect_stripe", %{}) =~ "Online payment is coming soon"
  end

  test "with online payment on, payout setup is offered", %{conn: conn} do
    Application.put_env(:mehungry, :consultation_payments_enabled, true)
    on_exit(fn -> Application.put_env(:mehungry, :consultation_payments_enabled, false) end)

    {:ok, _view, html} = live(conn, "/nutritionist/payments")

    assert html =~ "Get paid through M3Hungry"
    refute html =~ "Online payment is coming soon"
    # The fee, and that it is not returned when they cancel a paid session.
    assert html =~ "platform fee of 5% of the price plus €0.50"
    assert html =~ "€3.00 on a €50 session"
    assert html =~ "the fee comes out of your payouts"
  end

  test "with online payment on, the page states the cancellation rule and links to change it (D-12)",
       %{conn: conn, nutritionist: n} do
    Application.put_env(:mehungry, :consultation_payments_enabled, true)
    on_exit(fn -> Application.put_env(:mehungry, :consultation_payments_enabled, false) end)

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: n.id,
        display_name: "Dr. Rule",
        specialization: "Clinical",
        cancellation_policy: "strict"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/payments")

    assert has_element?(view, "#cancellation-rule-note", "48h or more before")

    assert has_element?(
             view,
             ~s(#cancellation-rule-note a[href="/nutritionist/availability#cancellation-rule"])
           )
  end

  test "before connecting, the nutritionist picks an EU country (no UK)", %{
    conn: conn,
    nutritionist: n
  } do
    Application.put_env(:mehungry, :consultation_payments_enabled, true)
    on_exit(fn -> Application.put_env(:mehungry, :consultation_payments_enabled, false) end)

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: n.id,
        display_name: "Dr. Test",
        specialization: "Clinical",
        city: "Athens",
        bio: "Clinical dietitian."
      })

    {:ok, view, html} = live(conn, "/nutritionist/payments")

    assert html =~ "Country where your practice is registered"
    assert has_element?(view, ~s|#payout-country option[value="GR"][selected]|)
    assert has_element?(view, ~s|#payout-country option[value="IE"]|)
    refute has_element?(view, ~s|#payout-country option[value="GB"]|)
  end

  test "adds a paid session", %{conn: conn, nutritionist: n} do
    {:ok, view, _html} = live(conn, "/nutritionist/payments")

    view |> element("button", "+ Session") |> render_click()

    html =
      view
      |> form("form", %{
        "professional_service" => %{
          "name" => "Initial consultation",
          "price_eur" => "40",
          "duration_minutes" => "60"
        }
      })
      |> render_submit()

    assert html =~ "Initial consultation"

    session = Enum.find(Professionals.list_services(n.id), &(&1.kind == "session"))
    assert session.price_cents == 4000
    assert session.duration_minutes == 60
  end

  test "adds a package with a session count", %{conn: conn, nutritionist: n} do
    {:ok, view, _html} = live(conn, "/nutritionist/payments")

    view |> element("button", "+ Package") |> render_click()

    view
    |> form("form", %{
      "professional_service" => %{
        "name" => "2-month support",
        "price_eur" => "130",
        "session_count" => "5"
      }
    })
    |> render_submit()

    package = Enum.find(Professionals.list_services(n.id), &(&1.kind == "package"))
    assert package.price_cents == 13_000
    assert package.session_count == 5
  end

  test "hides and deletes a session but never the intro", %{conn: conn, nutritionist: n} do
    {:ok, session} =
      Professionals.create_service(%{
        professional_id: n.id,
        kind: "session",
        name: "Follow-up",
        price_cents: 3000
      })

    {:ok, view, html} = live(conn, "/nutritionist/payments")

    # The intro row offers no Delete control.
    refute html =~ ~r/phx-value-id="#{intro_id(n)}"[^>]*>\s*Delete/

    view |> render_click("archive_service", %{"id" => to_string(session.id)})
    assert Professionals.get_service!(session.id).active == false

    view |> render_click("delete_service", %{"id" => to_string(session.id)})
    refute Enum.any?(Professionals.list_services(n.id), &(&1.id == session.id))

    # Deleting the intro is a no-op (guarded in the context).
    view |> render_click("delete_service", %{"id" => to_string(intro_id(n))})
    assert Enum.any?(Professionals.list_services(n.id), &(&1.kind == "intro"))
  end

  defp intro_id(n) do
    Enum.find(Professionals.list_services(n.id), &(&1.kind == "intro")).id
  end
end
