defmodule MehungryWeb.NutritionistPaymentsExportControllerTest do
  @moduledoc """
  The Earnings page's CSV download (outside review C-3): the signed-in
  nutritionist's own payments for a period, in the page's language, with
  spreadsheet formulas neutralised.
  """
  use MehungryWeb.ConnCase

  alias Mehungry.{Professionals, Subscriptions}

  @path "/nutritionist/analytics/payments.csv"
  @bom <<0xEF, 0xBB, 0xBF>>

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()
    client = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(nutritionist.id)

    {:ok, _} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client.id,
        full_name: "Maria Exported"
      })

    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist, client: client}
  end

  defp appointment(prof_id, attrs) do
    n = System.unique_integer([:positive])

    at =
      NaiveDateTime.utc_now()
      |> NaiveDateTime.add(-n * 3600 - 3600)
      |> NaiveDateTime.truncate(:second)

    {:ok, appt} =
      Professionals.create_appointment(
        Map.merge(
          %{
            professional_id: prof_id,
            scheduled_at: at,
            ends_at: NaiveDateTime.add(at, 1800),
            title: "C",
            status: "accepted"
          },
          attrs
        )
      )

    appt
  end

  defp online(prof_id, client_id, attrs) do
    appt = appointment(prof_id, %{client_id: client_id})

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

    appt
  end

  defp practice(prof_id, appt_attrs, amount, method \\ "cash") do
    appt = appointment(prof_id, appt_attrs)

    {:ok, appt} =
      Professionals.PracticePayments.record(prof_id, appt.id, %{
        "amount" => amount,
        "method" => method
      })

    appt
  end

  defp lines(body) do
    assert @bom <> rest = body
    assert String.ends_with?(rest, "\r\n")
    String.split(rest, "\r\n", trim: true)
  end

  test "downloads this month's payments as a CSV attachment", %{
    conn: conn,
    nutritionist: n,
    client: c
  } do
    online(n.id, c.id, %{
      amount_cents: 6000,
      platform_fee_cents: 300,
      refunded_amount_cents: 1000,
      status: "partially_refunded"
    })

    practice(n.id, %{client_id: c.id}, "35,50", "transfer")
    # Last year's payment is not in "this month".
    online(n.id, c.id, %{amount_cents: 9900, captured_at: ~N[2025-03-03 10:00:00]})

    conn = get(conn, @path)
    body = response(conn, 200)
    today = Date.to_iso8601(Date.utc_today())

    assert [content_type] = get_resp_header(conn, "content-type")
    assert content_type =~ "text/csv"
    assert content_type =~ "utf-8"
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ "attachment"
    assert disposition =~ ~r/m3hungry-payments-\d{4}-\d\d-01_#{today}\.csv/
    assert get_resp_header(conn, "cache-control") == ["private, no-store"]

    assert [header | rows] = lines(body)

    assert header ==
             ~s("Date","Session date","Client","Service","Paid by","Amount","Refunded","Platform fee","Net","Currency","Status")

    assert length(rows) == 2

    assert Enum.any?(rows, fn row ->
             row =~
               ~s|"Maria Exported","","Online (card)","60.00","10.00","3.00","47.00","EUR","Partly refunded"|
           end)

    assert Enum.any?(rows, fn row ->
             row =~
               ~s("Maria Exported","","Bank transfer","35.50","0.00","0.00","35.50","EUR","Paid")
           end)

    assert Enum.all?(rows, &String.starts_with?(&1, ~s("#{today}",")))
    refute body =~ "99.00"
  end

  test "range=all reaches back; from/to pick the days", %{conn: conn, nutritionist: n, client: c} do
    online(n.id, c.id, %{amount_cents: 9900, captured_at: ~N[2025-03-03 10:00:00]})
    online(n.id, c.id, %{amount_cents: 7700, captured_at: ~N[2025-04-04 10:00:00]})

    all = get(conn, @path, %{"range" => "all"})
    assert response(all, 200) =~ "99.00"
    assert response(all, 200) =~ "77.00"
    assert hd(get_resp_header(all, "content-disposition")) =~ "m3hungry-payments-all.csv"

    march = get(conn, @path, %{"from" => "2025-03-01", "to" => "2025-03-31"})
    body = response(march, 200)
    assert body =~ ~s("2025-03-03")
    assert body =~ "99.00"
    refute body =~ "77.00"

    assert hd(get_resp_header(march, "content-disposition")) =~
             "m3hungry-payments-2025-03-01_2025-03-31.csv"
  end

  test "a Greek session gets semicolons, decimal commas and Greek headers", %{
    conn: conn,
    nutritionist: n,
    client: c
  } do
    practice(n.id, %{client_id: c.id}, "35,50")

    body =
      conn
      |> Plug.Conn.put_session("locale", "el")
      |> get(@path)
      |> response(200)

    assert [header, row] = lines(body)

    assert header =~
             ~s("Ποσό";"Επιστράφηκε";"Προμήθεια πλατφόρμας";"Καθαρό";"Νόμισμα";"Κατάσταση")

    assert row =~ ~s(;"35,50";"0,00";"0,00";"35,50";"EUR";)
    refute row =~ "35.50"
  end

  test "a name that is a spreadsheet formula is neutralised", %{conn: conn, nutritionist: n} do
    practice(n.id, %{external_client_name: ~s|=HYPERLINK("http://evil.example","pay")|}, "20")
    practice(n.id, %{external_client_name: "+3069"}, "21")

    body = conn |> get(@path) |> response(200)

    assert body =~ ~s|"'=HYPERLINK(""http://evil.example"",""pay"")"|
    assert body =~ ~s("'+3069")
    refute body =~ ~s|,"=HYPERLINK|
  end

  test "a refunded payment keeps its negative net as a number", %{
    conn: conn,
    nutritionist: n,
    client: c
  } do
    online(n.id, c.id, %{
      amount_cents: 2000,
      platform_fee_cents: 100,
      refunded_amount_cents: 2000,
      status: "refunded"
    })

    assert conn |> get(@path) |> response(200) =~
             ~s("20.00","20.00","1.00","-1.00","EUR","Refunded")
  end

  test "only the signed-in nutritionist's rows, whatever the params say", %{
    conn: conn,
    nutritionist: a,
    client: c
  } do
    online(a.id, c.id, %{amount_cents: 4400})

    b = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(b.id)
    online(b.id, c.id, %{amount_cents: 8800})

    b_conn = build_conn() |> log_in_user(b)

    body =
      b_conn
      |> get(@path, %{
        "range" => "all",
        "professional_id" => to_string(a.id),
        "professional_user_id" => to_string(a.id),
        "id" => to_string(a.id)
      })
      |> response(200)

    assert body =~ "88.00"
    refute body =~ "44.00"
    # A's file name for the client is A's, never shown to B.
    refute body =~ "Maria Exported"

    refute conn |> get(@path, %{"range" => "all"}) |> response(200) =~ "88.00"
  end

  test "needs the nutritionist plan, and a login" do
    plain = Mehungry.AccountsFixtures.user_fixture()

    conn = build_conn() |> log_in_user(plain) |> get(@path)
    assert redirected_to(conn) == "/upgrade?plan=pro"

    conn = get(build_conn(), @path)
    assert redirected_to(conn) == "/login"
  end
end
