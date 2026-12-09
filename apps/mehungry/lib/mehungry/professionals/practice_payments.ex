defmodule Mehungry.Professionals.PracticePayments do
  @moduledoc """
  Payments taken at the practice (worklist 6-F): the nutritionist records what a
  session was paid — amount, cash / card / transfer, or no charge — on the
  session itself (`Appointment.practice_*`). Earnings counts these next to the
  Stripe ledger (`Professionals.net_earnings_cents/2` and the other aggregates
  read both), so a practice that takes payment in person no longer sees €0.

  A session already paid online (a Stripe payment that is authorized or kept)
  can't also be recorded here — that money is already counted.
  """
  import Ecto.Query

  alias Mehungry.Repo
  alias Mehungry.Professionals.{Appointment, AppointmentPayment}

  @online_statuses ~w(authorized paid partially_refunded)

  @doc """
  Records the session's payment. `attrs`: `"amount"` (euros, "50" / "50,00" /
  "50.5") and `"method"` (cash | card | transfer | free). `{:ok, appointment}`,
  `{:error, :not_found}`, `{:error, :paid_online}` or `{:error, changeset}`.
  """
  def record(professional_id, appointment_id, attrs) do
    with {:ok, appt} <- fetch(professional_id, appointment_id),
         :ok <- not_paid_online(appt) do
      appt
      |> Appointment.practice_payment_changeset(%{
        practice_amount_cents: amount_cents(attrs["amount"]),
        practice_payment_method: attrs["method"],
        practice_paid_at: NaiveDateTime.utc_now(:second)
      })
      |> Repo.update()
    end
  end

  @doc "Marks the session unpaid again (a mistaken record)."
  def clear(professional_id, appointment_id) do
    with {:ok, appt} <- fetch(professional_id, appointment_id) do
      appt
      |> Appointment.practice_payment_changeset(%{
        practice_amount_cents: nil,
        practice_payment_method: nil,
        practice_paid_at: nil
      })
      |> Repo.update()
    end
  end

  @doc """
  Confirmed sessions that have taken place and aren't paid: no payment recorded
  at the practice and none online. Newest first, with client and service.
  """
  def unpaid_sessions(professional_id, limit \\ 50) do
    now = NaiveDateTime.utc_now()

    from(a in Appointment,
      as: :appt,
      where:
        a.professional_id == ^professional_id and a.status == "accepted" and
          a.scheduled_at < ^now and is_nil(a.practice_paid_at),
      where:
        not exists(
          from(p in AppointmentPayment,
            where: p.appointment_id == parent_as(:appt).id and p.status in @online_statuses
          )
        ),
      order_by: [desc: a.scheduled_at],
      limit: ^limit,
      preload: [:client, :service]
    )
    |> Repo.all()
  end

  @doc """
  What the session should cost: the amount recorded, else its service's price,
  else nil (no price known — the nutritionist types it).
  """
  def expected_cents(%Appointment{practice_amount_cents: cents}) when is_integer(cents),
    do: cents

  def expected_cents(%Appointment{service: %{price_cents: cents}}) when is_integer(cents),
    do: cents

  def expected_cents(_appointment), do: nil

  @doc "Whether the session was paid online (then nothing is recorded here)."
  def paid_online?(%Appointment{id: id}) do
    Repo.exists?(
      from(p in AppointmentPayment,
        where: p.appointment_id == ^id and p.status in @online_statuses
      )
    )
  end

  @doc """
  "50" / "50,5" / "50.50" / "1.250,00" / "€ 50" → cents; nil when it isn't a
  number. A comma is the decimal mark when present (Greek); a dot before three
  digits at the end is a thousands mark.
  """
  def amount_cents(value) when is_integer(value), do: value * 100

  def amount_cents(value) when is_binary(value) do
    cleaned = value |> String.replace(~r/[€\s]/u, "")

    normalized =
      cond do
        String.contains?(cleaned, ",") ->
          cleaned |> String.replace(".", "") |> String.replace(",", ".")

        Regex.match?(~r/^\d{1,3}(\.\d{3})+$/, cleaned) ->
          String.replace(cleaned, ".", "")

        true ->
          cleaned
      end

    case Decimal.parse(normalized) do
      {d, ""} -> d |> Decimal.mult(100) |> Decimal.round(0) |> Decimal.to_integer()
      _ -> nil
    end
  end

  def amount_cents(_), do: nil

  defp fetch(professional_id, appointment_id) do
    case Repo.get_by(Appointment, id: appointment_id, professional_id: professional_id) do
      nil -> {:error, :not_found}
      appt -> {:ok, appt}
    end
  end

  defp not_paid_online(appt),
    do: if(paid_online?(appt), do: {:error, :paid_online}, else: :ok)
end
