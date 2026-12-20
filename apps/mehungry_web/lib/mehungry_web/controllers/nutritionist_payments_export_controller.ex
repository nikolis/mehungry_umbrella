defmodule MehungryWeb.NutritionistPaymentsExportController do
  @moduledoc """
  The Earnings page's "Download CSV" (outside review C-3): the nutritionist's
  own payments for a period, as a file for their accountant.

  The rows are always those of the signed-in nutritionist — no id is read from
  the request — and the period is resolved by `MehungryWeb.EarningsRange`, the
  same code the page uses, so the file holds exactly the list on screen. Like
  the Earnings page itself, it needs the nutritionist subscription.
  """
  use MehungryWeb, :controller

  require Logger

  alias Mehungry.{Professionals, Subscriptions}
  alias MehungryWeb.{EarningsRange, PaymentsCsv}

  def show(conn, params) do
    user = conn.assigns.current_user

    if Subscriptions.nutritionist?(user.id) do
      tz = Professionals.professional_timezone(user.id)
      period = EarningsRange.resolve(params, tz)
      cap = Professionals.payment_export_cap()
      rows = Professionals.list_payments(user.id, period.range, limit: cap + 1)

      if length(rows) > cap do
        Logger.warning(
          "Payments CSV export for user #{user.id} hit the #{cap}-row cap; the file was cut short"
        )
      end

      body =
        rows
        |> Enum.take(cap)
        |> PaymentsCsv.encode(Professionals.client_full_names(user.id), tz)

      conn
      |> put_resp_header("cache-control", "private, no-store")
      |> send_download({:binary, body},
        filename: filename(period),
        content_type: "text/csv",
        charset: "utf-8"
      )
    else
      conn
      |> put_flash(
        :error,
        gettext("The nutritionist workspace is part of Pro. Start Pro to open it.")
      )
      |> redirect(to: "/upgrade?plan=pro")
    end
  end

  defp filename(%{from: %Date{} = from, to: %Date{} = to}),
    do: "m3hungry-payments-#{Date.to_iso8601(from)}_#{Date.to_iso8601(to)}.csv"

  defp filename(_period), do: "m3hungry-payments-all.csv"
end
