defmodule MehungryWeb.NutritionistLive.VitaminsMinerals do
  @moduledoc """
  "Vitamins & minerals" on the nutritionist's Plan: a summary cell per day in
  the week grid ("● 3 low") and the day's full list in a modal — each
  nutrient's total against the client's daily reference
  (`Mehungry.Food.MicronutrientReference`, EFSA; the EU NRV without a sex; no
  reference for a child), computed by `Mehungry.Professionals.DayMicronutrients`.

  Missing data is never shown as 0: a total with foods lacking a value reads
  "≥", its bar has a dashed tail, and the foods are named.
  """
  use MehungryWeb, :html

  alias Mehungry.Food.MicronutrientReference
  alias MehungryWeb.{DateFmt, NumFmt, NutrientLabels}

  # The bar's scale: 150% of the reference fills it; the tick marks 100%.
  @scale 150

  ## ------------------------------------------------------------ Summary cell

  @doc """
  The grid cell for one day: a button opening the day's list, worded from the
  day's statuses. `day` is a `DayMicronutrients` day (or nil: "—"); `draft?`
  marks a day whose numbers come from the pending AI draft.
  """
  attr :date, Date, required: true
  attr :id, :string, default: nil
  attr :day, :map, default: nil
  attr :draft?, :boolean, default: false
  attr :class, :any, default: nil

  def summary_button(assigns) do
    assigns = assign(assigns, :summary, summary(assigns.day))

    ~H"""
    <%= if @day do %>
      <button
        type="button"
        id={@id || "micros-#{@date}"}
        phx-click="micros_open"
        phx-value-date={Date.to_iso8601(@date)}
        aria-label={
          gettext("Vitamins & minerals, %{day}: %{summary}",
            day: DateFmt.strftime(@date, "%A, %B %-d"),
            summary: @summary.text
          )
        }
        class={[
          "rounded px-1 py-0.5 text-xs leading-tight tabular-nums hover:bg-ink-panel2 focus-visible:outline focus-visible:outline-2 focus-visible:outline-basil",
          @draft? && "border-b border-dashed border-paprika/60",
          @class
        ]}
      >
        <span :if={@draft?} class="text-paprika">{gettext("Draft")} ·</span>
        <span class={summary_class(@summary.tone)}>
          <span aria-hidden="true">{summary_icon(@summary.tone)}</span>
          {@summary.text}
        </span>
        <span :if={@summary.over > 0} class="block text-status-crit">
          ▲ {ngettext("1 over a limit", "%{count} over a limit", @summary.over)}
        </span>
      </button>
    <% else %>
      <span class="text-parchment-dim/40 text-sm">—</span>
    <% end %>
    """
  end

  defp summary(nil), do: %{tone: :none, text: "", over: 0}

  defp summary(%{rows: rows, low: low}) do
    over = Enum.count(rows, &(&1.status in [:over_upper, :over_limit]))
    focus = Enum.filter(rows, & &1.focus?)

    cond do
      Enum.all?(rows, &(&1.status == :no_data)) ->
        %{tone: :neutral, text: gettext("No data"), over: over}

      Enum.all?(rows, &(&1.status in [:no_reference, :no_data])) ->
        %{tone: :neutral, text: gettext("Amounts"), over: over}

      # Name one or two; more as a count.
      low != [] and length(low) <= 2 ->
        names = Enum.map_join(low, ", ", &short_name(rows, &1))
        %{tone: :low, text: gettext("%{names} low", names: names), over: over}

      low != [] ->
        %{tone: :low, text: ngettext("1 low", "%{count} low", length(low)), over: over}

      focus != [] and Enum.all?(focus, &(&1.status in [:met, :limit_ok])) ->
        %{tone: :met, text: gettext("Focus met"), over: over}

      true ->
        %{tone: :neutral, text: gettext("None low"), over: over}
    end
  end

  # "Vitamin B1 (Thiamin)" → "Vitamin B1", "Folate (Vitamin B9)" → "Folate".
  defp short_name(rows, key) do
    rows
    |> Enum.find(&(&1.key == key))
    |> Map.fetch!(:label)
    |> NutrientLabels.translate_name()
    |> String.replace(~r/\s*\(.*\)$/u, "")
  end

  defp summary_class(:low), do: "text-status-warn font-semibold"
  defp summary_class(:met), do: "text-basil"
  defp summary_class(_), do: "text-parchment-dim"

  defp summary_icon(:low), do: "●"
  defp summary_icon(:met), do: "✓"
  defp summary_icon(_), do: ""

  ## ------------------------------------------------------------ Modal body

  @doc """
  The day's list, for the Plan's `day_micros_modal`. `meals` is
  `[%{id | nil, label}]` (an id links to the meal editor; draft meals have
  none), `macro` the day's `NutrientUtils.macro_summary/1` or nil.
  """
  attr :id, :string, required: true
  attr :date, Date, required: true
  attr :day, :map, default: nil
  attr :draft?, :boolean, default: false
  attr :draft_reopened, :boolean, default: false, doc: "the draft is a reopened sent week (D-5)"
  attr :reference, :map, required: true
  attr :macro, :map, default: nil
  attr :meals, :list, default: []
  attr :client_href, :string, default: nil
  attr :prev, Date, default: nil
  attr :next, Date, default: nil

  def modal_body(assigns) do
    assigns =
      assign(assigns,
        groups: groups(assigns.day, assigns.reference),
        low: if(assigns.day, do: assigns.day.low_count, else: 0),
        no_data:
          if(assigns.day, do: Enum.count(assigns.day.rows, &(&1.status == :no_data)), else: 0)
      )

    ~H"""
    <div class="space-y-4">
      <div class="flex items-center gap-2 pr-10">
        <button
          type="button"
          phx-click="micros_open"
          phx-value-date={@prev && Date.to_iso8601(@prev)}
          disabled={is_nil(@prev)}
          aria-label={gettext("Previous day")}
          class="rounded p-1 text-parchment-dim hover:text-parchment hover:bg-ink-panel2 disabled:opacity-30"
        >
          <.icon name="hero-chevron-left" class="w-4 h-4" />
        </button>
        <h2 id={"#{@id}-title"} class="text-lg font-semibold text-parchment">
          {gettext("Vitamins & minerals")}
          <span class="text-parchment-dim font-normal">
            · {DateFmt.strftime(@date, "%a %-d %b")}
          </span>
        </h2>
        <button
          type="button"
          phx-click="micros_open"
          phx-value-date={@next && Date.to_iso8601(@next)}
          disabled={is_nil(@next)}
          aria-label={gettext("Next day")}
          class="rounded p-1 text-parchment-dim hover:text-parchment hover:bg-ink-panel2 disabled:opacity-30"
        >
          <.icon name="hero-chevron-right" class="w-4 h-4" />
        </button>
      </div>

      <div id={"#{@id}-description"} class="text-xs text-parchment-dim space-y-1">
        <p>
          {reference_line(@reference)}
          <.link
            :if={@reference.source == :nrv and @client_href}
            navigate={@client_href}
            class="ml-1 text-paprika hover:underline"
          >
            {gettext("Add sex and age for personal values")}
          </.link>
        </p>
        <p :if={@reference.client_limits != []} id={"#{@id}-client-limits"}>
          {client_limits_line(@reference)}
        </p>
        <p :if={@day} class="tabular-nums">
          <span :if={@macro}>
            {gettext("%{kcal} kcal", kcal: @macro.energy_kcal)} · {gettext(
              "P %{p} · C %{c} · F %{f}",
              p: round(@macro.protein_g),
              c: round(@macro.carbs_g),
              f: round(@macro.fat_g)
            )}
          </span>
          <span :if={@low > 0} class="ml-2 text-status-warn font-semibold">
            ● {ngettext("1 low", "%{count} low", @low)}
          </span>
          <span :if={@no_data > 0} class="ml-2">
            {ngettext("1 without data", "%{count} without data", @no_data)}
          </span>
        </p>
      </div>

      <p
        :if={@draft?}
        id={"#{@id}-draft"}
        class="rounded-lg border border-dashed border-paprika/60 bg-paprika/5 px-3 py-2 text-sm text-paprika"
      >
        <%= if @draft_reopened do %>
          {gettext("Draft — not approved yet")}
        <% else %>
          {gettext("AI draft — not approved yet")}
        <% end %>
      </p>

      <%= if @day do %>
        <div class="grid gap-x-8 gap-y-5 sm:grid-cols-2">
          <section
            :for={{group, rows} <- @groups}
            aria-label={group_label(group)}
            class={group == :focus && "sm:col-span-2 rounded-xl border border-line px-3 py-3"}
          >
            <h3 class="mb-2 text-xs uppercase tracking-wide text-basil-soft">
              {group_label(group)}
            </h3>
            <p
              :if={group == :focus}
              id={"#{@id}-focus-note"}
              class="-mt-1 mb-2 text-xs text-parchment-dim"
            >
              <%= if @reference.focus_chosen? do %>
                {gettext("Chosen by you — only these are reported as low.")}
                <button
                  type="button"
                  phx-click="micros_focus_reset"
                  class="ml-1 text-paprika hover:underline"
                >
                  {gettext("Use defaults")}
                </button>
              <% else %>
                {gettext(
                  "Default for this client — only these are reported as low. Star the ones you want to choose your own."
                )}
              <% end %>
            </p>
            <ul class={
              if group == :focus,
                do: "grid gap-x-8 gap-y-2.5 sm:grid-cols-2",
                else: "space-y-2.5"
            }>
              <li :for={row <- rows} id={"micro-#{row.key}"}>
                <.nutrient_row row={row} />
              </li>
            </ul>
          </section>
        </div>
      <% else %>
        <p class="text-sm text-parchment-dim">{gettext("No meals on this day.")}</p>
      <% end %>

      <div :if={@meals != []} class="border-t border-line pt-3">
        <h3 class="mb-1 text-xs uppercase tracking-wide text-basil-soft">
          {gettext("Meals this day")}
        </h3>
        <ul class="flex flex-wrap gap-x-3 gap-y-1 text-sm">
          <li :for={meal <- @meals}>
            <button
              :if={meal.id}
              type="button"
              phx-click="edit_modal"
              phx-value-id={meal.id}
              class="text-paprika hover:underline"
            >
              {meal.label} ›
            </button>
            <span :if={is_nil(meal.id)} class="text-parchment-dim">{meal.label}</span>
          </li>
        </ul>
      </div>

      <details class="text-xs text-parchment-dim">
        <summary class="cursor-pointer select-none hover:text-parchment">
          {gettext("What is this?")}
        </summary>
        <p class="mt-1 leading-relaxed">
          {gettext(
            "The total of each nutrient in the day's meals, compared with the daily reference for this client. References are from EFSA, the EU food-safety authority (the EU label reference when the file has no sex). Food data comes from USDA; some foods have no value for some nutrients, so totals marked ≥ may be higher. Thiamin and niacin follow the client's calorie aim; zinc assumes a mixed diet; from 50 a woman's iron is the post-menopausal value. A guide for planning, not a lab result."
          )}
        </p>
      </details>
    </div>
    """
  end

  attr :row, :map, required: true

  defp nutrient_row(assigns) do
    # Only the focus nutrients are reported as low: the others read neutral.
    assigns = assign(assigns, :tone, tone(assigns.row))

    ~H"""
    <div>
      <div class="flex items-baseline gap-2 text-sm">
        <button
          type="button"
          phx-click="micros_focus"
          phx-value-key={@row.key}
          aria-pressed={to_string(@row.focus?)}
          aria-label={
            if @row.focus?,
              do:
                gettext("Remove %{name} from focus", name: NutrientLabels.translate_name(@row.label)),
              else: gettext("Add %{name} to focus", name: NutrientLabels.translate_name(@row.label))
          }
          class={[
            "self-center rounded p-0.5",
            if(@row.focus?, do: "text-paprika", else: "text-parchment-dim hover:text-paprika")
          ]}
        >
          <.icon name={if @row.focus?, do: "hero-star-solid", else: "hero-star"} class="w-3.5 h-3.5" />
        </button>
        <span class="flex-1 text-parchment">
          {NutrientLabels.translate_name(@row.label)}
          <span
            :if={@row.set_by == :nutritionist}
            class="ml-1 rounded border border-line px-1 py-px text-[11px] text-parchment-dim"
            title={gettext("Set on the client file; replaces the EFSA value")}
          >
            {gettext("your limit")}
          </span>
        </span>
        <span class="tabular-nums text-basil">
          <%= if @row.amount do %>
            {if @row.missing > 0 and @row.status != :no_data, do: "≥ "}{amount(@row.amount)}
            <span class="text-parchment-dim">{unit(@row.unit)}</span>
          <% else %>
            <span class="text-parchment-dim">{gettext("No data")}</span>
          <% end %>
        </span>
        <span class={[
          "text-right tabular-nums text-sm whitespace-nowrap",
          if(@row.limit?, do: "w-28", else: "w-16"),
          pct_class(@tone)
        ]}>
          {pct_text(@row)}
        </span>
      </div>
      <.bar :if={@row.amount && @row.reference} row={@row} tone={@tone} />
      <div
        :if={is_nil(@row.amount)}
        class="mt-1 h-1.5 rounded-full border border-dotted border-parchment-dim/50"
        aria-hidden="true"
      >
      </div>
      <p :if={status_note(@tone)} class={["mt-0.5 text-xs", pct_class(@tone)]}>
        {status_note(@tone)}
      </p>
      <details :if={@row.missing > 0 and @row.amount} class="mt-0.5 text-xs text-parchment-dim">
        <summary class="cursor-pointer select-none">
          {ngettext("1 food has no data", "%{count} foods have no data", @row.missing)}
        </summary>
        <p class="mt-0.5">{Enum.join(@row.missing_foods, ", ")}</p>
      </details>
    </div>
    """
  end

  attr :row, :map, required: true
  attr :tone, :atom, required: true

  defp bar(assigns) do
    pct = assigns.row.pct || 0
    filled = min(pct, @scale) / @scale * 100

    assigns =
      assign(assigns,
        filled: filled,
        tick: 100 / @scale * 100,
        gap?: assigns.row.missing > 0
      )

    ~H"""
    <div
      class="relative mt-1 h-1.5 rounded-full bg-ink-panel2"
      role="meter"
      aria-valuemin="0"
      aria-valuemax={@row.reference}
      aria-valuenow={@row.amount}
      aria-label={
        gettext("%{name}: %{amount}, %{pct}% of reference",
          name: NutrientLabels.translate_name(@row.label),
          amount: "#{amount(@row.amount)} #{unit(@row.unit)}",
          pct: @row.pct
        )
      }
    >
      <div
        class={["absolute inset-y-0 left-0 rounded-full", bar_class(@tone)]}
        style={"width: #{Float.round(@filled * 1.0, 1)}%"}
      >
      </div>
      <%!-- The known part is solid; with foods lacking data the rest of the
           track is dashed: "could be more". --%>
      <div
        :if={@gap? and @filled < 100}
        class="absolute top-1/2 right-0 border-t border-dashed border-parchment-dim"
        style={"left: #{Float.round(@filled * 1.0, 1)}%"}
      >
      </div>
      <div
        class="absolute -top-0.5 -bottom-0.5 w-px bg-line"
        style={"left: #{Float.round(@tick, 1)}%"}
      >
      </div>
    </div>
    """
  end

  ## ------------------------------------------------------------ Helpers

  defp groups(nil, _reference), do: []

  defp groups(%{rows: rows}, reference) do
    focus =
      Enum.flat_map(reference.focus, fn key -> Enum.filter(rows, &(&1.key == key)) end)

    rest = Enum.reject(rows, & &1.focus?)

    [
      {:focus, focus},
      {:vitamin, Enum.filter(rest, &(&1.group == :vitamin))},
      {:mineral, Enum.filter(rest, &(&1.group == :mineral))},
      {:limit, Enum.filter(rest, &(&1.group == :limit))}
    ]
    |> Enum.reject(fn {_g, rows} -> rows == [] end)
  end

  defp group_label(:focus), do: gettext("Focus for this client")
  defp group_label(:vitamin), do: gettext("Vitamins")
  defp group_label(:mineral), do: gettext("Minerals")
  defp group_label(:limit), do: gettext("Limit")

  @doc "The reference the day is compared with, in words."
  def reference_line(%{source: :none}),
    do: gettext("Adult references don't apply to children. Amounts only.")

  def reference_line(%{source: :nrv}),
    do: gettext("Compared with: EU label reference (NRV), average adult.")

  def reference_line(%{source: :efsa, profile: profile}),
    do: gettext("Compared with: EFSA reference, %{group}.", group: person(profile))

  @doc "Which rows the client file's own limits replace, in words."
  def client_limits_line(%{client_limits: keys, phase: phase}) do
    names =
      MicronutrientReference.nutrients()
      |> Enum.filter(fn {key, _, _, _} -> key in keys end)
      |> Enum.map_join(", ", fn {_, label, _, _} -> NutrientLabels.translate_name(label) end)

    case MehungryWeb.NutritionistLive.ClientDetailComponents.dietary_phase_label(phase) do
      nil ->
        gettext("%{nutrients}: your limits from the client file, in place of EFSA.",
          nutrients: names
        )

      label ->
        gettext("%{nutrients}: your limits from the client file (%{phase}), in place of EFSA.",
          nutrients: names,
          phase: label
        )
    end
  end

  defp person(%{sex: sex, age_band: band, state: state}) do
    who = if sex == "male", do: gettext("man"), else: gettext("woman")

    [
      if(band, do: "#{who} #{String.replace(band, "-", "–")}", else: who),
      case state do
        :pregnant -> gettext("pregnant")
        :breastfeeding -> gettext("breastfeeding")
        nil -> nil
      end
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(", ")
  end

  # The status as shown: a nutrient out of focus is never "low".
  defp tone(%{focus?: false, status: s}) when s in [:low, :not_enough_data], do: :near
  defp tone(%{status: s}), do: s

  defp pct_text(%{status: :no_data}), do: ""
  defp pct_text(%{pct: nil}), do: ""

  defp pct_text(%{limit?: true, reference: limit}),
    do: gettext("of %{limit} mg", limit: NumFmt.num(round(limit)))

  defp pct_text(%{pct: pct}) when pct > @scale, do: ">#{@scale}%"
  defp pct_text(%{pct: pct, missing: m}) when m > 0, do: "≥ #{pct}%"
  defp pct_text(%{pct: pct}), do: "#{pct}%"

  defp pct_class(:low), do: "text-status-warn"
  defp pct_class(s) when s in [:over_upper, :over_limit], do: "text-status-crit font-semibold"
  defp pct_class(:met), do: "text-basil"
  defp pct_class(_), do: "text-parchment-dim"

  defp bar_class(:low), do: "bg-status-warn"
  defp bar_class(:not_enough_data), do: "bg-status-warn/60"
  defp bar_class(:near), do: "bg-parchment-dim"
  defp bar_class(:met), do: "bg-basil"
  defp bar_class(:limit_ok), do: "bg-basil"
  defp bar_class(s) when s in [:over_upper, :over_limit], do: "bg-status-crit"
  defp bar_class(_), do: "bg-parchment-dim"

  defp status_note(:over_upper), do: "▲ " <> gettext("Above safe upper limit")
  defp status_note(:over_limit), do: "▲ " <> gettext("Above the limit")
  defp status_note(:not_enough_data), do: gettext("Not enough data")
  defp status_note(_), do: nil

  defp amount(a) when a >= 100, do: NumFmt.num(round(a))
  defp amount(a) when a >= 10, do: NumFmt.num(Float.round(a, 1))
  defp amount(a), do: NumFmt.num(Float.round(a, 2))

  defp unit(:ug), do: "µg"
  defp unit(:mg), do: "mg"
  defp unit(:g), do: "g"
end
