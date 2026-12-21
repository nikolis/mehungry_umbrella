defmodule MehungryWeb.TermsPaymentsTest do
  # Not async: toggles the global :consultation_payments_enabled flag.
  use MehungryWeb.ConnCase, async: false

  setup do
    prev = Application.get_env(:mehungry, :consultation_payments_enabled)

    on_exit(fn ->
      if is_nil(prev),
        do: Application.delete_env(:mehungry, :consultation_payments_enabled),
        else: Application.put_env(:mehungry, :consultation_payments_enabled, prev)
    end)
  end

  test "while online payment is off, §6 says so and has no refund terms", %{conn: conn} do
    Application.put_env(:mehungry, :consultation_payments_enabled, false)

    html = conn |> get("/terms") |> html_response(200)

    assert html =~ "Online payment for consultations is coming soon"
    refute html =~ "Stripe Connect"
    refute html =~ "Consultation bookings — cancellation"
    refute html =~ "cancellation-rules"
  end

  test "with online payment on, §6 carries the payment and refund terms", %{conn: conn} do
    Application.put_env(:mehungry, :consultation_payments_enabled, true)

    html = conn |> get("/terms") |> html_response(200)

    assert html =~ "Stripe Connect"
    assert html =~ "Consultation bookings — cancellation"
    # The fee and that it is not returned on a cancellation (2026-12-12).
    assert html =~ ~r/platform fee is 5%\s+of the consultation price plus €0\.50/
    assert html =~ ~r/except the\s+platform fee/
    refute html =~ "coming soon"
  end

  test "with online payment on, the three cancellation rules are printed from the code (D-12)",
       %{conn: conn} do
    Application.put_env(:mehungry, :consultation_payments_enabled, true)

    html = conn |> get("/terms") |> html_response(200)

    assert html =~ ~s(id="cancellation-rules")

    for {key, full, half} <- [{"flexible", 12, 2}, {"standard", 24, 4}, {"strict", 48, 12}] do
      assert html =~ ~s(data-policy="#{key}")
      assert html =~ ~r/#{full} hours or more before/
      assert html =~ ~r/Between #{half} and #{full} hours/
    end

    assert html =~ ~r/shown to you before you pay/
  end
end
