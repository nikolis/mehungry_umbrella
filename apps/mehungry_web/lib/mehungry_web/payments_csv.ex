defmodule MehungryWeb.PaymentsCsv do
  @moduledoc """
  The nutritionist's payments as a CSV file for their accountant (outside
  review C-3): one line per row of `Mehungry.Professionals.list_payments/3`.

  The file format (language-dependent separator and decimal mark, byte-order
  mark, quoting, formula guard) is `MehungryWeb.Csv`. Amounts are plain numbers
  — no currency sign, no thousands mark — with the currency in its own column.
  """
  use Gettext, backend: MehungryWeb.Gettext

  alias MehungryWeb.{ClientNames, PracticePaymentLabels, SessionTitle}

  @doc """
  Encode `rows` as the file's bytes. `full_names` is
  `Professionals.client_full_names/1`; `tz` the practice timezone (nil = UTC).
  Uses the Gettext process locale for headers, separator and decimal mark.
  """
  def encode(rows, full_names, tz) do
    header =
      Enum.map(
        [
          gettext("Date"),
          gettext("Session date"),
          gettext("Client"),
          gettext("Service"),
          gettext("Paid by"),
          gettext("Amount"),
          gettext("Refunded"),
          gettext("Platform fee"),
          gettext("Net"),
          gettext("Currency"),
          gettext("Status")
        ],
        &{:text, &1}
      )

    lines =
      Enum.map(rows, fn row ->
        [
          {:text, date(row.ts, tz)},
          {:text, date(row.session_at, tz)},
          {:text, client_name(row, full_names)},
          {:text, service_label(row.service) || ""},
          {:text, method_label(row)},
          {:amount, row.gross_cents},
          {:amount, row.refunded_cents},
          {:amount, row.fee_cents},
          {:amount, row.net_cents},
          {:text, String.upcase(row.currency || "eur")},
          {:text, status_label(row)}
        ]
      end)

    MehungryWeb.Csv.encode([header | lines])
  end

  @doc "The client's name on a payment row — the same rule as the page."
  def client_name(%{client: %{} = client} = row, full_names),
    do: ClientNames.name(client, full_names) || row.external_client_name || gettext("Client")

  def client_name(row, _full_names), do: row.external_client_name || gettext("Client")

  @doc "The service's name for display, or nil when the row has none."
  def service_label(%{name: name} = service) when is_binary(name) and name != "",
    do: SessionTitle.service_label(service)

  def service_label(_service), do: nil

  @doc "How a payment was made: \"Online (card)\", \"Cash\", \"Card\", \"Bank transfer\"."
  def method_label(%{source: "online"}), do: gettext("Online (card)")
  def method_label(%{method: method}), do: PracticePaymentLabels.method_label(method)

  defp status_label(%{status: "partially_refunded"}), do: gettext("Partly refunded")
  defp status_label(%{status: "refunded"}), do: gettext("Refunded")
  defp status_label(_row), do: gettext("Paid")

  defp date(nil, _tz), do: ""

  defp date(%NaiveDateTime{} = utc, tz),
    do: utc |> Mehungry.Time.to_local(tz) |> NaiveDateTime.to_date() |> Date.to_iso8601()
end
