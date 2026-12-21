defmodule Mehungry.ObanWorkers.AppointmentMailerWorker do
  @moduledoc """
  Sends appointment-related emails off the request cycle on the `:mailers`
  queue. Enqueued when a client requests an appointment and when a nutritionist
  accepts/declines it. Display strings (`professional_name`, `client_name`) and
  the CTA URL are supplied by the web caller (built from verified routes) so the
  core app never has to know web routing. The acceptance email carries an `.ics`
  calendar invite. A move made by the client (`"rescheduled_by_client"`, C-5) is
  queued by the core context itself, with the time the appointment had before.
  """

  use Oban.Worker, queue: :mailers, max_attempts: 3

  alias Mehungry.Accounts
  alias Mehungry.Professionals
  alias Mehungry.Professionals.PracticePayments
  alias Mehungry.Accounts.UserNotifier
  alias Mehungry.Repo

  @doc """
  Enqueue an appointment email. `kind` is `"requested"` | `"booked"` (an instant
  booking, → notifies the nutritionist) | `"accepted"` |
  `"declined"` | `"cancelled_by_client"` (→ notifies the nutritionist) |
  `"cancelled_by_professional"` (→ notifies the client, full-refund note) |
  `"rescheduled"` (→ notifies the client of the new time, with a fresh `.ics`) |
  `"rescheduled_by_client"` (→ tells the nutritionist the client moved it;
  `opts[:previous_at]` is the old start, UTC ISO-8601) |
  `"expired"` (→ tells the client their request lapsed unanswered) |
  `"payment_reminder"` (→ tells the client the session has no payment on
  record; queued only by `PracticePayments.send_reminder/2`, on the
  nutritionist's click).
  """
  def enqueue(kind, appointment_id, opts \\ %{}) do
    %{
      "kind" => kind,
      "appointment_id" => appointment_id,
      "professional_name" => opts[:professional_name],
      "client_name" => opts[:client_name],
      "cta_url" => opts[:cta_url],
      "previous_at" => opts[:previous_at]
    }
    |> new(job_opts(kind))
    |> Oban.insert()
  end

  # A node still on the previous release during a rolling deploy does not know
  # this kind and fails the job; the extra attempts outlast the deploy.
  defp job_opts("payment_reminder"), do: [max_attempts: 5]
  defp job_opts("rescheduled_by_client"), do: [max_attempts: 5]
  defp job_opts(_kind), do: []

  # Emails that go to the client.
  @to_client ~w(accepted declined expired rescheduled cancelled_by_professional payment_reminder)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"appointment_id" => id, "kind" => kind} = args}) do
    appointment =
      id
      |> Professionals.get_appointment!()
      |> Repo.preload([:professional, :client])

    # A client with no login yet has only an internal placeholder address
    # (5-D): there is nobody to email, and the nutritionist is told so.
    if kind in @to_client and no_real_email?(appointment.client),
      do: :ok,
      else: deliver(appointment, kind, args)
  end

  defp no_real_email?(%{email: email}), do: Mehungry.Accounts.placeholder_email?(email)
  defp no_real_email?(_client), do: false

  # The nutritionist's reminder that a session has no payment on record (C-6).
  # Checked again here with the rules of the click: a payment recorded, refunded
  # or disputed in the meantime, or an address that can't be written to, means
  # nothing is sent. (The interval is not re-checked — the click just set it.)
  defp deliver(appointment, "payment_reminder", _args) do
    if PracticePayments.remindable?(appointment) and
         PracticePayments.reminder_state(appointment) != :no_email do
      locale = user_locale(appointment.client)

      case UserNotifier.deliver_payment_reminder(
             appointment,
             Professionals.professional_display_name(appointment.professional_id),
             Mehungry.AppLinks.site_url("/#{locale}/my-nutritionist"),
             locale
           ) do
        {:ok, _email} -> :ok
        {:error, reason} -> {:error, reason}
      end
    else
      :ok
    end
  end

  defp deliver(appointment, kind, args) do
    # Callers in the web layer pass the names; jobs queued from the core
    # context (a reschedule) leave them out and they are looked up here.
    professional_name =
      args["professional_name"] ||
        Professionals.professional_display_name(appointment.professional_id)

    client_name = args["client_name"] || client_email(appointment)
    cta_url = args["cta_url"] || Mehungry.AppLinks.site_url("/home")

    # Each email is localized to the language of its *recipient* — the
    # nutritionist for requests/client-cancellations, the client otherwise.
    result =
      case kind do
        "requested" ->
          locale = user_locale(appointment.professional)
          UserNotifier.deliver_appointment_requested(appointment, client_name, cta_url, locale)

        # Instant booking: the nutritionist learns of a confirmed booking.
        "booked" ->
          locale = user_locale(appointment.professional)
          UserNotifier.deliver_appointment_booked(appointment, client_name, cta_url, locale)

        "accepted" ->
          locale = user_locale(appointment.client)

          UserNotifier.deliver_appointment_accepted(
            appointment,
            professional_name,
            cta_url,
            locale,
            questionnaire: questionnaire_link(appointment, locale),
            cancellation_rule: paid_cancellation_rule(appointment)
          )

        "declined" ->
          locale = user_locale(appointment.client)

          UserNotifier.deliver_appointment_declined(
            appointment,
            professional_name,
            cta_url,
            locale
          )

        "expired" ->
          locale = user_locale(appointment.client)

          UserNotifier.deliver_appointment_request_expired(
            appointment,
            professional_name,
            cta_url,
            locale
          )

        "cancelled_by_client" ->
          locale = user_locale(appointment.professional)

          UserNotifier.deliver_appointment_cancelled_by_client(
            appointment,
            client_name,
            cta_url,
            locale
          )

        "rescheduled" ->
          locale = user_locale(appointment.client)

          UserNotifier.deliver_appointment_rescheduled(
            appointment,
            professional_name,
            cta_url,
            locale
          )

        "rescheduled_by_client" ->
          locale = user_locale(appointment.professional)

          UserNotifier.deliver_appointment_moved_by_client(
            appointment,
            client_name,
            previous_at(args["previous_at"]),
            cta_url,
            locale
          )

        "cancelled_by_professional" ->
          locale = user_locale(appointment.client)

          UserNotifier.deliver_appointment_cancelled_by_professional(
            appointment,
            professional_name,
            cta_url,
            locale
          )
      end

    case result do
      {:ok, _email} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp previous_at(iso) when is_binary(iso) do
    case NaiveDateTime.from_iso8601(iso) do
      {:ok, at} -> at
      _ -> nil
    end
  end

  defp previous_at(_), do: nil

  defp client_email(%{client: %{email: email}}) when is_binary(email) do
    if Mehungry.Accounts.placeholder_email?(email), do: "there", else: email
  end

  defp client_email(_), do: "there"

  # The client is asked to fill in the questionnaire before their first
  # session, in the same email that confirms it (when they haven't started it).
  defp questionnaire_link(%{professional_id: pid, client_id: cid}, locale)
       when is_integer(cid) do
    case Professionals.questionnaire_request(pid, cid) do
      :answer ->
        {:answer, Mehungry.AppLinks.site_url("/#{locale}/nutritionist-onboarding/#{pid}")}

      :accept_invitation_first ->
        {:accept_invitation_first, Mehungry.AppLinks.site_url("/#{locale}/my-nutritionist")}

      nil ->
        nil
    end
  end

  defp questionnaire_link(_appointment, _locale), do: nil

  defp user_locale(%{id: id}) when not is_nil(id), do: Accounts.get_user_language(id)
  defp user_locale(_), do: "en"

  # The cancellation rule of a session paid online (D-12), for the accepted
  # email; nil when no card payment was captured, so nothing is said of refunds.
  defp paid_cancellation_rule(appointment) do
    case Mehungry.Professionals.get_payment_for_appointment(appointment.id) do
      %{status: "paid"} -> Mehungry.Professionals.cancellation_policy_for_appointment(appointment)
      _ -> nil
    end
  end
end
