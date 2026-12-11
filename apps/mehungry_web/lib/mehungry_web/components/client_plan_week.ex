defmodule MehungryWeb.ClientPlanWeek do
  @moduledoc """
  "Your plan this week" (worklist 8-E): the card the client's hub leads with —
  the week's days at a glance, "Download PDF" (the printable plan,
  `/my-nutritionist/plan`) and the daily exchanges, read-only. The nutritionist's
  "View as client" preview renders the same card, so the two can't differ.

  Data comes from the same functions as the printout: `History.week_plan/4`
  (names as the workspace shows them) and the client file's exchange plan.
  """
  use MehungryWeb, :html

  alias Mehungry.{History, Professionals}

  @doc """
  The week starting `monday` of `client_id`'s plan by `professional_id`, in
  `locale`, or nil when there is nothing to show (no meal, no exchanges).
  """
  def load(professional_id, client_id, %Date{} = monday, locale) do
    days = History.week_plan(client_id, monday, locale, workspace: true)
    record = Professionals.get_client_record_by_user(professional_id, client_id)
    plan = (record && record.exchange_plan) || %{}
    keys = Enum.filter(Mehungry.Food.Exchanges.group_keys(), &Map.has_key?(plan, &1))

    if Enum.all?(days, &(&1.slots == [])) and keys == [] do
      nil
    else
      %{
        monday: monday,
        days: days,
        exchange_rows: Enum.map(keys, &{&1, Map.fetch!(plan, &1)}),
        exchange_totals: Mehungry.Food.Exchanges.totals(plan)
      }
    end
  end

  attr :plan, :map, required: true
  attr :today, Date, required: true
  attr :pdf_href, :string, default: nil
  attr :calendar_href, :string, default: nil
  attr :id, :string, default: "client-plan-week"

  def card(assigns) do
    assigns =
      assigns
      |> assign(
        :next?,
        Date.compare(assigns.plan.monday, Date.beginning_of_week(assigns.today)) == :gt
      )
      |> assign(
        :pdf_id,
        if(assigns.id == "client-plan-week", do: "client-plan-pdf", else: assigns.id <> "-pdf")
      )

    ~H"""
    <section
      id={@id}
      class="mb-10 rounded-xl border border-basil/40 bg-ink-panel p-5"
      aria-labelledby={@id <> "-title"}
    >
      <div class="flex flex-wrap items-start justify-between gap-3 mb-4">
        <div>
          <h2 id={@id <> "-title"} class="text-xl font-display font-bold text-parchment">
            {if @next?, do: gettext("Your plan next week"), else: gettext("Your plan this week")}
          </h2>
          <p class="text-sm text-parchment-dim">
            {gettext("%{from} – %{to}",
              from: MehungryWeb.DateFmt.strftime(@plan.monday, "%-d %b"),
              to: MehungryWeb.DateFmt.strftime(Date.add(@plan.monday, 6), "%-d %b")
            )}
          </p>
        </div>
        <div class="flex flex-wrap gap-2">
          <.action :if={@pdf_href} id={@pdf_id} size={:sm} navigate={@pdf_href}>
            <.icon name="hero-arrow-down-tray" class="w-4 h-4" /> {gettext("Download PDF")}
          </.action>
          <.action
            :if={@calendar_href}
            id={@id <> "-calendar"}
            variant={:secondary}
            size={:sm}
            navigate={@calendar_href}
          >
            <.icon name="hero-calendar-days" class="w-4 h-4" /> {gettext("Open calendar")}
          </.action>
        </div>
      </div>

      <ol class="grid gap-2 sm:grid-cols-2">
        <li
          :for={day <- shown_days(@plan.days, @today)}
          id={"client-plan-day-#{day.date}"}
          class={[
            "rounded-lg border px-3 py-2",
            if(day.date == @today,
              do: "border-basil/60 bg-basil/10",
              else: "border-ink-panel2"
            )
          ]}
        >
          <p class="text-sm font-semibold text-parchment">
            {MehungryWeb.DateFmt.strftime(day.date, "%A %-d")}
            <span :if={day.date == @today} class="ml-1 text-xs font-normal text-basil-soft">
              {gettext("today")}
            </span>
          </p>
          <p :if={day.slots == []} class="text-xs text-parchment-dim">
            {gettext("Nothing planned")}
          </p>
          <p :for={slot <- day.slots} class="text-xs text-parchment-dim leading-relaxed">
            <span class="text-parchment">{MehungryWeb.MealTypeLabels.label(slot.meal_type)}:</span>
            {Enum.map_join(slot.items, ", ", & &1.title)}
          </p>
        </li>
      </ol>
      <p :if={hidden_days(@plan.days, @today) > 0} class="mt-2 text-xs text-parchment-dim">
        {ngettext(
          "Nothing planned on the other day.",
          "Nothing planned on the other %{count} days.",
          hidden_days(@plan.days, @today)
        )}
      </p>

      <div :if={@plan.exchange_rows != []} id="client-plan-exchanges" class="mt-5">
        <h3 class="text-sm font-semibold text-parchment mb-1">{gettext("Daily exchanges")}</h3>
        <p class="text-xs text-parchment-dim mb-2">
          {gettext(
            "How many portions of each group to eat a day. The PDF lists the foods that count as one."
          )}
        </p>
        <ul class="flex flex-wrap gap-2">
          <li
            :for={{key, n} <- @plan.exchange_rows}
            class="rounded-full border border-ink-panel2 px-2.5 py-0.5 text-xs text-parchment"
          >
            {MehungryWeb.ExchangeLabels.group_label(key)}
            <b class="tabular-nums">{count_text(n)}</b>
          </li>
        </ul>
        <p class="mt-2 text-xs text-parchment-dim tabular-nums">
          {gettext("About %{kcal} kcal a day · C %{c} g · P %{p} g · F %{f} g",
            kcal: round(@plan.exchange_totals.kcal),
            c: round(@plan.exchange_totals.carbs),
            p: round(@plan.exchange_totals.protein),
            f: round(@plan.exchange_totals.fat)
          )}
        </p>
      </div>
    </section>
    """
  end

  # The days with meals, and today: seven "nothing planned" boxes would push
  # the rest of the hub off a phone screen.
  defp shown_days(days, today), do: Enum.filter(days, &(&1.slots != [] or &1.date == today))

  defp hidden_days(days, today), do: length(days) - length(shown_days(days, today))

  defp count_text(n) when is_number(n) and n == trunc(n), do: Integer.to_string(trunc(n))
  defp count_text(n), do: MehungryWeb.NumFmt.num(n)
end
