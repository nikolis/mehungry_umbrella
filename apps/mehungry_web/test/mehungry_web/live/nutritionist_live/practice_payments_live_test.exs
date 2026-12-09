defmodule MehungryWeb.NutritionistLive.PracticePaymentsLiveTest do
  @moduledoc """
  Worklist 6-F: Earnings lists sessions that took place unpaid and records what
  was paid at the practice; the session dialog records and clears it too.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.Appointment

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        specialization: "Dietitian",
        timezone: "Etc/UTC"
      })

    {:ok, service} =
      Professionals.create_service(%{
        professional_id: pro.id,
        name: "Follow-up",
        duration_minutes: 45,
        price_cents: 5000
      })

    at = NaiveDateTime.add(NaiveDateTime.utc_now(:second), -2 * 86_400)

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: pro.id,
        external_client_name: "Anna Walk-in",
        scheduled_at: at,
        ends_at: NaiveDateTime.add(at, 2700),
        title: "Follow-up",
        status: "accepted",
        professional_service_id: service.id
      })

    %{conn: log_in_user(conn, pro), pro: pro, appt: appt}
  end

  test "Earnings lists the unpaid session at its service price and records it", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/analytics")

    assert has_element?(view, "#unpaid-#{ctx.appt.id}", "Anna Walk-in")
    assert has_element?(view, "#unpaid-form-#{ctx.appt.id} input[name=amount][value='50.00']")

    html =
      view
      |> form("#unpaid-form-#{ctx.appt.id}", %{"amount" => "50.00", "method" => "cash"})
      |> render_submit()

    assert html =~ "Paid €50.00 · cash"
    refute has_element?(view, "#unpaid-#{ctx.appt.id}")
    assert html =~ "€50.00"
    assert Professionals.net_earnings_cents(ctx.pro.id) == 5000
  end

  test "No charge takes it off the list without adding money", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/analytics")
    view |> element("#unpaid-#{ctx.appt.id} button", "No charge") |> render_click()

    refute has_element?(view, "#unpaid-#{ctx.appt.id}")
    assert Professionals.net_earnings_cents(ctx.pro.id) == 0
  end

  test "the session dialog records a payment and can mark it unpaid", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/appointments")
    render_click(view, "edit_appointment", %{"id" => to_string(ctx.appt.id)})

    assert has_element?(view, "#practice-payment-form input[name=amount][value='50.00']")

    view
    |> form("#practice-payment-form", %{"amount" => "45", "method" => "card"})
    |> render_submit()

    assert has_element?(view, "#practice-payment", "Paid €45.00 · card")
    assert Repo.get!(Appointment, ctx.appt.id).practice_amount_cents == 4500

    view |> element("#practice-payment-clear") |> render_click()
    assert has_element?(view, "#practice-payment-form")
    refute Repo.get!(Appointment, ctx.appt.id).practice_paid_at
  end

  test "in Greek the amount box and the euros read the Greek way", ctx do
    Gettext.put_locale(MehungryWeb.Gettext, "el")
    assert MehungryWeb.PracticePaymentLabels.amount_input(5000) == "50,00"
    assert MehungryWeb.NumFmt.euros(125_050) == "1.250,50 €"
    Gettext.put_locale(MehungryWeb.Gettext, "en")
    assert MehungryWeb.PracticePaymentLabels.amount_input(5000) == "50.00"
    _ = ctx
  end
end
