defmodule MehungryWeb.NutritionistLive.AnalyticsLiveTest do
  @moduledoc """
  Smoke tests for the Earnings & pipeline page (`/nutritionist/analytics`):
  it renders for a fresh pro (empty state), shows revenue once a payment lands,
  survives range/dimension switching, and is gated to nutritionists.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Subscriptions}

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()
    client = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(nutritionist.id)
    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist, client: client}
  end

  defp seed_paid(prof_id, client_id) do
    sched = NaiveDateTime.add(NaiveDateTime.utc_now(), 3600) |> NaiveDateTime.truncate(:second)

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: prof_id,
        client_id: client_id,
        scheduled_at: sched,
        ends_at: NaiveDateTime.add(sched, 3600),
        title: "C",
        status: "accepted"
      })

    {:ok, _} =
      Professionals.create_appointment_payment(%{
        appointment_id: appt.id,
        professional_id: prof_id,
        client_id: client_id,
        amount_cents: 5000,
        currency: "eur",
        platform_fee_cents: 250,
        status: "paid"
      })
  end

  test "a fresh pro sees the empty-revenue state + the KPI tiles", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/nutritionist/analytics")

    assert html =~ "Earnings"
    assert html =~ "Net earned"
    assert html =~ "In flight"
    assert html =~ "Pending requests"
    assert html =~ "No revenue recorded yet"
  end

  test "revenue shows once a consultation is captured", %{
    conn: conn,
    nutritionist: n,
    client: c
  } do
    seed_paid(n.id, c.id)

    # Default range is "this month"; the just-captured payment lands in it.
    {:ok, _view, html} = live(conn, "/nutritionist/analytics")

    assert html =~ "€47.50"
    refute html =~ "No revenue recorded yet"
  end

  test "switching time range and breakdown dimension re-renders", %{
    conn: conn,
    nutritionist: n,
    client: c
  } do
    seed_paid(n.id, c.id)
    {:ok, view, _html} = live(conn, "/nutritionist/analytics")

    assert render_click(view, "set_range", %{"range" => "all"}) =~ "All time"
    assert render_click(view, "set_dimension", %{"dim" => "outcome"}) =~ "Where it came from"
    assert render_click(view, "set_dimension", %{"dim" => "returning"}) =~ "Net earned"
  end

  test "a non-nutritionist is redirected away", %{conn: conn} do
    plain = Mehungry.AccountsFixtures.user_fixture()

    assert {:error, {:redirect, %{to: "/upgrade?plan=pro"}}} =
             live(log_in_user(conn, plain), "/nutritionist/analytics")
  end

  # ── Payments list + custom range (outside review C-2, C-3) ───────────────────

  defp seed_payment(prof_id, client_id, attrs) do
    n = System.unique_integer([:positive])
    sched = NaiveDateTime.add(~N[2031-01-01 09:00:00], n * 3600)

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: prof_id,
        client_id: client_id,
        scheduled_at: sched,
        ends_at: NaiveDateTime.add(sched, 1800),
        title: "C",
        status: "accepted"
      })

    {:ok, _} =
      Professionals.create_appointment_payment(
        Map.merge(
          %{
            appointment_id: appt.id,
            professional_id: prof_id,
            client_id: client_id,
            amount_cents: 5000,
            currency: "eur",
            platform_fee_cents: 250,
            status: "paid"
          },
          attrs
        )
      )
  end

  defp seed_practice(prof_id, client_id, amount) do
    n = System.unique_integer([:positive])

    at =
      NaiveDateTime.utc_now()
      |> NaiveDateTime.add(-n * 3600 - 3600)
      |> NaiveDateTime.truncate(:second)

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: prof_id,
        client_id: client_id,
        scheduled_at: at,
        ends_at: NaiveDateTime.add(at, 1800),
        title: "C",
        status: "accepted"
      })

    {:ok, appt} =
      Professionals.PracticePayments.record(prof_id, appt.id, %{
        "amount" => amount,
        "method" => "cash"
      })

    appt
  end

  test "the payments list shows client, amount, fee and net for online and practice rows",
       %{conn: conn, nutritionist: n, client: c} do
    {:ok, _} =
      Professionals.create_client_record(%{
        professional_id: n.id,
        user_id: c.id,
        full_name: "Maria Listed"
      })

    seed_payment(n.id, c.id, %{amount_cents: 6000, platform_fee_cents: 300})
    seed_practice(n.id, c.id, "35")

    # Somebody else's money never shows here.
    other = Mehungry.AccountsFixtures.user_fixture()
    seed_payment(other.id, c.id, %{amount_cents: 9900, platform_fee_cents: 495})

    {:ok, view, _html} = live(conn, "/nutritionist/analytics")
    list = view |> element("#payments-list") |> render()

    assert list =~ "Maria Listed"
    assert list =~ "€60.00"
    assert list =~ "€3.00"
    assert list =~ "€57.00"
    assert list =~ "Paid online"
    assert list =~ "€35.00"
    assert list =~ "Paid at the practice · cash"
    refute list =~ "€99.00"
    refute list =~ "No payments in this period."
    refute has_element?(view, "#payments-more")

    # The link asks for the period on screen, by name.
    assert view |> element("#payments-csv") |> render() =~
             ~s(href="/nutritionist/analytics/payments.csv?range=month")

    render_click(view, "set_range", %{"range" => "all"})

    assert view |> element("#payments-csv") |> render() =~
             ~s(href="/nutritionist/analytics/payments.csv?range=all")
  end

  test "a custom range scopes the list and the tile, and names its dates",
       %{conn: conn, nutritionist: n, client: c} do
    seed_payment(n.id, c.id, %{})

    seed_payment(n.id, c.id, %{
      amount_cents: 8000,
      platform_fee_cents: 400,
      captured_at: ~N[2026-01-10 10:00:00]
    })

    {:ok, view, _html} = live(conn, "/nutritionist/analytics")

    html = render_click(view, "set_range", %{"range" => "custom"})
    assert html =~ ~s(id="earnings-dates")
    assert html =~ "€47.50"

    html =
      view
      |> form("#earnings-dates", %{"from" => "2026-01-01", "to" => "2026-01-31"})
      |> render_change()

    assert html =~ "1 Jan 2026 – 31 Jan 2026"
    assert html =~ "€76.00"
    refute html =~ "€47.50"

    assert view |> element("#payments-csv") |> render() =~ "from=2026-01-01&amp;to=2026-01-31"

    # A cleared date box leaves the page as it is.
    html = render_change(view, "set_dates", %{"from" => "", "to" => "2026-01-31"})
    assert html =~ "1 Jan 2026 – 31 Jan 2026"

    html =
      view
      |> form("#earnings-dates", %{"from" => "2025-06-01", "to" => "2025-06-30"})
      |> render_change()

    assert html =~ "No payments in this period."
  end

  test "\"Show more\" pages the list 25 at a time", %{conn: conn, nutritionist: n, client: c} do
    for i <- 1..26 do
      seed_payment(n.id, c.id, %{
        amount_cents: 1000 + i,
        platform_fee_cents: 0,
        captured_at: NaiveDateTime.add(~N[2026-02-01 10:00:00], i * 60)
      })
    end

    {:ok, view, _html} = live(conn, "/nutritionist/analytics")
    render_click(view, "set_range", %{"range" => "all"})

    assert has_element?(view, "#payments-more")
    assert view |> element("#payments") |> render() |> String.split("<li") |> length() == 26
    # The oldest (€10.01) is on the second page.
    refute render(view) =~ "€10.01"

    view |> element("#payments-more") |> render_click()

    refute has_element?(view, "#payments-more")
    assert render(view) =~ "€10.01"
    assert view |> element("#payments") |> render() |> String.split("<li") |> length() == 27
  end

  test "renders on the practice's clock when a timezone is set", %{
    conn: conn,
    nutritionist: n,
    client: c
  } do
    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: n.id,
        display_name: "Dr. Zone",
        specialization: "Clinical nutrition",
        timezone: "Europe/Athens"
      })

    # 22:30 UTC on 30 Nov is already 1 Dec in Athens.
    seed_payment(n.id, c.id, %{captured_at: ~N[2026-11-30 22:30:00]})

    {:ok, view, _html} = live(conn, "/nutritionist/analytics")
    render_click(view, "set_range", %{"range" => "custom"})

    html =
      view
      |> form("#earnings-dates", %{"from" => "2026-12-01", "to" => "2026-12-01"})
      |> render_change()

    assert view |> element("#payments-list") |> render() =~ "1 Dec 2026"
    assert html =~ "€47.50"
  end

  test "a profile timezone the tz database doesn't know reads as UTC, not a crash", %{
    conn: conn,
    nutritionist: n,
    client: c
  } do
    import Ecto.Query

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: n.id,
        display_name: "Dr. Legacy",
        specialization: "Clinical nutrition"
      })

    Mehungry.Repo.update_all(
      from(p in Mehungry.Professionals.ProfessionalProfile, where: p.user_id == ^n.id),
      set: [timezone: "Not/AZone"]
    )

    seed_paid(n.id, c.id)

    {:ok, view, _html} = live(conn, "/nutritionist/analytics")
    assert render(view) =~ "€47.50"
  end
end
