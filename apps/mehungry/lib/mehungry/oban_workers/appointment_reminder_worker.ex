defmodule Mehungry.ObanWorkers.AppointmentReminderWorker do
  @moduledoc """
  Hourly sweep that reminds both sides of a confirmed appointment that it starts
  within the next 24 hours: a notification (inbox + phone) and an email to the
  client and to the nutritionist, each in their own language, with the video
  link when there is one.

  Each appointment is reminded once: `Professionals.claim_appointment_reminder/1`
  stamps `reminder_sent_at` atomically before anything is sent, so the two
  production nodes or a retried job never send twice. Moving the appointment
  clears the stamp (`update_appointment/2`), so the new time gets its own
  reminder. Cancelled, declined and still-requested appointments are skipped.
  Runs on `:mailers` (`config/config.exs` cron).
  """
  use Oban.Worker, queue: :mailers, max_attempts: 3

  require Logger

  alias Mehungry.Accounts
  alias Mehungry.Accounts.{User, UserNotifier}
  alias Mehungry.{AppLinks, Notifications, Professionals, Repo}

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    sent =
      Professionals.appointments_due_reminder()
      |> Enum.filter(&Professionals.claim_appointment_reminder/1)
      |> Enum.map(&remind/1)
      |> length()

    if sent > 0, do: Logger.info("AppointmentReminderWorker: reminded #{sent} appointment(s)")
    :ok
  end

  defp remind(appointment) do
    appointment = Repo.preload(appointment, [:professional, :client])
    professional_name = Professionals.professional_display_name(appointment.professional_id)
    client_name = display_name(appointment.client)

    notify(
      appointment.client_id,
      appointment.professional_id,
      appointment,
      "client",
      professional_name
    )

    notify(
      appointment.professional_id,
      appointment.client_id,
      appointment,
      "professional",
      client_name
    )

    email(appointment, :client, professional_name, appointment.client, fn locale ->
      AppLinks.site_url("/#{locale}/my-nutritionist")
    end)

    email(appointment, :professional, client_name, appointment.professional, fn _locale ->
      AppLinks.site_url("/nutritionist/appointments")
    end)

    appointment
  end

  defp notify(recipient_id, actor_id, appointment, role, other_name) do
    Notifications.emit(recipient_id, "appointment_reminder",
      actor_id: actor_id,
      subject_type: "appointment",
      subject_id: appointment.id,
      data:
        Professionals.appointment_notification_data(appointment, role, %{
          "other_name" => other_name
        })
    )
  end

  # Best-effort: the reminder is already claimed, so a failed email is logged,
  # not retried (a retry would find nothing left to claim).
  defp email(appointment, role, other_name, %User{} = user, url_fun) do
    if emailable?(user) do
      locale = locale(user)

      case UserNotifier.deliver_appointment_reminder(
             appointment,
             role,
             other_name,
             url_fun.(locale),
             locale
           ) do
        {:ok, _} ->
          :ok

        {:error, reason} ->
          Logger.warning(
            "AppointmentReminderWorker: email to #{role} for appointment #{appointment.id} failed: #{inspect(reason)}"
          )
      end
    end
  end

  defp email(_appointment, _role, _other_name, _user, _url_fun), do: :ok

  defp display_name(%User{name: name}) when is_binary(name) and name != "", do: name
  defp display_name(%User{email: email}), do: email

  defp locale(%User{id: id}), do: if(Accounts.get_user_language(id) == "el", do: "el", else: "en")

  defp emailable?(%User{email: email} = user) do
    is_binary(email) and not String.ends_with?(email, "@facebook.user") and
      not Accounts.managed_unclaimed?(user)
  end
end
