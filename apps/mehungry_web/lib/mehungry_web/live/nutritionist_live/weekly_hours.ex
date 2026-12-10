defmodule MehungryWeb.NutritionistLive.WeeklyHours do
  @moduledoc """
  The weekly-hours grid of the nutritionist's profile editor (P2-08): each day
  can be on or off and hold **several windows** (split shifts such as 09:00–14:00
  and 17:00–21:00). Times are picked from a native `<select>` from 06:00 to
  22:00 in 15-minute steps; a day that is off is dimmed and its selects are
  disabled.

  The grid is server state, not ignored DOM: `from_rows/1` builds it from the
  stored `ProfessionalAvailability` rows, the form's `phx-change` folds the
  submitted values back in (`merge_params/2`), "Add hours" / "Remove" change it
  (`add_window/2`, `remove_window/3`), and `to_rows/1` turns it into the rows
  `Professionals.replace_availabilities/2` stores. `errors/1` catches a window
  that ends before it starts or overlaps another on the same day.

  Model: `%{dow => %{enabled: boolean, windows: [%{start: "HH:MM", end: "HH:MM"}]}}`
  for every `dow` in 0 (Sunday) .. 6 (Saturday).
  """
  use Phoenix.Component
  use Gettext, backend: MehungryWeb.Gettext

  # Rendered order (Mon → Sun) mapped to stored day_of_week (0 = Sunday).
  @days [1, 2, 3, 4, 5, 6, 0]
  @first_minute 6 * 60
  @last_minute 22 * 60
  @default_window %{start: "09:00", end: "17:00"}

  # ── Model ────────────────────────────────────────────────────────────────────

  @doc "The grid from stored availability rows (days with none are off, 09:00–17:00)."
  def from_rows(rows) do
    by_day = Enum.group_by(rows, & &1.day_of_week)

    Map.new(@days, fn dow ->
      case Map.get(by_day, dow, []) do
        [] ->
          {dow, %{enabled: false, windows: [@default_window]}}

        day_rows ->
          windows =
            day_rows
            |> Enum.sort_by(& &1.start_time, Time)
            |> Enum.map(&%{start: hhmm(&1.start_time), end: hhmm(&1.end_time)})

          {dow, %{enabled: true, windows: windows}}
      end
    end)
  end

  @doc """
  Fold the submitted `availability` params into the grid. A day that is off
  submits only its `enabled` flag (its selects are disabled), so its windows are
  kept as they were.
  """
  def merge_params(model, params) when is_map(params) do
    Map.new(model, fn {dow, day} ->
      case Map.get(params, Integer.to_string(dow)) do
        %{} = row ->
          windows =
            case row["windows"] do
              %{} = ws when map_size(ws) > 0 ->
                ws
                |> Enum.sort_by(fn {i, _} -> String.to_integer(i) end)
                |> Enum.map(fn {_i, w} -> %{start: w["start"], end: w["end"]} end)

              _ ->
                day.windows
            end

          {dow, %{enabled: row["enabled"] == "true", windows: windows}}

        _ ->
          {dow, day}
      end
    end)
  end

  def merge_params(model, _params), do: model

  @doc "Add another window after the day's last one (e.g. an evening shift)."
  def add_window(model, dow) do
    Map.update!(model, dow, fn day ->
      last_end = day.windows |> List.last() |> Map.get(:end) |> minutes()
      start = max(last_end + 60, 17 * 60)

      if start + 60 > @last_minute do
        day
      else
        window = %{start: format(start), end: format(min(start + 4 * 60, @last_minute))}
        %{day | enabled: true, windows: day.windows ++ [window]}
      end
    end)
  end

  @doc "Remove one window; a day always keeps at least one."
  def remove_window(%{} = model, dow, index) do
    Map.update!(model, dow, fn
      %{windows: [_only]} = day -> day
      day -> %{day | windows: List.delete_at(day.windows, index)}
    end)
  end

  @doc """
  `%{dow => message}` for days that are on and have a window ending before it
  starts, or two windows that overlap.
  """
  def errors(model) do
    for {dow, %{enabled: true, windows: windows}} <- model,
        message = day_error(windows),
        into: %{},
        do: {dow, message}
  end

  defp day_error(windows) do
    spans = windows |> Enum.map(&{minutes(&1.start), minutes(&1.end)}) |> Enum.sort()

    cond do
      Enum.any?(spans, fn {s, e} -> e <= s end) ->
        gettext("A window must end after it starts.")

      spans
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.any?(fn [{_, e1}, {s2, _}] -> s2 < e1 end) ->
        gettext("These hours overlap.")

      true ->
        nil
    end
  end

  @doc "Rows for `Professionals.replace_availabilities/2`: every window of every day that is on."
  def to_rows(model) do
    for {dow, %{enabled: true, windows: windows}} <- model,
        %{start: s, end: e} <- windows,
        {:ok, start_time} <- [parse(s)],
        {:ok, end_time} <- [parse(e)] do
      %{day_of_week: dow, start_time: start_time, end_time: end_time}
    end
  end

  # ── Times ────────────────────────────────────────────────────────────────────

  @doc """
  "HH:MM" choices from 06:00 to 22:00 every 15 minutes, plus `extra` (a saved
  time outside that range, so an old value still shows as itself).
  """
  def time_options(extra \\ []) do
    base = for m <- @first_minute..@last_minute//15, do: format(m)
    (base ++ Enum.reject(extra, &(&1 in base or is_nil(&1)))) |> Enum.sort()
  end

  defp hhmm(%Time{} = t), do: t |> Time.to_string() |> String.slice(0, 5)

  defp minutes(nil), do: 0

  defp minutes(hhmm) do
    case String.split(hhmm, ":") do
      [h, m | _] -> String.to_integer(h) * 60 + String.to_integer(m)
      _ -> 0
    end
  end

  defp format(minutes),
    do: :io_lib.format("~2..0B:~2..0B", [div(minutes, 60), rem(minutes, 60)]) |> to_string()

  defp parse(nil), do: :error
  defp parse(hhmm), do: Time.from_iso8601(hhmm <> ":00")

  # ── View ─────────────────────────────────────────────────────────────────────

  @doc """
  The grid. Lives inside the profile form: its inputs submit as
  `availability[dow][enabled]` and `availability[dow][windows][i][start|end]`;
  "Add hours" / "Remove" push `add_window` / `remove_window` to the LiveView.
  """
  attr :model, :map, required: true
  attr :errors, :map, default: %{}

  def grid(assigns) do
    assigns = assign(assigns, :days, @days)

    ~H"""
    <div id="availability-grid" class="divide-y divide-ink-panel2">
      <div
        :for={dow <- @days}
        id={"day-#{dow}"}
        class={[
          "flex flex-wrap items-start gap-x-4 gap-y-2 py-3",
          not @model[dow].enabled && "opacity-50"
        ]}
      >
        <%!-- The whole chip toggles the day (worklist 7-H: 44 px target). --%>
        <label class="flex min-h-11 items-center gap-2 w-36 rounded-lg border border-ink-panel2 px-3 text-parchment text-sm cursor-pointer hover:border-paprika/60">
          <input type="hidden" name={"availability[#{dow}][enabled]"} value="false" />
          <input
            type="checkbox"
            name={"availability[#{dow}][enabled]"}
            value="true"
            checked={@model[dow].enabled}
            class="rounded w-4 h-4 cursor-pointer"
          />
          {day_label(dow)}
        </label>

        <div class="space-y-2">
          <div
            :for={{window, i} <- Enum.with_index(@model[dow].windows)}
            class="flex items-center gap-2"
          >
            <.time_select
              name={"availability[#{dow}][windows][#{i}][start]"}
              value={window.start}
              disabled={not @model[dow].enabled}
              label={gettext("%{day}: from", day: day_label(dow))}
            />
            <span class="text-parchment-dim text-sm">{gettext("to")}</span>
            <.time_select
              name={"availability[#{dow}][windows][#{i}][end]"}
              value={window.end}
              disabled={not @model[dow].enabled}
              label={gettext("%{day}: until", day: day_label(dow))}
            />
            <button
              :if={@model[dow].enabled and length(@model[dow].windows) > 1}
              type="button"
              phx-click="remove_window"
              phx-value-dow={dow}
              phx-value-index={i}
              class="text-xs text-parchment-dim hover:text-paprika"
            >
              {gettext("Remove")}
            </button>
          </div>
          <button
            :if={@model[dow].enabled}
            type="button"
            phx-click="add_window"
            phx-value-dow={dow}
            class="tap-target text-xs text-paprika hover:text-paprika-soft"
          >
            {gettext("+ Add hours")}
          </button>
          <p :if={@errors[dow]} class="text-rose-400 text-xs">{@errors[dow]}</p>
        </div>
      </div>
    </div>
    """
  end

  attr :name, :string, required: true
  attr :value, :string, required: true
  attr :disabled, :boolean, default: false
  attr :label, :string, required: true

  defp time_select(assigns) do
    assigns = assign(assigns, :options, time_options([assigns.value]))

    ~H"""
    <select
      name={@name}
      disabled={@disabled}
      aria-label={@label}
      class="w-24 bg-ink-panel2 text-parchment border border-ink-panel2 rounded px-2 py-1.5 text-sm tabular-nums focus:outline-none focus:border-paprika disabled:cursor-not-allowed"
    >
      <option :for={t <- @options} value={t} selected={t == @value}>{t}</option>
    </select>
    """
  end

  defp day_label(1), do: gettext("Monday")
  defp day_label(2), do: gettext("Tuesday")
  defp day_label(3), do: gettext("Wednesday")
  defp day_label(4), do: gettext("Thursday")
  defp day_label(5), do: gettext("Friday")
  defp day_label(6), do: gettext("Saturday")
  defp day_label(0), do: gettext("Sunday")
end
