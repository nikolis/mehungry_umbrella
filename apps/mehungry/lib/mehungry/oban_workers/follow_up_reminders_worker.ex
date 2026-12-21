defmodule Mehungry.ObanWorkers.FollowUpRemindersWorker do
  @moduledoc """
  Hourly sweep for the follow-up reminders a nutritionist turns on in their
  practice settings (outside review D-7; `Mehungry.Professionals.FollowUpReminders`
  decides who is due). Email only — no notification or phone push.

    1. **Visit-note reminder** — one email per nutritionist per run listing the
       sessions due a note, each with a "Log visit" link to the client file.
    2. **Logging nudge** — one email to each quiet client, in the client's
       language, with a link to their calendar. Only while it is 09:00–19:59 in
       the nutritionist's timezone.
    3. **Quiet-clients digest** — once a month, on the first run from 09:00 in
       the nutritionist's timezone (same 09:00–19:59 window). Claimed even when
       the list is empty; nothing is sent then.

  Every reminder is claimed before it is sent, so the two production nodes or a
  retried job never send twice. Sending is best-effort: a failed email is
  logged and not retried (there is nothing left to claim). Recipients without a
  real address or login of their own are skipped
  (`ClientConnectionMailerWorker.emailable?/1`).

  Runs on `:mailers` (`config/config.exs` cron). For tests, `args["now"]` (an
  ISO 8601 UTC time) replaces the clock.
  """
  use Oban.Worker, queue: :mailers, max_attempts: 3

  require Logger

  alias Mehungry.{Accounts, AppLinks, Professionals, Repo}
  alias Mehungry.Accounts.{User, UserNotifier}
  alias Mehungry.ObanWorkers.ClientConnectionMailerWorker

  @send_hours 9..19

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    now = clock(args)

    note_reminders(now)
    logging_nudges(now)
    quiet_digests(now)
    :ok
  end

  defp clock(%{"now" => iso}) when is_binary(iso),
    do: iso |> NaiveDateTime.from_iso8601!() |> NaiveDateTime.truncate(:second)

  defp clock(_), do: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

  # 1. Visit notes — grouped so a busy day is one email, not one per session.
  defp note_reminders(now) do
    now
    |> Professionals.sessions_due_note_reminder()
    |> Enum.filter(&Professionals.claim_note_reminder(&1.appointment, now))
    |> Enum.group_by(& &1.profile)
    |> Enum.each(fn {profile, due} -> send_note_reminder(profile, due) end)
  end

  defp send_note_reminder(profile, due) do
    professional = Repo.get(User, profile.user_id)

    if emailable?(professional) do
      names = Professionals.client_full_names(profile.user_id)

      sessions =
        for %{appointment: a} <- due do
          %{
            name: names[a.client_id] || display_name(a.client),
            at: a.scheduled_at,
            url:
              AppLinks.site_url(
                "/nutritionist/clients/#{a.client_id}?tab=record&log_visit=#{a.id}"
              )
          }
        end

      UserNotifier.deliver_visit_note_reminder(
        professional.email,
        sessions,
        Mehungry.Time.tz(profile),
        AppLinks.site_url("/nutritionist"),
        locale(professional)
      )
      |> log_failure("visit-note reminder to professional #{profile.user_id}")
    end
  end

  # 2. Client nudges — only in the nutritionist's daytime.
  defp logging_nudges(now) do
    now
    |> Professionals.clients_due_logging_nudge()
    |> Enum.filter(&daytime?(&1.profile, now))
    |> Enum.filter(&Professionals.claim_logging_nudge(&1.assignment, now))
    |> Enum.each(&send_nudge/1)
  end

  defp send_nudge(%{assignment: assignment, profile: profile}) do
    client = assignment.client

    if emailable?(client) do
      locale = locale(client)

      UserNotifier.deliver_logging_nudge(
        client.email,
        Professionals.professional_display_name(profile.user_id),
        profile.logging_nudge_days,
        AppLinks.site_url("/#{locale}/calendar"),
        locale
      )
      |> log_failure("logging nudge for assignment #{assignment.id}")
    end
  end

  # 3. The monthly quiet-clients list.
  defp quiet_digests(now) do
    now
    |> Professionals.professionals_due_quiet_digest()
    |> Enum.filter(&daytime?(&1.profile, now))
    |> Enum.filter(&Professionals.claim_quiet_digest(&1.profile, &1.month_start, now))
    |> Enum.each(&send_digest(&1.profile, now))
  end

  defp send_digest(profile, now) do
    professional = Repo.get(User, profile.user_id)
    today = now |> Mehungry.Time.to_local(Mehungry.Time.tz(profile)) |> NaiveDateTime.to_date()
    clients = Professionals.list_quiet_clients(profile.user_id, today)

    if clients != [] and emailable?(professional) do
      UserNotifier.deliver_quiet_clients_digest(
        professional.email,
        clients,
        AppLinks.site_url("/nutritionist"),
        locale(professional)
      )
      |> log_failure("quiet-clients digest to professional #{profile.user_id}")
    end
  end

  defp daytime?(profile, now),
    do: Mehungry.Time.to_local(now, Mehungry.Time.tz(profile)).hour in @send_hours

  defp emailable?(%User{} = user), do: ClientConnectionMailerWorker.emailable?(user)
  defp emailable?(_), do: false

  defp display_name(%User{name: name}) when is_binary(name) and name != "", do: name
  defp display_name(%User{email: email}), do: email

  defp locale(%User{id: id}), do: if(Accounts.get_user_language(id) == "el", do: "el", else: "en")

  defp log_failure({:ok, _}, _what), do: :ok

  defp log_failure({:error, reason}, what),
    do: Logger.warning("FollowUpRemindersWorker: #{what} failed: #{inspect(reason)}")
end
