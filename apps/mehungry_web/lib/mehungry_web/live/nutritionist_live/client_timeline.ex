defmodule MehungryWeb.NutritionistLive.ClientTimeline do
  @moduledoc """
  The Timeline tab of the client's file (outside review D-10): visits, past
  appointments, weeks sent, messages, payments, packages, and questionnaire and
  consent events in one list, newest first
  (`Mehungry.Professionals.ClientTimeline`). Read-only: each row links to the
  place where the thing itself lives.

  A LiveView using it:

    * calls `assign_timeline/1` when the tab opens (page one, every time);
    * renders `<.timeline timeline={@timeline} client_id={@client_id}
      current_user_id={@current_user.id} tz={@tz} />`;
    * routes `"timeline_" <> _` events to `handle_event/3`, which returns the socket.

  "Load older" continues from the place kept on the server; the browser sends
  no id. Opening the tab never marks the thread read — following the messages
  row to the Messages tab does, as that tab always has.
  """
  use MehungryWeb, :html

  alias Mehungry.Professionals
  alias MehungryWeb.{AppointmentStatusLabels, DateFmt, LocalTime, NumFmt, PracticePaymentLabels}
  alias MehungryWeb.{LabLabels, SessionTitle, VisitMeasurements}
  alias MehungryWeb.NutritionistLive.{ClientDetailComponents, ClientDocuments}

  # How many of a visit's readings a row shows before "+N more".
  @readings_shown 3

  @doc "Loads page one of the client's timeline into `:timeline`."
  def assign_timeline(socket) do
    %{current_user: %{id: professional_id}, client_id: client_id} = socket.assigns

    Phoenix.Component.assign(
      socket,
      :timeline,
      Professionals.client_timeline(professional_id, client_id)
    )
  end

  # ── Events ───────────────────────────────────────────────────────────────────

  def handle_event("timeline_more", _params, %{assigns: %{timeline: %{more?: true}}} = socket) do
    %{current_user: %{id: professional_id}, client_id: client_id, timeline: timeline} =
      socket.assigns

    page = Professionals.client_timeline(professional_id, client_id, cursor: timeline.next_cursor)

    Phoenix.Component.assign(socket, :timeline, %{
      page
      | entries: timeline.entries ++ page.entries
    })
  end

  def handle_event(_event, _params, socket), do: socket

  # ── View ─────────────────────────────────────────────────────────────────────

  attr(:timeline, :any,
    default: nil,
    doc: "`Professionals.client_timeline/3`, or nil before it loads"
  )

  attr(:client_id, :any, required: true)
  attr(:current_user_id, :any, required: true)
  attr(:tz, :string, default: nil)

  def timeline(assigns) do
    assigns = assign(assigns, :months, months(assigns.timeline, assigns.tz))

    ~H"""
    <.panel_card id="client-timeline">
      <h2 class="text-base font-semibold text-parchment">{gettext("Timeline")}</h2>
      <p class="mt-1 mb-4 text-xs text-parchment-dim">
        {gettext("Everything recorded for this client, newest first.")}
      </p>

      <p
        :if={@timeline && @timeline.entries == []}
        id="timeline-empty"
        class="text-sm text-parchment-dim"
      >
        {gettext("Nothing recorded yet.")}
      </p>

      <ol :if={@months != []} id="timeline-entries" class="space-y-4">
        <li :for={{month, entries} <- @months}>
          <h3 class="mb-1 text-xs font-semibold uppercase tracking-wide text-parchment-dim">
            {DateFmt.strftime(month, "%B %Y")}
          </h3>
          <ol class="divide-y divide-ink-panel2">
            <li
              :for={entry <- entries}
              id={"timeline-#{entry.kind}-#{entry.id}"}
              data-kind={entry.kind}
            >
              <.row
                entry={entry}
                to={link_to(entry, @client_id, @tz)}
                client_id={@client_id}
                current_user_id={@current_user_id}
                tz={@tz}
              />
            </li>
          </ol>
        </li>
      </ol>

      <.action
        :if={@timeline && @timeline.more?}
        id="timeline-more"
        variant={:ghost}
        size={:sm}
        phx-click="timeline_more"
        class="mt-3"
      >
        {gettext("Load older")}
      </.action>
    </.panel_card>
    """
  end

  attr(:entry, :map, required: true)
  attr(:to, :any, default: nil)
  attr(:client_id, :any, required: true)
  attr(:current_user_id, :any, required: true)
  attr(:tz, :string, default: nil)

  # One row: a link to where the thing lives, or plain text when it lives nowhere.
  defp row(%{to: nil} = assigns) do
    ~H"""
    <div class="flex min-h-[44px] items-start gap-3 py-2.5">
      <.row_body entry={@entry} current_user_id={@current_user_id} tz={@tz} />
    </div>
    """
  end

  defp row(assigns) do
    ~H"""
    <.link
      navigate={@to}
      class="-mx-2 flex min-h-[44px] items-start gap-3 rounded-lg px-2 py-2.5 hover:bg-ink-panel2/50 focus-visible:outline focus-visible:outline-2 focus-visible:outline-paprika"
    >
      <.row_body entry={@entry} current_user_id={@current_user_id} tz={@tz} />
    </.link>
    """
  end

  attr(:entry, :map, required: true)
  attr(:current_user_id, :any, required: true)
  attr(:tz, :string, default: nil)

  defp row_body(assigns) do
    assigns =
      assigns
      |> assign(:summary, summary(assigns.entry, assigns.current_user_id))
      |> assign(:chips, chips(assigns.entry))

    ~H"""
    <.icon name={kind_icon(@entry.kind)} class="mt-0.5 h-4 w-4 shrink-0 text-parchment-dim" />
    <span class="min-w-0 flex-1">
      <span class="block break-words text-sm font-medium text-parchment">{title(@entry)}</span>
      <span :if={@summary} class="break-words text-xs text-parchment-dim line-clamp-2">
        {@summary}
      </span>
      <span :if={@chips != []} class="mt-1 flex flex-wrap gap-1">
        <span
          :for={{text, tone} <- @chips}
          class={[
            "rounded-full border px-2 py-0.5 text-[11px] leading-4",
            chip_class(tone)
          ]}
        >
          {text}
        </span>
      </span>
    </span>
    <span class="shrink-0 whitespace-nowrap pt-0.5 text-xs tabular-nums text-parchment-dim">
      {when_text(@entry, @tz)}
    </span>
    """
  end

  defp chip_class(:warn), do: "border-status-warn/50 text-status-warn"
  defp chip_class(:good), do: "border-basil/40 text-basil"
  defp chip_class(_plain), do: "border-ink-panel2 text-parchment-dim"

  # ── What a row says ──────────────────────────────────────────────────────────

  defp kind_icon(:visit), do: "hero-clipboard-document-list"
  defp kind_icon(:appointment), do: "hero-calendar-days"
  defp kind_icon(:plan_sent), do: "hero-paper-airplane"
  defp kind_icon(:messages), do: "hero-chat-bubble-left-right"
  defp kind_icon(:payment), do: "hero-banknotes"
  defp kind_icon(:package), do: "hero-rectangle-stack"
  defp kind_icon(:attachment), do: "hero-paper-clip"
  defp kind_icon(:lab), do: "hero-beaker"

  defp kind_icon(kind) when kind in [:questionnaire_sent, :questionnaire_answers],
    do: "hero-document-text"

  defp kind_icon(_consent), do: "hero-shield-check"

  defp title(%{kind: :visit, data: data}) do
    visit =
      if data.visit_number,
        do: gettext("Visit %{number}", number: data.visit_number),
        else: gettext("Visit")

    visit <> " · " <> ClientDetailComponents.modality_label(data.modality)
  end

  defp title(%{kind: :appointment, data: data}),
    do: SessionTitle.for_professional(%{title: data.title, service: %{name: data.service_name}})

  defp title(%{kind: :plan_sent, data: data}) do
    date = DateFmt.strftime(data.start_date, "%-d %b")

    ngettext(
      "Week of %{date} sent · 1 meal",
      "Week of %{date} sent · %{count} meals",
      data.meals_count,
      date: date
    )
  end

  defp title(%{kind: :messages, data: data}),
    do: ngettext("1 message", "%{count} messages", data.count)

  defp title(%{kind: :payment, data: %{source: "practice"} = data}),
    do: gettext("Payment recorded · %{amount}", amount: NumFmt.euros(data.gross_cents))

  defp title(%{kind: :payment, data: data}),
    do: gettext("Online payment · %{amount}", amount: NumFmt.euros(data.gross_cents))

  defp title(%{kind: :package, data: data}),
    do:
      ngettext(
        "Package opened: %{name} · 1 session",
        "Package opened: %{name} · %{count} sessions",
        data.sessions_total,
        name: data.name
      )

  defp title(%{kind: :attachment, data: data}),
    do: gettext("Document added: %{title}", title: data.title)

  defp title(%{kind: :lab, data: data}),
    do: ngettext("1 lab value recorded", "%{count} lab values recorded", data.count)

  defp title(%{kind: :questionnaire_sent}), do: gettext("Questionnaire sent")

  defp title(%{kind: :questionnaire_answers, data: data}),
    do:
      ngettext(
        "Questionnaire: 1 answer last saved",
        "Questionnaire: %{count} answers last saved",
        data.count
      )

  defp title(%{kind: :consent_requested}), do: gettext("Health-data consent requested")
  defp title(%{kind: :consent_given}), do: gettext("Health-data consent given")
  defp title(%{kind: :consent_withdrawn}), do: gettext("Health-data consent withdrawn")

  defp summary(%{kind: :visit, data: data}, _me) do
    readings = VisitMeasurements.readings(data.measurements)
    {shown, rest} = Enum.split(readings, @readings_shown)

    shown
    |> Enum.map(fn {label, value, unit} ->
      String.trim("#{label} #{NumFmt.num(value)} #{unit}")
    end)
    |> Kernel.++(if(rest == [], do: [], else: [gettext("+%{count} more", count: length(rest))]))
    |> join()
  end

  defp summary(%{kind: :messages, data: data}, me) do
    [
      data.from_client > 0 && gettext("%{count} from the client", count: data.from_client),
      excerpt(data, me)
    ]
    |> Enum.filter(&is_binary/1)
    |> join()
  end

  defp summary(%{kind: :payment, data: data}, _me) do
    [
      data.service_name && SessionTitle.service_label(%{name: data.service_name}),
      payment_method(data),
      (data.refunded_cents || 0) > 0 &&
        gettext("refunded %{amount}", amount: NumFmt.euros(data.refunded_cents))
    ]
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> join()
  end

  defp summary(_entry, _me), do: nil

  defp join([]), do: nil
  defp join(parts), do: Enum.join(parts, " · ")

  defp excerpt(%{excerpt: text} = data, me) when is_binary(text) and text != "" do
    text =
      if String.length(text) >= Professionals.ClientTimeline.excerpt_chars(),
        do: text <> "…",
        else: text

    if data.last_sender_id == me, do: gettext("You:") <> " " <> text, else: text
  end

  defp excerpt(_data, _me), do: nil

  defp payment_method(%{source: "practice", method: method}),
    do: PracticePaymentLabels.method_label(method)

  defp payment_method(_online), do: nil

  defp chips(%{kind: :appointment, data: data}) do
    [
      data.status != "accepted" &&
        {AppointmentStatusLabels.label(data.status),
         if(data.status == "requested", do: :warn, else: :plain)},
      data.moved_by_client? && {gettext("Moved by the client"), :plain},
      data.moved_by_professional? && {gettext("Moved by you"), :plain},
      data.client_package_id && {gettext("From package"), :plain},
      data.noted? && {gettext("Visit note recorded"), :good}
    ]
    |> Enum.filter(&is_tuple/1)
  end

  defp chips(%{kind: :attachment, data: data}) do
    [
      {ClientDocuments.kind_label(data.kind), :plain},
      data.document_date && {DateFmt.short(data.document_date), :plain}
    ]
    |> Enum.filter(&is_tuple/1)
  end

  # The date's first readings ("HbA1c 6,1 %"), then "+N more".
  defp chips(%{kind: :lab, data: data}) do
    {shown, rest} = Enum.split(data.values, @readings_shown)

    Enum.map(shown, fn value ->
      {LabLabels.marker_label(value.marker) <>
         " " <>
         LabLabels.value_text(value.marker, value.value) <> " " <> value.unit, :plain}
    end) ++
      if(rest == [],
        do: [],
        else: [{gettext("+%{count} more", count: length(rest)), :plain}]
      )
  end

  defp chips(_entry), do: []

  # ── When and where ───────────────────────────────────────────────────────────

  # A visit is dated, not timed: its date is shown as it was written, with no
  # shift to the practice's time zone.
  defp when_text(%{date_only?: true, at: at}, _tz),
    do: DateFmt.strftime(NaiveDateTime.to_date(at), "%-d %b")

  defp when_text(%{at: at}, tz), do: LocalTime.strftime(at, tz, "%b %d, %H:%M")

  defp local_date(%{date_only?: true, at: at}, _tz), do: NaiveDateTime.to_date(at)
  defp local_date(%{at: at}, tz), do: LocalTime.local_date(at, tz)

  # Consecutive entries of one month (in the practice's time) under one heading.
  defp months(nil, _tz), do: []

  defp months(%{entries: entries}, tz) do
    entries
    |> Enum.chunk_by(fn entry ->
      date = local_date(entry, tz)
      {date.year, date.month}
    end)
    |> Enum.map(fn [first | _] = chunk ->
      {Date.beginning_of_month(local_date(first, tz)), chunk}
    end)
  end

  defp link_to(%{kind: :visit}, client_id, _tz),
    do: ~p"/nutritionist/clients/#{client_id}?tab=record#visits"

  defp link_to(%{kind: :appointment, at: at}, _client_id, tz), do: calendar_day(at, tz)

  defp link_to(%{kind: :plan_sent}, client_id, _tz),
    do: ~p"/nutritionist/clients/#{client_id}?tab=planning#plan-history"

  defp link_to(%{kind: :messages}, client_id, _tz),
    do: ~p"/nutritionist/clients/#{client_id}?tab=messages"

  defp link_to(%{kind: :payment, data: %{session_at: %NaiveDateTime{} = at}}, _client_id, tz),
    do: calendar_day(at, tz)

  defp link_to(%{kind: :payment}, _client_id, _tz), do: ~p"/nutritionist/analytics"

  defp link_to(%{kind: :package}, client_id, _tz),
    do: ~p"/nutritionist/clients/#{client_id}?tab=overview#client-packages"

  defp link_to(%{kind: :attachment}, client_id, _tz),
    do: ~p"/nutritionist/clients/#{client_id}?tab=record#client-documents"

  defp link_to(%{kind: :lab}, client_id, _tz),
    do: ~p"/nutritionist/clients/#{client_id}?tab=record#client-labs"

  defp link_to(%{kind: kind}, client_id, _tz)
       when kind in [:questionnaire_sent, :questionnaire_answers],
       do: ~p"/nutritionist/clients/#{client_id}?tab=record"

  defp link_to(_consent, _client_id, _tz), do: nil

  defp calendar_day(at, tz),
    do: ~p"/nutritionist/appointments?#{[date: Date.to_iso8601(LocalTime.local_date(at, tz))]}"
end
