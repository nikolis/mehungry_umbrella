defmodule MehungryWeb.NutritionistLive.AnalyticsLive do
  @moduledoc """
  Earnings & pipeline dashboard for a nutritionist. Answers the three things a
  solo practice acts on: am I getting paid, is my calendar full, where am I
  leaking money. Everything is read from the `professional_payments` ledger via
  `Mehungry.Professionals` aggregates (SQL GROUP BY), using the ledger's own net
  formula so totals can never drift from the ledger. The only rows loaded are
  one page (25) of the "Payments" list — `Professionals.list_payments/3`, the
  very rows "Net earned" adds up — which the "Download CSV" link hands over as
  a file (`NutritionistPaymentsExportController`).

  The period (this week / this month / all time / two dates) is resolved by
  `MehungryWeb.EarningsRange` in the practice timezone and scopes the whole
  page: tiles, charts and the list.

  Revenue is deliberately broken down by *what was sold and how it resolved*
  (service · new-vs-returning · outcome) — never by client demographics
  (age/gender/condition): at single-digit client counts that discloses per-client
  earnings and treats GDPR Article 9 health data for a new purpose. See
  docs/features/professionals/analytics.md.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Professionals
  alias Mehungry.Professionals.PracticePayments
  alias MehungryWeb.{EarningsRange, PaymentsCsv, PracticePaymentLabels}
  alias VegaLite, as: Vl

  @basil "#45C4AE"
  @axis_label "#94A3B8"
  @axis_domain "#334155"
  @grid "#1E293B"

  @ranges ~w(week month all custom)
  @payments_page 25
  @dimensions ~w(service returning outcome)

  @impl true
  def mount(_params, _session, socket) do
    tz = Professionals.professional_timezone(socket.assigns.current_user.id)

    socket =
      socket
      |> assign(:page_title, gettext("Earnings"))
      |> assign(:payments_enabled, Professionals.consultation_payments_enabled?())
      |> assign(:tz, tz)
      |> assign_period(EarningsRange.resolve(%{"range" => "month"}, tz))
      |> stream_configure(:payments, dom_id: &"payment-#{&1.id}")
      |> assign(:dimension, "service")
      # Counted on the first render too — the same number as Today's "Active
      # clients" (5-E), never a 0 placeholder.
      |> assign(:client_count, Professionals.count_clients(socket.assigns.current_user.id))
      |> assign(:full_names, Professionals.client_full_names(socket.assigns.current_user.id))
      |> load_unpaid()

    socket = if connected?(socket), do: load_analytics(socket), else: assign_placeholders(socket)
    {:ok, socket}
  end

  @impl true
  # "Custom" opens on this month so far; the two date boxes then narrow it.
  def handle_event("set_range", %{"range" => "custom"}, socket) do
    tz = socket.assigns.tz
    today = Mehungry.Time.local_today(tz)
    period = EarningsRange.custom(Date.beginning_of_month(today), today, tz)
    {:noreply, socket |> assign_period(period) |> load_analytics()}
  end

  def handle_event("set_range", %{"range" => range}, socket) when range in @ranges do
    period = EarningsRange.resolve(%{"range" => range}, socket.assigns.tz)
    {:noreply, socket |> assign_period(period) |> load_analytics()}
  end

  # A half-typed or cleared date leaves the page as it is.
  def handle_event("set_dates", %{"from" => _, "to" => _} = params, socket) do
    case EarningsRange.resolve(Map.take(params, ["from", "to"]), socket.assigns.tz) do
      %{key: "custom"} = period -> {:noreply, socket |> assign_period(period) |> load_analytics()}
      _ -> {:noreply, socket}
    end
  end

  def handle_event("more_payments", _params, socket) do
    {:noreply, load_payments(socket, socket.assigns.payments_offset + @payments_page)}
  end

  def handle_event("set_dimension", %{"dim" => dim}, socket) when dim in @dimensions do
    {:noreply, socket |> assign(:dimension, dim) |> load_analytics()}
  end

  # A session paid at the practice, recorded from the unpaid list (6-F).
  def handle_event("record_payment", params, socket) do
    pid = socket.assigns.current_user.id
    id = params["appointment_id"] || params["id"]

    case PracticePayments.record(pid, id, params) do
      {:ok, appt} ->
        {:noreply,
         socket
         |> load_unpaid()
         |> load_analytics()
         |> put_flash(:info, PracticePaymentLabels.recorded(appt))}

      {:error, %Ecto.Changeset{}} ->
        {:noreply, put_flash(socket, :error, gettext("Enter the amount paid, e.g. 50 or 50,00."))}

      {:error, :paid_online} ->
        {:noreply,
         socket |> load_unpaid() |> put_flash(:error, gettext("This session was paid online."))}

      # Counted against a package since the list was loaded (C-4).
      {:error, :from_package} ->
        {:noreply,
         socket
         |> load_unpaid()
         |> put_flash(:error, gettext("This session is counted against a package."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Session not found."))}
    end
  end

  def handle_event("no_charge", %{"id" => id}, socket) do
    handle_event("record_payment", %{"id" => id, "method" => "free"}, socket)
  end

  # An email to the client about an unpaid session (C-6). The context decides
  # again whether one may be sent — the button being on the page proves nothing.
  def handle_event("send_reminder", %{"id" => id}, socket) do
    case PracticePayments.send_reminder(socket.assigns.current_user.id, id) do
      {:ok, _appt} ->
        {:noreply, socket |> load_unpaid() |> put_flash(:info, gettext("Reminder sent."))}

      {:error, {:too_soon, %DateTime{} = sent_at}} ->
        next = DateTime.add(sent_at, PracticePayments.reminder_interval_days() * 86_400, :second)

        {:noreply,
         socket
         |> load_unpaid()
         |> put_flash(
           :error,
           gettext("A reminder was sent on %{sent}. You can send another from %{next}.",
             sent: reminder_date(sent_at, socket.assigns.tz),
             next: reminder_date(next, socket.assigns.tz)
           )
         )}

      {:error, :no_email} ->
        {:noreply, put_flash(socket, :error, gettext("This client has no email address."))}

      {:error, _} ->
        {:noreply,
         socket
         |> load_unpaid()
         |> put_flash(:error, gettext("No reminder can be sent for this session."))}
    end
  end

  # VegaLite hook fires this on window resize; specs size to :container so there
  # is nothing to recompute — swallow it.
  def handle_event("resize_chart", _params, socket), do: {:noreply, socket}
  def handle_event(_evt, _params, socket), do: {:noreply, socket}

  # ── Data loading ────────────────────────────────────────────────────────────

  defp load_analytics(socket) do
    pid = socket.assigns.current_user.id
    period = socket.assigns.period
    dr = period.range
    gran = EarningsRange.granularity(period)

    net = Professionals.net_earnings_cents(pid, dr)
    in_flight = Professionals.in_flight_cents(pid)
    outcome = Professionals.revenue_by_outcome(pid, dr)

    revenue_series =
      Professionals.revenue_per_period(pid, dr, gran, chart_tz(socket.assigns.tz))

    appts_series = Professionals.appointments_per_week(pid, 8)
    breakdown = breakdown_rows(socket.assigns.dimension, pid, dr)

    socket
    |> assign(:net_cents, net)
    |> assign(:in_flight_cents, in_flight)
    |> assign(:pending_count, Professionals.count_pending_requests(pid))
    |> assign(:appts_this_week, this_week_count(appts_series))
    |> assign(:outcome, outcome)
    |> assign(:breakdown, breakdown)
    |> assign(:has_revenue?, net > 0 or in_flight > 0)
    |> assign(:leakage?, outcome.refunded_cents > 0 or outcome.released_cents > 0)
    |> assign(:revenue_spec, build_revenue_spec(revenue_series, gran))
    |> assign(:appts_spec, build_appts_spec(appts_series))
    |> assign(:breakdown_spec, build_breakdown_spec(breakdown))
    |> load_payments(0)
  end

  # One page of the per-payment list (C-2); offset 0 starts the list again.
  # One row more than the page is read to know whether there is more.
  defp load_payments(socket, offset) do
    rows =
      Professionals.list_payments(
        socket.assigns.current_user.id,
        socket.assigns.period.range,
        limit: @payments_page + 1,
        offset: offset
      )

    page = Enum.take(rows, @payments_page)

    socket
    |> assign(:payments_offset, offset)
    |> assign(:payments_more?, length(rows) > @payments_page)
    |> assign(:payments_empty?, offset == 0 and page == [])
    |> stream(:payments, page, reset: offset == 0)
  end

  # The zone name handed to Postgres for the chart's bars. A legacy profile
  # value the tz database doesn't know would make the query raise, so it reads
  # as UTC — the same fallback `Mehungry.Time` uses for the period itself.
  defp chart_tz(tz), do: if(Mehungry.Time.valid_zone?(tz), do: tz, else: "Etc/UTC")

  defp assign_period(socket, period) do
    socket
    |> assign(:period, period)
    |> assign(:range, period.key)
    |> assign(:from, period.from)
    |> assign(:to, period.to)
  end

  defp load_unpaid(socket) do
    unpaid = PracticePayments.unpaid_sessions(socket.assigns.current_user.id)

    socket
    |> assign(:unpaid, unpaid)
    # Sessions whose card payment was refunded or is disputed: listed, but no
    # reminder is offered (C-6).
    |> assign(
      :no_reminder_ids,
      PracticePayments.refunded_or_disputed_ids(Enum.map(unpaid, & &1.id))
    )
  end

  # Dead-render skeleton (zeros / empty specs) — the connected mount replaces it.
  defp assign_placeholders(socket) do
    empty = %{captured_cents: 0, no_show_cents: 0, refunded_cents: 0, released_cents: 0}

    socket
    |> assign(:net_cents, 0)
    |> assign(:in_flight_cents, 0)
    |> assign(:pending_count, 0)
    |> assign(:appts_this_week, 0)
    |> assign(:outcome, empty)
    |> assign(:breakdown, [])
    |> assign(:has_revenue?, false)
    |> assign(:leakage?, false)
    |> assign(:revenue_spec, build_revenue_spec([], :day))
    |> assign(:appts_spec, build_appts_spec([]))
    |> assign(:breakdown_spec, build_breakdown_spec([]))
    |> assign(:payments_offset, 0)
    |> assign(:payments_more?, false)
    |> assign(:payments_empty?, false)
    |> stream(:payments, [])
  end

  defp breakdown_rows("service", pid, dr) do
    Professionals.revenue_by_service(pid, dr)
    |> Enum.map(fn r -> %{label: service_label(r), net_cents: r.net_cents} end)
    |> fold_top_n(6)
  end

  defp breakdown_rows("returning", pid, dr) do
    %{new_cents: n, returning_cents: r} = Professionals.revenue_new_vs_returning(pid, dr)

    [
      %{label: gettext("New clients"), net_cents: n},
      %{label: gettext("Returning clients"), net_cents: r}
    ]
  end

  defp breakdown_rows("outcome", pid, dr) do
    o = Professionals.revenue_by_outcome(pid, dr)

    [
      %{label: gettext("Captured"), net_cents: o.captured_cents},
      %{label: gettext("No-show retained"), net_cents: o.no_show_cents},
      %{label: gettext("Refunded"), net_cents: o.refunded_cents},
      %{label: gettext("Released"), net_cents: o.released_cents}
    ]
  end

  defp service_label(%{name: name}) when is_binary(name) and name != "", do: name
  defp service_label(%{kind: "intro"}), do: gettext("Intro session")
  defp service_label(%{kind: "package"}), do: gettext("Package")
  defp service_label(%{kind: "session"}), do: gettext("Session")
  defp service_label(_), do: gettext("Other / direct")

  # Keep the top N rows by net, fold the rest into one "Other" row.
  defp fold_top_n(rows, n) when length(rows) <= n, do: rows

  defp fold_top_n(rows, n) do
    {top, rest} = Enum.split(rows, n)
    other = Enum.reduce(rest, 0, &(&1.net_cents + &2))
    top ++ [%{label: gettext("Other"), net_cents: other}]
  end

  defp this_week_count([]), do: 0

  defp this_week_count(series) do
    case List.last(series) do
      %{count: c} -> c
      _ -> 0
    end
  end

  # ── Chart specs (basil marks, slate axes — matches the nutritionist section) ───

  defp build_revenue_spec(series, gran) do
    data =
      Enum.map(series, fn %{period: p, net_cents: c} ->
        %{"period" => period_label(p, gran), "euros" => euros_value(c)}
      end)

    Vl.new(width: :container, height: 200, autosize: [type: "fit", contains: "padding"])
    |> Vl.data_from_values(data)
    |> Vl.mark(:bar, color: @basil, corner_radius_end: 3, tooltip: true)
    |> Vl.encode_field(:x, "period",
      type: :ordinal,
      sort: nil,
      axis: [
        label_angle: -35,
        title: nil,
        label_color: @axis_label,
        domain_color: @axis_domain,
        tick_color: @axis_domain
      ]
    )
    |> Vl.encode_field(:y, "euros",
      type: :quantitative,
      title: gettext("€ net"),
      axis: [
        title_color: @axis_label,
        label_color: @axis_label,
        domain_color: @axis_domain,
        grid_color: @grid
      ]
    )
    |> Vl.config(
      background: "transparent",
      view: [stroke: nil],
      # Nothing under 12 px (worklist 7-H); Vega-Lite defaults to 10.
      axis: [label_font_size: 12, title_font_size: 12],
      legend: [label_font_size: 12, title_font_size: 12]
    )
    |> Vl.to_spec()
  end

  defp build_appts_spec(series) do
    data =
      Enum.map(series, fn %{period: p, count: c} ->
        %{"week" => period_label(p, :week), "count" => c}
      end)

    Vl.new(width: :container, height: 120, autosize: [type: "fit", contains: "padding"])
    |> Vl.data_from_values(data)
    |> Vl.mark(:bar, color: @basil, corner_radius_end: 3, tooltip: true)
    |> Vl.encode_field(:x, "week",
      type: :ordinal,
      sort: nil,
      axis: [
        label_angle: -35,
        title: nil,
        label_color: @axis_label,
        domain_color: @axis_domain,
        tick_color: @axis_domain
      ]
    )
    |> Vl.encode_field(:y, "count",
      type: :quantitative,
      title: nil,
      axis: [label_color: @axis_label, domain_color: @axis_domain, grid_color: @grid]
    )
    |> Vl.config(
      background: "transparent",
      view: [stroke: nil],
      # Nothing under 12 px (worklist 7-H); Vega-Lite defaults to 10.
      axis: [label_font_size: 12, title_font_size: 12],
      legend: [label_font_size: 12, title_font_size: 12]
    )
    |> Vl.to_spec()
  end

  defp build_breakdown_spec(rows) do
    data =
      Enum.map(rows, fn %{label: l, net_cents: c} ->
        %{"label" => l, "euros" => euros_value(c)}
      end)

    Vl.new(
      width: :container,
      height: max(120, length(rows) * 34),
      autosize: [type: "fit", contains: "padding"]
    )
    |> Vl.data_from_values(data)
    |> Vl.mark(:bar, color: @basil, corner_radius_end: 3, tooltip: true)
    |> Vl.encode_field(:y, "label",
      type: :nominal,
      sort: "-x",
      title: nil,
      axis: [label_color: @axis_label, domain_color: @axis_domain, tick_color: @axis_domain]
    )
    |> Vl.encode_field(:x, "euros",
      type: :quantitative,
      title: gettext("€ net"),
      axis: [
        title_color: @axis_label,
        label_color: @axis_label,
        domain_color: @axis_domain,
        grid_color: @grid
      ]
    )
    |> Vl.config(
      background: "transparent",
      view: [stroke: nil],
      # Nothing under 12 px (worklist 7-H); Vega-Lite defaults to 10.
      axis: [label_font_size: 12, title_font_size: 12],
      legend: [label_font_size: 12, title_font_size: 12]
    )
    |> Vl.to_spec()
  end

  # date_trunc returns a NaiveDateTime; label its date for the axis.
  # Readable axis labels in the reader's language ("5 Dec" / "5 Δεκ", or
  # "Dec 2026" for monthly bars) instead of ISO dates.
  defp period_label(%NaiveDateTime{} = ndt, gran),
    do: ndt |> NaiveDateTime.to_date() |> period_label(gran)

  defp period_label(%Date{} = d, :month), do: MehungryWeb.DateFmt.strftime(d, "%b %Y")
  defp period_label(%Date{} = d, _gran), do: MehungryWeb.DateFmt.strftime(d, "%-d %b")
  defp period_label(other, _gran), do: to_string(other)

  defp euros_value(cents) when is_integer(cents), do: Float.round(cents / 100, 2)
  defp euros_value(_), do: 0.0

  # ── View helpers (used by the template) ───────────────────────────────────────

  def euros(cents), do: MehungryWeb.NumFmt.euros(cents)

  attr :appt, :map, required: true
  attr :full_names, :map, required: true
  attr :tz, :any, required: true
  attr :reminder_blocked, :boolean, default: false

  # One unpaid session with its payment form (6-F) and, below it, the reminder
  # to the client (C-6).
  def unpaid_row(assigns) do
    assigns = assign(assigns, :reminder, PracticePayments.reminder_state(assigns.appt))

    ~H"""
    <li id={"unpaid-#{@appt.id}"} class="py-3">
      <div class="flex flex-wrap items-baseline gap-x-3 gap-y-1">
        <span class="text-sm font-medium text-parchment">{client_name(@appt, @full_names)}</span>
        <span class="text-xs text-parchment-dim">
          {@appt.scheduled_at
          |> Mehungry.Time.to_local(@tz)
          |> MehungryWeb.DateFmt.strftime("%a %-d %b, %H:%M")}
        </span>
        <span :if={@appt.service} class="text-xs text-parchment-dim">· {MehungryWeb.SessionTitle.service_label(
          @appt.service
        )}</span>
      </div>
      <form
        id={"unpaid-form-#{@appt.id}"}
        phx-submit="record_payment"
        class="mt-2 grid grid-cols-2 gap-2 sm:flex sm:flex-wrap sm:items-end"
      >
        <input type="hidden" name="appointment_id" value={@appt.id} />
        <label class="block min-w-0">
          <span class="sr-only">{gettext("Amount (€)")}</span>
          <input
            type="text"
            name="amount"
            inputmode="decimal"
            value={PracticePaymentLabels.amount_input(PracticePayments.expected_cents(@appt))}
            placeholder={gettext("Amount (€)")}
            aria-label={gettext("Amount (€)")}
            class="w-full sm:w-28 rounded-lg border border-ink-panel2 bg-ink px-3 py-1.5 text-sm text-parchment"
          />
        </label>
        <select
          name="method"
          aria-label={gettext("How it was paid")}
          class="w-full sm:w-auto min-w-0 rounded-lg border border-ink-panel2 bg-ink pl-3 pr-8 py-1.5 text-sm text-parchment"
        >
          <option :for={m <- PracticePaymentLabels.methods()} value={m}>
            {PracticePaymentLabels.method_label(m)}
          </option>
        </select>
        <button
          type="submit"
          class="px-3 py-1.5 rounded-lg bg-basil text-ink text-sm font-semibold hover:bg-basil-soft"
        >
          {gettext("Paid")}
        </button>
        <button
          type="button"
          phx-click="no_charge"
          phx-value-id={@appt.id}
          class="px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment-dim text-sm hover:text-parchment"
        >
          {gettext("No charge")}
        </button>
      </form>
      <div
        :if={not @reminder_blocked}
        id={"unpaid-reminder-#{@appt.id}"}
        class="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-parchment-dim"
      >
        <button
          :if={@reminder == :ready}
          type="button"
          phx-click="send_reminder"
          phx-value-id={@appt.id}
          data-confirm={
            gettext("Send %{name} an email reminder about this session?",
              name: client_name(@appt, @full_names)
            )
          }
          class="px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment-dim text-sm hover:text-parchment"
        >
          {gettext("Send reminder")}
        </button>
        <span :if={@reminder != :no_email and @appt.payment_reminder_sent_at}>
          {gettext("Reminder sent %{date}",
            date: reminder_date(@appt.payment_reminder_sent_at, @tz)
          )}
        </span>
        <span :if={@reminder == :no_email}>
          {gettext("No email address — no reminder can be sent.")}
        </span>
      </div>
    </li>
    """
  end

  # A reminder's timestamp as a date in the practice timezone.
  defp reminder_date(%DateTime{} = at, tz) do
    at
    |> DateTime.to_naive()
    |> Mehungry.Time.to_local(tz)
    |> MehungryWeb.DateFmt.strftime("%-d %b %Y")
  end

  def client_name(%{client: client} = appt, full_names) when not is_nil(client),
    do: MehungryWeb.ClientNames.name(client, full_names) || appt.external_client_name

  def client_name(appt, _full_names), do: appt.external_client_name || gettext("Client")

  attr :row, :map, required: true
  attr :id, :string, required: true
  attr :full_names, :map, required: true
  attr :tz, :any, required: true

  # One payment of the list (C-2). A grid row from `xl` up; under it the cells
  # stack two to a line, each amount with its own small label. The service sits
  # under the client's name, so the amounts keep room beside a sidebar.
  def payment_row(assigns) do
    ~H"""
    <li
      id={@id}
      class={[
        "py-3 grid grid-cols-2 sm:grid-cols-4 gap-x-4 gap-y-1 text-sm xl:gap-x-3 xl:items-baseline",
        payment_cols()
      ]}
    >
      <div class="min-w-0 text-parchment-dim [font-variant-numeric:tabular-nums]">
        {payment_date(@row.ts, @tz)}
        <span :if={session_note(@row, @tz)} class="block text-xs">
          {session_note(@row, @tz)}
        </span>
      </div>
      <div class="order-first col-span-2 sm:col-span-4 min-w-0 break-words xl:order-none xl:col-span-1">
        <span class="font-medium text-parchment">{PaymentsCsv.client_name(@row, @full_names)}</span>
        <span :if={PaymentsCsv.service_label(@row.service)} class="block text-xs text-parchment-dim">
          {PaymentsCsv.service_label(@row.service)}
        </span>
      </div>
      <div class="min-w-0 text-parchment [font-variant-numeric:tabular-nums] xl:text-right">
        <span class="block text-xs text-parchment-dim xl:hidden">{gettext("Amount")}</span>
        {euros(@row.gross_cents)}
      </div>
      <div class="min-w-0 text-parchment-dim [font-variant-numeric:tabular-nums] xl:text-right">
        <span class="block text-xs xl:hidden">{gettext("Platform fee")}</span>
        {euros(@row.fee_cents)}
      </div>
      <div class={[
        "min-w-0 font-semibold [font-variant-numeric:tabular-nums] xl:text-right",
        if(@row.net_cents > 0, do: "text-basil", else: "text-parchment")
      ]}>
        <span class="block text-xs font-normal text-parchment-dim xl:hidden">{gettext("Net")}</span>
        {euros(@row.net_cents)}
      </div>
      <div class="col-span-2 sm:col-span-4 min-w-0 break-words text-xs text-parchment-dim xl:col-span-1 xl:text-sm">
        {payment_status(@row)}
      </div>
    </li>
    """
  end

  @doc "The list's column template from `xl` up — shared by the header row and each payment."
  def payment_cols,
    do: "xl:grid-cols-[7.5rem_minmax(0,1.3fr)_5.5rem_6.5rem_5.5rem_minmax(0,1.5fr)]"

  defp payment_date(%NaiveDateTime{} = utc, tz),
    do: utc |> Mehungry.Time.to_local(tz) |> MehungryWeb.DateFmt.strftime("%-d %b %Y")

  # A payment taken at the practice is dated when it was recorded; when the
  # session was on another day, that day is shown beside it.
  defp session_note(%{source: "practice", session_at: %NaiveDateTime{} = at, ts: ts}, tz) do
    session_day = at |> Mehungry.Time.to_local(tz) |> NaiveDateTime.to_date()
    paid_day = ts |> Mehungry.Time.to_local(tz) |> NaiveDateTime.to_date()

    if session_day != paid_day,
      do: gettext("Session %{date}", date: MehungryWeb.DateFmt.strftime(session_day, "%-d %b %Y"))
  end

  defp session_note(_row, _tz), do: nil

  defp payment_status(%{source: "practice", method: method}),
    do:
      gettext("Paid at the practice · %{method}",
        method: String.downcase(PracticePaymentLabels.method_label(method))
      )

  defp payment_status(%{status: "partially_refunded", refunded_cents: refunded}),
    do: gettext("Partly refunded %{amount}", amount: euros(refunded))

  defp payment_status(%{status: "refunded", refunded_cents: refunded}),
    do: gettext("Refunded %{amount}", amount: euros(refunded))

  defp payment_status(_row), do: gettext("Paid online")

  @doc "Where the \"Download CSV\" link points for the period on screen."
  def csv_path(period),
    do: "/nutritionist/analytics/payments.csv?" <> URI.encode_query(EarningsRange.query(period))

  def range_label("week"), do: gettext("This week")
  def range_label("month"), do: gettext("This month")
  def range_label("all"), do: gettext("All time")
  def range_label("custom"), do: gettext("Custom")

  @doc "The period in words: a preset's name, or the two dates of a custom one."
  def range_label("custom", %Date{} = from, %Date{} = to),
    do:
      MehungryWeb.DateFmt.strftime(from, "%-d %b %Y") <>
        " – " <> MehungryWeb.DateFmt.strftime(to, "%-d %b %Y")

  def range_label(range, _from, _to), do: range_label(range)

  def ranges, do: @ranges
  def dimensions, do: @dimensions

  def dimension_label("service"), do: gettext("By service")
  def dimension_label("returning"), do: gettext("New vs returning")
  def dimension_label("outcome"), do: gettext("By outcome")
end
