defmodule Mehungry.Professionals.ClientTimeline do
  @moduledoc """
  One merged, read-only list of what happened between a nutritionist and a
  client (outside review D-10): visits, past appointments, weeks sent,
  messages (one entry per day), payments, packages, documents added to the
  file (D-1), lab values (one entry per date measured, D-2), and questionnaire and health-data consent events — newest first.

  `list/3` returns `%{entries: [entry], more?: boolean, next_cursor: map}`.
  An entry is a plain map:

      %{kind: atom, id: term, at: NaiveDateTime (UTC), date_only?: boolean, data: map}

  Paging is keyset per source: `next_cursor` holds, for each source, the place
  after its last entry shown; pass it back as `opts[:cursor]` for the next
  page. Each source is asked for one more than the page, the results are
  merged, and the page is cut — so nothing is shown twice or skipped, and a
  client with few entries far apart needs no empty "older" pages.

  Every query is scoped by nutritionist **and** client, and nothing is listed
  unless the two are connected. Reading it never marks a message read. It
  carries no visit note text, no questionnaire answers, and no platform fee,
  net or email on a payment.
  """

  import Ecto.Query

  alias Mehungry.Notifications.Notification
  alias Mehungry.Onboarding.Answer
  alias Mehungry.Professionals

  alias Mehungry.Professionals.{
    Appointment,
    AssignmentMessage,
    ClientAttachment,
    ClientJoinInvitation,
    ClientLabValue,
    ClientPackage,
    ClinicalConsent,
    ConsultationNote,
    ProfessionalClient,
    ProfessionalService,
    SentPlan,
    TutorInvitation
  }

  alias Mehungry.Repo

  @default_limit 30
  @max_limit 100
  @excerpt_chars 160

  # The sources, in the order entries of the same moment are listed.
  @groups ~w(visit lab appointment plan_sent messages payment package attachment invitation
             notification questionnaire_answers consent)a

  @measurement_fields ~w(weight_kg body_fat_percentage waist_cm glutes_cm muscle_mass_kg arm_cm
                         thigh_cm calf_cm bp_systolic bp_diastolic hands_cm feet_cm)a

  @doc "The longest message excerpt an entry carries."
  def excerpt_chars, do: @excerpt_chars

  @doc """
  A page of the timeline. Options: `:cursor` (nil for the first page, else the
  `next_cursor` of the page before) and `:limit` (default 30, 1..100).
  """
  def list(professional_id, client_id, opts \\ []) do
    limit = opts |> Keyword.get(:limit, @default_limit) |> clamp_limit()
    cursor = cursor_map(Keyword.get(opts, :cursor))

    case Professionals.get_assignment(professional_id, client_id) do
      nil ->
        %{entries: [], more?: false, next_cursor: %{}}

      assignment ->
        ctx = %{
          professional_id: professional_id,
          client_id: client_id,
          since: assignment.inserted_at,
          now: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
        }

        page(ctx, cursor, limit)
    end
  end

  defp clamp_limit(limit) when is_integer(limit), do: limit |> max(1) |> min(@max_limit)
  defp clamp_limit(_limit), do: @default_limit

  defp cursor_map(%{} = cursor), do: cursor
  defp cursor_map(_cursor), do: %{}

  defp page(ctx, cursor, limit) do
    fetched =
      @groups
      |> Enum.with_index()
      |> Enum.flat_map(fn {group, rank} ->
        group
        |> fetch(ctx, Map.get(cursor, group), limit + 1)
        |> Enum.with_index()
        |> Enum.map(fn {{key, entry}, index} ->
          %{group: group, order: {rank, index}, key: key, entry: entry}
        end)
      end)
      # Newest first; within one moment, by source and then the source's own order.
      |> Enum.sort(fn a, b ->
        case NaiveDateTime.compare(a.entry.at, b.entry.at) do
          :gt -> true
          :lt -> false
          :eq -> a.order <= b.order
        end
      end)

    {shown, rest} = Enum.split(fetched, limit)

    %{
      entries: Enum.map(shown, & &1.entry),
      more?: rest != [],
      # A source keeps its place until one of its entries is shown.
      next_cursor: Enum.reduce(shown, cursor, &Map.put(&2, &1.group, &1.key))
    }
  end

  defp entry(kind, id, at, data, date_only? \\ false),
    do: %{kind: kind, id: id, at: naive(at), date_only?: date_only?, data: data}

  defp naive(%DateTime{} = at), do: at |> DateTime.to_naive() |> naive()
  defp naive(%NaiveDateTime{} = at), do: NaiveDateTime.truncate(at, :second)

  # ── Sources: each returns `[{key, entry}]`, newest first, after `cursor` ─────

  # A visit is dated, not timed: it sits at the end of its day, above that
  # day's appointment. One with no date falls back to when it was written.
  defp fetch(:visit, ctx, cursor, n) do
    from(v in ConsultationNote,
      join: pc in ProfessionalClient,
      on: pc.id == v.professional_client_id,
      where: pc.professional_id == ^ctx.professional_id and pc.user_id == ^ctx.client_id,
      select: %{
        id: v.id,
        at: fragment("coalesce(? + time '23:59:59', ?)", v.visit_date, v.inserted_at),
        visit_date: v.visit_date,
        visit_number: v.visit_number,
        modality: v.modality,
        measurements: map(v, ^@measurement_fields)
      }
    )
    |> visit_after(cursor)
    |> order_by([v],
      desc: fragment("coalesce(? + time '23:59:59', ?)", v.visit_date, v.inserted_at),
      desc: v.id
    )
    |> limit(^n)
    |> Repo.all()
    |> Enum.map(fn row ->
      {{row.at, row.id},
       entry(
         :visit,
         row.id,
         row.at,
         %{
           visit_number: row.visit_number,
           modality: row.modality,
           measurements: row.measurements
         },
         not is_nil(row.visit_date)
       )}
    end)
  end

  # Lab values (D-2): one entry per date measured, at the end of that day like
  # a visit, with that date's readings (marker, value, unit) and their count.
  defp fetch(:lab, ctx, cursor, n) do
    days =
      from(lv in ClientLabValue,
        join: pc in ProfessionalClient,
        on: pc.id == lv.professional_client_id,
        where:
          lv.professional_id == ^ctx.professional_id and
            pc.professional_id == ^ctx.professional_id and pc.user_id == ^ctx.client_id,
        group_by: lv.measured_on,
        select: %{measured_on: lv.measured_on, last_id: max(lv.id), count: count(lv.id)}
      )
      |> labs_after(cursor)

    rows =
      from(d in subquery(days),
        order_by: [desc: d.measured_on, desc: d.last_id],
        limit: ^n
      )
      |> Repo.all()

    values = lab_values_on(ctx, Enum.map(rows, & &1.measured_on))

    Enum.map(rows, fn row ->
      at = NaiveDateTime.new!(row.measured_on, ~T[23:59:59])

      {{at, row.last_id},
       entry(
         :lab,
         row.last_id,
         at,
         %{
           measured_on: row.measured_on,
           count: row.count,
           values: Map.get(values, row.measured_on, [])
         },
         true
       )}
    end)
  end

  defp fetch(:appointment, ctx, cursor, n) do
    rows =
      from(a in Appointment,
        left_join: s in ProfessionalService,
        on: s.id == a.professional_service_id,
        where:
          a.professional_id == ^ctx.professional_id and a.client_id == ^ctx.client_id and
            a.scheduled_at <= ^ctx.now,
        order_by: [desc: a.scheduled_at, desc: a.id],
        limit: ^n,
        select: %{
          id: a.id,
          at: a.scheduled_at,
          status: a.status,
          modality: a.modality,
          title: a.title,
          service_name: s.name,
          client_package_id: a.client_package_id,
          client_reschedule_count: a.client_reschedule_count
        }
      )
      |> after_cursor(:scheduled_at, cursor)
      |> Repo.all()

    ids = Enum.map(rows, & &1.id)
    moved = moved_by_professional(ctx, ids)
    noted = noted_appointments(ids)

    Enum.map(rows, fn row ->
      {{row.at, row.id},
       entry(:appointment, row.id, row.at, %{
         status: row.status,
         modality: row.modality,
         title: row.title,
         service_name: row.service_name,
         client_package_id: row.client_package_id,
         moved_by_client?: (row.client_reschedule_count || 0) > 0,
         moved_by_professional?: MapSet.member?(moved, row.id),
         noted?: MapSet.member?(noted, row.id)
       })}
    end)
  end

  defp fetch(:plan_sent, ctx, cursor, n) do
    from(s in SentPlan,
      where: s.professional_id == ^ctx.professional_id and s.client_id == ^ctx.client_id,
      order_by: [desc: s.sent_at, desc: s.id],
      limit: ^n,
      select: %{
        id: s.id,
        at: s.sent_at,
        start_date: s.start_date,
        meals_count: s.meals_count,
        source: s.source
      }
    )
    |> after_cursor(:sent_at, cursor)
    |> Repo.all()
    |> Enum.map(fn row ->
      {{row.at, row.id},
       entry(:plan_sent, row.id, row.at, Map.take(row, [:start_date, :meals_count, :source]))}
    end)
  end

  # One entry per (UTC) day of the thread: how many, how many from the client,
  # and the start of the newest. A day is never split across pages.
  defp fetch(:messages, ctx, cursor, n) do
    days =
      from(m in AssignmentMessage,
        where: m.professional_id == ^ctx.professional_id and m.client_id == ^ctx.client_id,
        group_by: fragment("?::date", m.inserted_at),
        select: %{
          at: max(m.inserted_at),
          last_id: max(m.id),
          count: count(m.id),
          from_client: filter(count(m.id), m.sender_user_id == ^ctx.client_id)
        }
      )
      |> messages_after(cursor)

    from(d in subquery(days),
      join: m in AssignmentMessage,
      on: m.id == d.last_id,
      order_by: [desc: d.at, desc: d.last_id],
      limit: ^n,
      select: %{
        at: d.at,
        last_id: d.last_id,
        count: d.count,
        from_client: d.from_client,
        last_sender_id: m.sender_user_id,
        excerpt: fragment("left(?, ?)", m.body, ^@excerpt_chars)
      }
    )
    |> Repo.all()
    |> Enum.map(fn row ->
      {{row.at, row.last_id},
       entry(
         :messages,
         row.last_id,
         row.at,
         Map.take(row, [:count, :from_client, :last_sender_id, :excerpt])
       )}
    end)
  end

  # The Earnings page's own rows for this client, without the nutritionist's
  # fee and net and without the client's email.
  defp fetch(:payment, ctx, cursor, n) do
    ctx.professional_id
    |> Professionals.list_payments(:all, client_id: ctx.client_id, before: cursor, limit: n)
    |> Enum.map(fn row ->
      [source, row_id] = String.split(row.id, "-", parts: 2)

      {{row.ts, String.to_integer(row_id), source},
       entry(:payment, row.id, row.ts, %{
         gross_cents: row.gross_cents,
         refunded_cents: row.refunded_cents,
         currency: row.currency,
         method: row.method,
         source: row.source,
         status: row.status,
         appointment_id: row.appointment_id,
         session_at: row.session_at,
         service_name: row.service && row.service.name
       })}
    end)
  end

  defp fetch(:package, ctx, cursor, n) do
    from(p in ClientPackage,
      where: p.professional_id == ^ctx.professional_id and p.client_id == ^ctx.client_id,
      order_by: [desc: p.inserted_at, desc: p.id],
      limit: ^n,
      select: %{id: p.id, at: p.inserted_at, name: p.name, sessions_total: p.sessions_total}
    )
    |> after_cursor(:inserted_at, cursor)
    |> Repo.all()
    |> Enum.map(fn row ->
      {{row.at, row.id}, entry(:package, row.id, row.at, Map.take(row, [:name, :sessions_total]))}
    end)
  end

  # A document added to the file (D-1). A deleted one is no longer listed; the
  # access log keeps its deletion.
  defp fetch(:attachment, ctx, cursor, n) do
    from(a in ClientAttachment,
      join: pc in ProfessionalClient,
      on: pc.id == a.professional_client_id,
      where:
        a.professional_id == ^ctx.professional_id and
          pc.professional_id == ^ctx.professional_id and pc.user_id == ^ctx.client_id,
      order_by: [desc: a.inserted_at, desc: a.id],
      limit: ^n,
      select: %{
        id: a.id,
        at: a.inserted_at,
        title: a.title,
        kind: a.kind,
        document_date: a.document_date
      }
    )
    |> after_cursor(:inserted_at, cursor)
    |> Repo.all()
    |> Enum.map(fn row ->
      {{row.at, row.id},
       entry(:attachment, row.id, row.at, Map.take(row, [:title, :kind, :document_date]))}
    end)
  end

  # The questionnaire sent with an invitation (D-6). At most one stamp on each
  # kind of invitation for the pair.
  defp fetch(:invitation, ctx, cursor, n) do
    tutor =
      Repo.all(
        from(i in TutorInvitation,
          where:
            i.professional_id == ^ctx.professional_id and i.client_id == ^ctx.client_id and
              not is_nil(i.questionnaire_requested_at),
          select: {i.questionnaire_requested_at, i.id}
        )
      )

    join =
      Repo.all(
        from(j in ClientJoinInvitation,
          where:
            j.professional_id == ^ctx.professional_id and j.client_id == ^ctx.client_id and
              not is_nil(j.questionnaire_requested_at),
          select: {j.questionnaire_requested_at, j.id}
        )
      )

    rows =
      for {source, stamps} <- [{"invitation", tutor}, {"join", join}], {at, id} <- stamps do
        {{naive(at), {source, id}}, entry(:questionnaire_sent, "#{source}-#{id}", at, %{})}
      end

    in_memory(rows, cursor, n)
  end

  # "Send questionnaire" and "Ask for consent" leave a notification for the
  # client; the subject type is checked because the subject id is a bare number.
  defp fetch(:notification, ctx, cursor, n) do
    from(nt in Notification,
      where:
        nt.recipient_id == ^ctx.client_id and nt.subject_id == ^ctx.professional_id and
          ((nt.type == "questionnaire_requested" and nt.subject_type == "questionnaire") or
             (nt.type == "consent_requested" and nt.subject_type == "clinical_consent")),
      order_by: [desc: nt.inserted_at, desc: nt.id],
      limit: ^n,
      select: %{id: nt.id, at: nt.inserted_at, type: nt.type}
    )
    |> after_cursor(:inserted_at, cursor)
    |> Repo.all()
    |> Enum.map(fn row ->
      kind =
        if row.type == "consent_requested", do: :consent_requested, else: :questionnaire_sent

      {{row.at, row.id}, entry(kind, row.id, row.at, %{})}
    end)
  end

  # Saving the questionnaire replaces the answers and moves `updated_at`, so an
  # entry is "answers last saved that day": a count, never the answers.
  defp fetch(:questionnaire_answers, ctx, cursor, n) do
    record_ids =
      Repo.all(
        from(pc in ProfessionalClient,
          where: pc.professional_id == ^ctx.professional_id and pc.user_id == ^ctx.client_id,
          select: pc.id
        )
      )

    if record_ids == [] do
      []
    else
      from(a in Answer,
        where: a.subject_type == "professional_client" and a.subject_id in ^record_ids,
        group_by: fragment("?::date", a.updated_at),
        order_by: [desc: max(a.updated_at), desc: max(a.id)],
        limit: ^n,
        select: %{at: max(a.updated_at), id: max(a.id), count: count(a.id)}
      )
      |> answers_after(cursor)
      |> Repo.all()
      |> Enum.map(fn row ->
        {{row.at, row.id}, entry(:questionnaire_answers, row.id, row.at, %{count: row.count})}
      end)
    end
  end

  # Consent is the client's own, kept per user: only what happened since they
  # joined this practice is listed.
  defp fetch(:consent, ctx, cursor, n) do
    rows =
      from(c in ClinicalConsent,
        where: c.user_id == ^ctx.client_id,
        select: %{id: c.id, given_at: c.inserted_at, withdrawn_at: c.withdrawn_at}
      )
      |> Repo.all()
      |> Enum.flat_map(fn row ->
        [
          {{row.given_at, {row.id, 0}}, entry(:consent_given, row.id, row.given_at, %{})},
          row.withdrawn_at &&
            {{row.withdrawn_at, {row.id, 1}},
             entry(:consent_withdrawn, row.id, row.withdrawn_at, %{})}
        ]
      end)
      |> Enum.filter(fn
        {{at, _}, _entry} -> NaiveDateTime.compare(at, ctx.since) != :lt
        _ -> false
      end)

    in_memory(rows, cursor, n)
  end

  # A source with a handful of rows: sorted and cut here rather than in SQL.
  defp in_memory(rows, cursor, n) do
    rows
    |> Enum.sort(fn {{at_a, tie_a}, _}, {{at_b, tie_b}, _} ->
      case NaiveDateTime.compare(at_a, at_b) do
        :gt -> true
        :lt -> false
        :eq -> tie_a >= tie_b
      end
    end)
    |> Enum.filter(fn {{at, tie}, _} ->
      case cursor do
        {cursor_at, cursor_tie} ->
          case NaiveDateTime.compare(at, cursor_at) do
            :lt -> true
            :gt -> false
            :eq -> tie < cursor_tie
          end

        _ ->
          true
      end
    end)
    |> Enum.take(n)
  end

  # ── Keyset conditions ────────────────────────────────────────────────────────

  defp after_cursor(query, field, {at, id}) do
    where(query, [r], field(r, ^field) < ^at or (field(r, ^field) == ^at and r.id < ^id))
  end

  defp after_cursor(query, _field, _none), do: query

  defp visit_after(query, {at, id}) do
    where(
      query,
      [v],
      fragment("coalesce(? + time '23:59:59', ?)", v.visit_date, v.inserted_at) <
        type(^at, :naive_datetime) or
        (fragment("coalesce(? + time '23:59:59', ?)", v.visit_date, v.inserted_at) ==
           type(^at, :naive_datetime) and v.id < ^id)
    )
  end

  defp visit_after(query, _none), do: query

  defp labs_after(query, {at, id}) do
    having(
      query,
      [lv],
      fragment("(? + time '23:59:59')", lv.measured_on) < type(^at, :naive_datetime) or
        (fragment("(? + time '23:59:59')", lv.measured_on) == type(^at, :naive_datetime) and
           max(lv.id) < ^id)
    )
  end

  defp labs_after(query, _none), do: query

  # The readings of the page's dates, in the order they were entered.
  defp lab_values_on(_ctx, []), do: %{}

  defp lab_values_on(ctx, dates) do
    from(lv in ClientLabValue,
      join: pc in ProfessionalClient,
      on: pc.id == lv.professional_client_id,
      where:
        lv.professional_id == ^ctx.professional_id and
          pc.professional_id == ^ctx.professional_id and pc.user_id == ^ctx.client_id and
          lv.measured_on in ^dates,
      order_by: [asc: lv.inserted_at, asc: lv.id],
      select: {lv.measured_on, %{marker: lv.marker, value: lv.value, unit: lv.unit}}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp messages_after(query, {at, id}) do
    having(
      query,
      [m],
      max(m.inserted_at) < ^at or (max(m.inserted_at) == ^at and max(m.id) < ^id)
    )
  end

  defp messages_after(query, _none), do: query

  defp answers_after(query, {at, id}) do
    having(
      query,
      [a],
      max(a.updated_at) < ^at or (max(a.updated_at) == ^at and max(a.id) < ^id)
    )
  end

  defp answers_after(query, _none), do: query

  # ── Appointment extras, one query each for the page ──────────────────────────

  # The client is told when the nutritionist moves a session. The client's own
  # move leaves the same kind of notification for the nutritionist, so the
  # recipient and actor are both checked.
  defp moved_by_professional(_ctx, []), do: MapSet.new()

  defp moved_by_professional(ctx, ids) do
    from(nt in Notification,
      where:
        nt.type == "appointment_rescheduled" and nt.subject_type == "appointment" and
          nt.subject_id in ^ids and nt.recipient_id == ^ctx.client_id and
          nt.actor_id == ^ctx.professional_id,
      distinct: true,
      select: nt.subject_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  defp noted_appointments([]), do: MapSet.new()

  defp noted_appointments(ids) do
    from(v in ConsultationNote,
      where: v.appointment_id in ^ids,
      distinct: true,
      select: v.appointment_id
    )
    |> Repo.all()
    |> MapSet.new()
  end
end
