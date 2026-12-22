defmodule Mehungry.Professionals.FollowUpReminders do
  @moduledoc """
  Follow-up reminders (outside review D-7): three emails a nutritionist turns on
  in their practice settings (Availability page), all off until they do. Sent by
  `Mehungry.ObanWorkers.FollowUpRemindersWorker`; this module only decides who
  is due and claims each reminder so it goes out once.

    * **Visit-note reminder** (`note_reminder_hours`) — to the nutritionist, a
      chosen number of hours after a session with a client that has no visit
      note yet. A session counts when it is confirmed (`accepted`), with a
      platform client who is still connected, and its end time has passed. A
      visit linked to it, or an unlinked visit on the session's local date,
      counts as its note. Only sessions whose reminder time fell in the last
      48 hours are considered, so turning the setting on never mails a backlog.
    * **Logging nudge** (`logging_nudge_days`) — to a connected client who has
      logged nothing on their calendar for that many days
      (`Mehungry.History.last_logged_at/3`), once per quiet spell: another one
      only after they log again and then go quiet again. Only clients who have
      given health-data consent (`Professionals.clinical_consent_granted?/1`):
      the nudge rests on what they log, which the nutritionist may only act on
      with that consent.
    * **Quiet-clients digest** (`quiet_digest_enabled`) — to the nutritionist,
      once per month in their timezone: every client with no visit in 30+ days
      (`Professionals.list_quiet_clients/2`).

  Every function is scoped by the professional (the profile's `user_id`), and
  only nutritionists with an active Pro subscription
  (`Mehungry.Subscriptions.nutritionist?/1`) get anything.
  """

  import Ecto.Query, warn: false

  alias Mehungry.{History, Repo, Subscriptions}

  alias Mehungry.Professionals.{
    Appointment,
    ConsultationNote,
    ProfessionalClient,
    ProfessionalProfile,
    TutorClientAssignment
  }

  @note_window_hours 48

  # ---------------------------------------------------------------------------
  # Visit-note reminder

  @doc """
  Sessions whose visit-note reminder is due at `now` (UTC `NaiveDateTime`):
  `[%{appointment: appt (client preloaded), profile: profile}]`.
  """
  def sessions_due_note_reminder(%NaiveDateTime{} = now) do
    floor = NaiveDateTime.add(now, -@note_window_hours * 3600, :second)

    connected =
      from(t in TutorClientAssignment,
        where:
          t.professional_id == parent_as(:a).professional_id and
            t.client_id == parent_as(:a).client_id,
        select: 1
      )

    linked_note =
      from(n in ConsultationNote, where: n.appointment_id == parent_as(:a).id, select: 1)

    from(a in Appointment,
      as: :a,
      join: p in ProfessionalProfile,
      on: p.user_id == a.professional_id,
      where: a.status == "accepted" and not is_nil(a.client_id),
      where: is_nil(a.note_reminder_sent_at) and not is_nil(p.note_reminder_hours),
      where:
        fragment(
          "coalesce(?, ?) + make_interval(hours => ?) <= ?",
          a.ends_at,
          a.scheduled_at,
          p.note_reminder_hours,
          ^now
        ),
      where:
        fragment(
          "coalesce(?, ?) + make_interval(hours => ?) > ?",
          a.ends_at,
          a.scheduled_at,
          p.note_reminder_hours,
          ^floor
        ),
      where: exists(subquery(connected)),
      where: not exists(subquery(linked_note)),
      order_by: [asc: a.scheduled_at],
      preload: [:client],
      select: {a, p}
    )
    |> Repo.all()
    |> Enum.filter(fn {a, _p} -> Subscriptions.nutritionist?(a.professional_id) end)
    |> Enum.reject(fn {a, p} -> visit_on_session_day?(a, p) end)
    |> Enum.map(fn {a, p} -> %{appointment: a, profile: p} end)
  end

  # An unlinked visit the nutritionist logged on the session's local date.
  defp visit_on_session_day?(%Appointment{} = a, %ProfessionalProfile{} = p) do
    day = a.scheduled_at |> Mehungry.Time.to_local(Mehungry.Time.tz(p)) |> NaiveDateTime.to_date()

    Repo.exists?(
      from(n in ConsultationNote,
        join: pc in ProfessionalClient,
        on: pc.id == n.professional_client_id,
        where: pc.professional_id == ^a.professional_id and pc.user_id == ^a.client_id,
        where: is_nil(n.appointment_id) and n.visit_date == ^day
      )
    )
  end

  @doc """
  Stamps the session's `note_reminder_sent_at` (with `now`, a UTC
  `NaiveDateTime`, or the current time) only if it is still unset.
  Returns `true` when this caller claimed it (two nodes or a retried job never
  remind twice).
  """
  def claim_note_reminder(%Appointment{id: id}, now \\ nil) do
    {count, _} =
      Repo.update_all(
        from(a in Appointment, where: a.id == ^id and is_nil(a.note_reminder_sent_at)),
        set: [note_reminder_sent_at: stamp(now)]
      )

    count == 1
  end

  # ---------------------------------------------------------------------------
  # Client logging nudge

  @doc """
  Connected clients due a logging nudge at `now`:
  `[%{assignment: assignment (client preloaded), profile: profile}]`.

  A client is due when they have given health-data consent, the connection is
  older than the nutritionist's `logging_nudge_days`, nothing was logged in
  that many days, and — if they were nudged before — they logged something
  after that nudge (one nudge per quiet spell). Consent is checked first, so
  without it the client's logging is never read.
  """
  def clients_due_logging_nudge(%NaiveDateTime{} = now) do
    from(t in TutorClientAssignment,
      join: p in ProfessionalProfile,
      on: p.user_id == t.professional_id,
      where: not is_nil(p.logging_nudge_days),
      preload: [:client],
      select: {t, p}
    )
    |> Repo.all()
    |> Enum.filter(fn {t, _p} ->
      Mehungry.Professionals.clinical_consent_granted?(t.client_id)
    end)
    |> Enum.filter(fn {t, p} ->
      since = NaiveDateTime.add(now, -p.logging_nudge_days * 86_400, :second)

      NaiveDateTime.compare(t.inserted_at, since) == :lt and
        is_nil(History.last_logged_at(t.client_id, since, now)) and
        logged_since_last_nudge?(t, now)
    end)
    |> Enum.filter(fn {t, _p} -> Subscriptions.nutritionist?(t.professional_id) end)
    |> Enum.map(fn {t, p} -> %{assignment: t, profile: p} end)
  end

  defp logged_since_last_nudge?(%TutorClientAssignment{logging_nudge_sent_at: nil}, _now),
    do: true

  defp logged_since_last_nudge?(%TutorClientAssignment{} = t, now),
    do:
      History.last_logged_at(t.client_id, DateTime.to_naive(t.logging_nudge_sent_at), now) != nil

  @doc """
  Stamps the connection's `logging_nudge_sent_at`, only if it still holds the
  value it was read with. Returns `true` when this caller claimed it.
  """
  def claim_logging_nudge(
        %TutorClientAssignment{id: id, logging_nudge_sent_at: previous},
        now \\ nil
      ) do
    query =
      case previous do
        nil ->
          from(t in TutorClientAssignment, where: t.id == ^id and is_nil(t.logging_nudge_sent_at))

        at ->
          from(t in TutorClientAssignment, where: t.id == ^id and t.logging_nudge_sent_at == ^at)
      end

    {count, _} = Repo.update_all(query, set: [logging_nudge_sent_at: stamp(now)])
    count == 1
  end

  # ---------------------------------------------------------------------------
  # Monthly quiet-clients digest

  @doc """
  Nutritionists due their monthly quiet-clients email at `now`:
  `[%{profile: profile, month_start: utc_datetime}]`, where `month_start` is the
  first moment of the current month in the nutritionist's timezone (in UTC).
  """
  def professionals_due_quiet_digest(%NaiveDateTime{} = now) do
    from(p in ProfessionalProfile, where: p.quiet_digest_enabled == true)
    |> Repo.all()
    |> Enum.map(&%{profile: &1, month_start: month_start_utc(&1, now)})
    |> Enum.filter(fn %{profile: p, month_start: start} ->
      is_nil(p.quiet_digest_sent_at) or DateTime.compare(p.quiet_digest_sent_at, start) == :lt
    end)
    |> Enum.filter(&Subscriptions.nutritionist?(&1.profile.user_id))
  end

  defp month_start_utc(%ProfessionalProfile{} = p, now) do
    tz = Mehungry.Time.tz(p)
    local = Mehungry.Time.to_local(now, tz)

    local
    |> NaiveDateTime.to_date()
    |> Date.beginning_of_month()
    |> NaiveDateTime.new!(~T[00:00:00])
    |> Mehungry.Time.to_utc(tz)
    |> DateTime.from_naive!("Etc/UTC")
  end

  @doc """
  Stamps the profile's `quiet_digest_sent_at` unless it was already stamped this
  month (`month_start`, from `professionals_due_quiet_digest/1`). Returns `true`
  when this caller claimed it.
  """
  def claim_quiet_digest(%ProfessionalProfile{id: id}, %DateTime{} = month_start, now \\ nil) do
    {count, _} =
      Repo.update_all(
        from(p in ProfessionalProfile,
          where: p.id == ^id,
          where: is_nil(p.quiet_digest_sent_at) or p.quiet_digest_sent_at < ^month_start
        ),
        set: [quiet_digest_sent_at: stamp(now)]
      )

    count == 1
  end

  # The stamp: `now` (a UTC `NaiveDateTime`, the worker's clock) or the real time.
  defp stamp(nil), do: DateTime.utc_now() |> DateTime.truncate(:second)

  defp stamp(%NaiveDateTime{} = now),
    do: now |> DateTime.from_naive!("Etc/UTC") |> DateTime.truncate(:second)
end
