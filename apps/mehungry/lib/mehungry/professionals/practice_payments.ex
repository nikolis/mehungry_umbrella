defmodule Mehungry.Professionals.PracticePayments do
  @moduledoc """
  Payments taken at the practice (worklist 6-F): the nutritionist records what a
  session was paid — amount, cash / card / transfer, or no charge — on the
  session itself (`Appointment.practice_*`). Earnings counts these next to the
  Stripe ledger (`Professionals.net_earnings_cents/2` and the other aggregates
  read both), so a practice that takes payment in person no longer sees €0.

  A session already paid online (a Stripe payment that is authorized or kept)
  can't also be recorded here — that money is already counted.

  The nutritionist can also email the client a reminder about an unpaid session
  (`send_reminder/2`, outside review C-6): sent only on their click, at most
  once every 7 days per session, never for a session whose card payment was
  refunded or is disputed. It records nothing about money.

  A session counted against a package the client bought
  (`Mehungry.Professionals.ClientPackages`, C-4) is not unpaid, gets no
  reminder, and can't have a payment recorded on it. A payment recorded on a
  session booked on a package service opens that package.
  """
  import Ecto.Query

  alias Mehungry.Accounts
  alias Mehungry.ObanWorkers.{AppointmentMailerWorker, ClientConnectionMailerWorker}
  alias Mehungry.Repo
  alias Mehungry.Professionals.{Appointment, AppointmentPayment, ClientPackages}

  @online_statuses ~w(authorized paid partially_refunded)

  # A card payment that was given back or is being contested: the session still
  # shows as unpaid, but the client is not sent a reminder about it.
  @no_reminder_statuses ~w(refunded disputed)

  @reminder_interval_days 7

  @doc """
  Records the session's payment. `attrs`: `"amount"` (euros, "50" / "50,00" /
  "50.5") and `"method"` (cash | card | transfer | free). `{:ok, appointment}`,
  `{:error, :not_found}`, `{:error, :paid_online}`, `{:error, :from_package}`
  (the session is counted against a package) or `{:error, changeset}`.

  A payment above zero on a session booked on a package service opens the
  client's package (`ClientPackages.after_practice_payment/1`); that step never
  fails the record.
  """
  def record(professional_id, appointment_id, attrs) do
    with {:ok, appt} <- fetch(professional_id, appointment_id),
         :ok <- not_paid_online(appt),
         :ok <- not_from_package(appt),
         {:ok, paid} <-
           appt
           |> Appointment.practice_payment_changeset(%{
             practice_amount_cents: amount_cents(attrs["amount"]),
             practice_payment_method: attrs["method"],
             practice_paid_at: NaiveDateTime.utc_now(:second)
           })
           |> Repo.update() do
      {:ok, ClientPackages.after_practice_payment(paid)}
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
    professional_id
    |> unpaid_query()
    |> order_by([a], desc: a.scheduled_at)
    |> limit(^limit)
    |> preload([:client, :service])
    |> Repo.all()
  end

  defp unpaid_query(professional_id) do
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
      # Counted against a package the client bought (C-4): not unpaid.
      where:
        not exists(
          from(p in ClientPackages.live_query(),
            where:
              p.id == parent_as(:appt).client_package_id and
                p.client_id == parent_as(:appt).client_id and
                p.professional_id == parent_as(:appt).professional_id
          )
        )
    )
  end

  # ── Reminder to the client (C-6) ────────────────────────────────────────────

  @doc "Days that must pass before another reminder can be sent for a session."
  def reminder_interval_days, do: @reminder_interval_days

  @doc """
  Of the given appointment ids, those with a card payment that was refunded or
  is disputed — no reminder is offered for them. One query, for the unpaid list.
  """
  def refunded_or_disputed_ids([]), do: MapSet.new()

  def refunded_or_disputed_ids(appointment_ids) do
    from(p in AppointmentPayment,
      where: p.appointment_id in ^appointment_ids and p.status in @no_reminder_statuses,
      distinct: true,
      select: p.appointment_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  @doc """
  Whether a reminder can be sent for the session now, from the appointment
  alone (no query; `:client` must be preloaded): `:no_email` — nobody to write
  to (an outside client, a client with no login yet, no real address);
  `{:wait, sent_at}` — one was sent less than #{@reminder_interval_days} days ago; `:ready`.
  """
  def reminder_state(%Appointment{} = appt, now \\ DateTime.utc_now()) do
    cond do
      not match?(%Accounts.User{}, appt.client) ->
        :no_email

      Accounts.placeholder_email?(appt.client.email) or
          not ClientConnectionMailerWorker.emailable?(appt.client) ->
        :no_email

      match?(%DateTime{}, appt.payment_reminder_sent_at) and
          DateTime.diff(now, appt.payment_reminder_sent_at, :second) <
            @reminder_interval_days * 86_400 ->
        {:wait, appt.payment_reminder_sent_at}

      true ->
        :ready
    end
  end

  @doc """
  Whether the session is still one a reminder may be sent for: unpaid (as in
  `unpaid_sessions/2`) and with no refunded or disputed card payment.
  """
  def remindable?(%Appointment{id: id, professional_id: professional_id}) do
    professional_id |> remindable_query() |> where([a], a.id == ^id) |> Repo.exists?()
  end

  @doc """
  Emails the client a reminder that the session has no payment on record, and
  stamps `payment_reminder_sent_at`. The session must be the professional's own
  and still unpaid. `{:ok, appointment}`, `{:error, :not_found}` (also a paid,
  future, refunded or disputed session, or someone else's),
  `{:error, :no_email}` or `{:error, {:too_soon, sent_at}}`.
  """
  def send_reminder(professional_id, appointment_id) do
    with {:ok, id} <- integer_id(appointment_id),
         %Appointment{} = appt <- remindable_appointment(professional_id, id),
         :ready <- reminder_state(appt) do
      claim_and_enqueue(appt)
    else
      :no_email -> {:error, :no_email}
      {:wait, sent_at} -> {:error, {:too_soon, sent_at}}
      _ -> {:error, :not_found}
    end
  end

  defp remindable_query(professional_id) do
    from(a in unpaid_query(professional_id),
      where:
        not exists(
          from(p in AppointmentPayment,
            where: p.appointment_id == parent_as(:appt).id and p.status in @no_reminder_statuses
          )
        )
    )
  end

  defp remindable_appointment(professional_id, id) do
    professional_id
    |> remindable_query()
    |> where([a], a.id == ^id)
    |> preload(:client)
    |> Repo.one()
  end

  # The stamp is the lock: two clicks (two tabs, two nodes) race on this
  # conditional update and only one queues the email.
  defp claim_and_enqueue(%Appointment{id: id} = appt) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    cutoff = DateTime.add(now, -@reminder_interval_days * 86_400, :second)

    result =
      Repo.transaction(fn ->
        {count, _} =
          Repo.update_all(
            from(a in Appointment,
              where:
                a.id == ^id and
                  (is_nil(a.payment_reminder_sent_at) or a.payment_reminder_sent_at <= ^cutoff)
            ),
            set: [payment_reminder_sent_at: now]
          )

        with 1 <- count,
             {:ok, _job} <- AppointmentMailerWorker.enqueue("payment_reminder", id) do
          %{appt | payment_reminder_sent_at: now}
        else
          0 -> Repo.rollback(:too_soon)
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, appt} ->
        {:ok, appt}

      {:error, :too_soon} ->
        stamp =
          Repo.one(from(a in Appointment, where: a.id == ^id, select: a.payment_reminder_sent_at))

        {:error, {:too_soon, stamp}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp integer_id(id) when is_integer(id), do: {:ok, id}

  defp integer_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {int, ""} -> {:ok, int}
      _ -> :error
    end
  end

  defp integer_id(_), do: :error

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

  defp not_from_package(appt),
    do: if(ClientPackages.covered_by_other?(appt), do: {:error, :from_package}, else: :ok)
end
