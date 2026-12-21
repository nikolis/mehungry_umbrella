defmodule MehungryWeb.MeasurementChart do
  @moduledoc """
  The client body-measurement **progress dashboard**, shared by the nutritionist
  client file (`ClientDetail`) and the client's own profile (`ProfileLive`).

  A measurement history is `[%{date: ~D[...], source:, <metric> => number | nil}]`
  as returned by `Mehungry.Professionals.measurement_history/1`, plus a static
  reference `context` (`%{height_m:, sex:, ideal_weight_kg:}` from the latest
  intake, via `Professionals.measurement_context/1`) used to draw grounded goal
  lines and healthy bands.

  Rendering is **hand-built inline SVG**, not a JS charting library: the data is
  tiny (a handful of points), the layout is a KPI-card grid + a single focused
  trend chart (which no declarative chart grammar expresses cleanly), and SVG
  server-renders instantly with pixel-exact design-token theming and no
  connect round-trip. Each metric has its own unit, so the detail chart shows
  **one metric at a time** (a shared y-axis across kg / % / cm / kcal would
  mislead); the KPI cards surface every metric's headline + delta + sparkline at
  once. `progress_dashboard/1` is the function component the LiveViews embed.
  """

  use Phoenix.Component
  import Phoenix.HTML, only: [raw: 1]
  use Gettext, backend: MehungryWeb.Gettext

  # ── design tokens (these surfaces are always on the dark `ink-panel`) ──────────
  @c_basil "#45C4AE"
  @c_paprika "#E8622C"
  @c_grid "#332e20"
  @c_dim "#A9A08C"
  @c_panel "#211D16"
  @c_bad "#EF4444"

  # ── chart geometry (viewBox units; the <svg> scales to 100% width) ─────────────
  # MIRRORED in MehungryWeb.ProgressOverlayChart: photo_strip/1 pins thumbnails
  # to whichever chart renders above it via this margin math, so the two modules'
  # geometry constants must stay identical.
  @w 680
  @h 280
  @ml 52
  @mr 20
  @mt 24
  @mb 44

  # metric key => {label, unit | nil}. Order is the selector/card display order.
  @metrics [
    {"weight_kg", {"Weight", "kg"}},
    {"body_fat_percentage", {"Body fat", "%"}},
    {"waist_cm", {"Waist", "cm"}},
    # Hip is stored as glutes_cm (the same WHO site); WHR is computed (P2-06).
    {"glutes_cm", {"Hip", "cm"}},
    {"waist_hip_ratio", {"Waist-to-hip ratio", nil}},
    {"muscle_mass_kg", {"Muscle mass", "kg"}},
    {"arm_cm", {"Mid-upper arm", "cm"}},
    {"thigh_cm", {"Thigh", "cm"}},
    {"calf_cm", {"Calf", "cm"}},
    {"bmi", {"BMI", nil}},
    {"bmr_kcal", {"BMR", "kcal"}},
    # Blood pressure (6-H).
    {"bp_systolic", {"Blood pressure (systolic)", "mmHg"}},
    {"bp_diastolic", {"Blood pressure (diastolic)", "mmHg"}},
    # Earlier, non-standard sites: charted only where readings exist.
    {"hands_cm", {"Hands", "cm"}},
    {"feet_cm", {"Feet", "cm"}}
  ]

  # key => atom, fixed at compile time — history points are atom-keyed maps, but
  # `String.to_existing_atom/1` at runtime would depend on which modules happen
  # to have been loaded (it broke in isolated unit tests). Unknown keys raise.
  @metric_atoms Map.new(@metrics, fn {key, _} -> {key, String.to_atom(key)} end)

  defp metric_atom(key), do: Map.fetch!(@metric_atoms, key)

  # Which direction of change reads as progress, so a delta can be tinted. `:none`
  # metrics (BMR) are never judged — the arrow still shows the real direction.
  @good_direction %{
    "weight_kg" => :down,
    "body_fat_percentage" => :down,
    "waist_cm" => :down,
    "muscle_mass_kg" => :up,
    # Circumference measurements with no universal "better" direction — show the
    # real arrow but never tint it good/bad.
    "hands_cm" => :none,
    "glutes_cm" => :none,
    "feet_cm" => :none,
    "arm_cm" => :none,
    "thigh_cm" => :none,
    "calf_cm" => :none,
    # A lower waist-to-hip ratio means less central fat.
    "waist_hip_ratio" => :down,
    "bmi" => :down,
    "bmr_kcal" => :none,
    "bp_systolic" => :down,
    "bp_diastolic" => :down
  }

  @doc "All metric keys in display order."
  def metric_keys, do: Enum.map(@metrics, &elem(&1, 0))

  @doc "Display label for a metric key (e.g. `\"weight_kg\"` → `\"Weight\"`)."
  def metric_label(key) do
    case List.keyfind(@metrics, key, 0) do
      {_, {label, _unit}} -> translate_label(label)
      _ -> key
    end
  end

  # @metrics labels are compile-time, so gettext is applied here at runtime.
  defp translate_label("Weight"), do: gettext("Weight")
  defp translate_label("Body fat"), do: gettext("Body fat")
  defp translate_label("Waist"), do: gettext("Waist")
  defp translate_label("Muscle mass"), do: gettext("Muscle mass")
  defp translate_label("Hands"), do: gettext("Hands")
  defp translate_label("Glutes"), do: gettext("Glutes")
  defp translate_label("Hip"), do: gettext("Hip")
  defp translate_label("Waist-to-hip ratio"), do: gettext("Waist-to-hip ratio")
  defp translate_label("Mid-upper arm"), do: gettext("Mid-upper arm")
  defp translate_label("Thigh"), do: gettext("Thigh")
  defp translate_label("Calf"), do: gettext("Calf")
  defp translate_label("Blood pressure (systolic)"), do: gettext("Blood pressure (systolic)")
  defp translate_label("Blood pressure (diastolic)"), do: gettext("Blood pressure (diastolic)")
  defp translate_label("Feet"), do: gettext("Feet")
  defp translate_label("BMI"), do: gettext("BMI")
  defp translate_label("BMR"), do: gettext("BMR")
  defp translate_label(other), do: other

  @doc "Unit string for a metric key, or `nil` (e.g. BMI)."
  def metric_unit(key) do
    case List.keyfind(@metrics, key, 0) do
      {_, {_label, unit}} -> unit
      _ -> nil
    end
  end

  @doc """
  The metric keys that have **at least 2** dated points in `history` (enough to
  draw a trend), in display order.
  """
  def available_metrics(history) do
    Enum.filter(metric_keys(), fn key ->
      Enum.count(history, fn point -> point[metric_atom(key)] end) >= 2
    end)
  end

  @doc """
  Pick which metric to show: keep `current` if it's still available, else the
  first available, else `nil`.
  """
  def pick_metric(current, available) do
    cond do
      current && current in available -> current
      available != [] -> hd(available)
      true -> nil
    end
  end

  # ── KPI cards ──────────────────────────────────────────────────────────────────

  # Not a KPI card (7-I): BMR is an energy figure (the Energy card shows it)
  # and the diastolic pressure is read with the systolic, as one "128/84" card.
  @not_cards ~w(bmr_kcal bp_diastolic)

  @doc """
  One KPI-card map per available metric: current value, the change since the
  first reading (value + direction arrow + good/bad/flat tone, and the date it
  counts from — `since`), and a sparkline SVG. `context` (from
  `Professionals.measurement_context/1`) decides which way is good for weight:
  the client's goal, never the direction alone (7-I).
  """
  def cards(history, context \\ %{}) do
    history
    |> available_metrics()
    |> Enum.reject(&(&1 in @not_cards))
    # In pregnancy today's BMI isn't a measure to follow (10-C): it isn't shown.
    |> Enum.reject(&(&1 == "bmi" and match?(%{pregnant: true}, context)))
    |> Enum.map(&card(history, &1, context || %{}))
  end

  defp card(history, "bp_systolic" = key, context) do
    card = base_card(history, key, context)
    dia = present_points(history, "bp_diastolic")

    case {List.last(present_points(history, key)), List.last(dia)} do
      {%{date: d, value: sys}, %{date: d, value: last_dia}} ->
        first_dia = List.first(dia).value

        sys_delta =
          List.last(present_points(history, key)).value -
            List.first(present_points(history, key)).value

        %{
          card
          | label: gettext("Blood pressure"),
            current: bp_text(sys, last_dia),
            current_display: bp_text(sys, last_dia) <> " mmHg",
            delta_abs: signed(sys_delta) <> "/" <> signed(last_dia - first_dia) <> " mmHg",
            arrow: ""
        }

      _ ->
        card
    end
  end

  defp card(history, key, context), do: base_card(history, key, context)

  defp base_card(history, key, context) do
    pts = present_points(history, key)
    first = List.first(pts)
    last = List.last(pts).value
    delta = last - first.value
    tone = tone(key, delta, context, first.value)
    first_only? = pts |> Enum.map(& &1.date) |> Enum.uniq() |> length() == 1

    %{
      key: key,
      label: metric_label(key),
      unit: metric_unit(key) || "",
      current: fmt_metric(key, last),
      current_display: fmt_metric(key, last) <> maybe_unit(metric_unit(key)),
      # "no change", not "– 0 cm" (7-I).
      delta_abs:
        if(delta == 0,
          do: gettext("no change"),
          else: fmt_metric(key, abs(delta)) <> maybe_unit(delta_unit(key))
        ),
      arrow: if(delta == 0, do: "", else: arrow(delta)),
      tone: if(first_only?, do: :flat, else: tone),
      # What the change counts from (7-I): unlabelled, "▲ 0.1" after a drop at
      # this visit read as this visit's change.
      since:
        if(first_only?,
          do: gettext("first measurement"),
          else: gettext("since %{date}", date: MehungryWeb.DateFmt.short(first.date))
        ),
      first_only?: first_only?,
      spark: sparkline_svg(pts, tone_color(tone))
    }
  end

  @doc "Blood pressure as it is read: `128/84`."
  def bp_text(sys, dia), do: "#{fmt_num(sys)}/#{fmt_num(dia)}"

  defp signed(d) when d > 0, do: "+" <> fmt_num(d)
  defp signed(d) when d < 0, do: "−" <> fmt_num(abs(d))
  defp signed(_), do: "0"

  @doc """
  A compact trend for one metric's values in date order (the client roster):
  the latest value, the change since the first reading, and a sparkline when
  there are at least two readings. `nil` for no readings.
  """
  def trend(values, key, context \\ %{})
  def trend([], _key, _context), do: nil

  def trend(values, key, context) do
    pts = Enum.map(values, &%{value: &1})
    first = hd(values)
    last = List.last(values)
    delta = last - first
    tone = tone(key, delta, context || %{}, first)

    %{
      current: fmt_num(last) <> maybe_unit(metric_unit(key)),
      delta: if(length(values) > 1, do: fmt_num(abs(delta)) <> maybe_unit(delta_unit(key))),
      arrow: arrow(delta),
      tone: tone,
      spark: if(length(values) > 1, do: sparkline_svg(pts, tone_color(tone)))
    }
  end

  defp tone(key, delta, context, first) do
    # `d == 0` (not a literal `0` pattern): float deltas arrive as 0.0, which a
    # literal integer pattern would miss and mis-tint flat progress as :bad.
    case {good_direction(key, context, first), delta} do
      {:none, _} -> :flat
      {:steady, d} when abs(d) <= 1 -> :good
      {:steady, _} -> :bad
      {_, d} when d == 0 -> :flat
      {:down, d} when d < 0 -> :good
      {:up, d} when d > 0 -> :good
      _ -> :bad
    end
  end

  # Weight is judged by the client's goal (7-I): a gain is progress for a client
  # with iron-deficiency anaemia who is meant to gain. The intake's goal type
  # first, else toward the goal weight, else not judged at all.
  defp good_direction("weight_kg", context, first) do
    case {context[:goal_type], goal(context, "weight_kg")} do
      {"lose", _} -> :down
      {"gain", _} -> :up
      {"maintain", _} -> :steady
      {_, goal} when is_number(goal) and is_number(first) and first > goal -> :down
      {_, goal} when is_number(goal) and is_number(first) and first < goal -> :up
      _ -> :none
    end
  end

  defp good_direction(key, _context, _first), do: @good_direction[key]

  defp tone_color(:good), do: @c_basil
  defp tone_color(:bad), do: @c_bad
  defp tone_color(_), do: @c_dim

  defp arrow(d) when d < 0, do: "▼"
  defp arrow(d) when d > 0, do: "▲"
  defp arrow(_), do: "–"

  defp delta_unit("body_fat_percentage"), do: gettext("pt")
  defp delta_unit(key), do: metric_unit(key)

  # ── goal line / healthy band (grounded in the client's intake) ─────────────────

  @doc """
  A goal reference value for `key` from `context`, or `nil`. A user-set
  per-metric goal (`context.goals`, string-keyed — self-tracking periods)
  wins; `weight_kg` falls back to the intake's `ideal_weight_kg`.
  """
  def goal(context, key) do
    case get_in(context, [:goals, key]) do
      v when is_number(v) and v > 0 -> v * 1.0
      _ -> legacy_goal(context, key)
    end
  end

  # In pregnancy (9-A) the adult ideal weight is no goal: weight is meant to rise.
  defp legacy_goal(%{pregnant: true}, "weight_kg"), do: nil

  defp legacy_goal(context, "weight_kg") do
    case context[:ideal_weight_kg] do
      w when is_number(w) and w > 0 -> w * 1.0
      _ -> nil
    end
  end

  defp legacy_goal(_context, _key), do: nil

  @doc """
  A `{low, high}` healthy band for `key` from `context`, or `nil`. A child
  (`context.child`, 8-F) has no adult band: BMI is read for age instead.
  """
  def band(%{child: true}, _key), do: nil
  def band(%{pregnant: true}, _key), do: nil
  def band(_context, "bmi"), do: {18.5, 24.9}

  def band(context, "weight_kg") do
    case context[:height_m] do
      h when is_number(h) and h > 0 ->
        {Float.round(18.5 * h * h, 1), Float.round(24.9 * h * h, 1)}

      _ ->
        nil
    end
  end

  def band(context, "body_fat_percentage") do
    case context[:sex] do
      "male" -> {10.0, 20.0}
      "female" -> {18.0, 28.0}
      _ -> nil
    end
  end

  def band(_context, _key), do: nil

  @doc """
  Legend entries to show for `key`: the point `sources` present in the history
  (`:intake`/`:visit` for nutritionist-recorded data — the default — or
  `[:self]` for a self-tracking period), plus `:goal`/`:band` when present.
  """
  def legend_items(context, key, sources \\ [:intake, :visit])

  def legend_items(context, nil, sources),
    do:
      legend_items(context, "weight_kg", sources)
      |> Enum.reject(&(&1 == :goal or match?({:band, _}, &1)))

  def legend_items(context, key, sources) do
    # The healthy range is named here, with its numbers, rather than over the
    # chart where it sat on the latest point (7-I).
    band_item =
      case band(context, key) do
        {lo, hi} ->
          [{:band, "#{fmt_num(lo * 1.0)}–#{fmt_num(hi * 1.0)}#{maybe_unit(metric_unit(key))}"}]

        nil ->
          []
      end

    sources ++
      [:latest] ++
      if(key == "bp_systolic", do: [:diastolic], else: []) ++
      if(goal(context, key), do: [:goal], else: []) ++
      band_item ++
      if(key == "weight_kg" and is_map(context[:pregnancy]), do: [:iom_band], else: [])
  end

  # ── detail trend chart ─────────────────────────────────────────────────────────

  @doc """
  The focused single-metric trend chart as a raw SVG (area + line, intake/visit
  points, emphasized latest reading, healthy band + goal line where grounded).
  Returns `nil` when `metric` is nil or has fewer than 2 points.
  """
  def chart_svg(_history, nil, _context), do: nil

  def chart_svg(history, metric, context) do
    context = context || %{}
    pts = present_points(history, metric)

    if length(pts) < 2 do
      nil
    else
      second = if metric == "bp_systolic", do: present_points(history, "bp_diastolic"), else: []
      build_chart(pts, metric, context, second)
    end
  end

  defp build_chart(pts, metric, context, second) do
    plot_w = @w - @ml - @mr
    plot_h = @h - @mt - @mb
    base = @mt + plot_h

    dates = Enum.map(pts ++ second, & &1.date) |> Enum.sort(Date)
    min_d = List.first(dates)
    max_d = List.last(dates)
    span = Date.diff(max_d, min_d)

    x_of = fn d ->
      if span == 0, do: @ml + plot_w / 2, else: @ml + Date.diff(d, min_d) / span * plot_w
    end

    band = band(context, metric)
    goal = goal(context, metric)
    # The y-axis follows the readings (worklist 3-C 2): the healthy band and the
    # goal are drawn where they fall inside it and noted at the edge when they
    # fall outside, instead of stretching the axis until the trend is flat.
    {lo0, hi0} = (pts ++ second) |> Enum.map(&(&1.value * 1.0)) |> Enum.min_max()
    # The IOM gain band in pregnancy (10-C) is part of the y-range, so it is
    # drawn rather than clipped away above or below the readings.
    {lo0, hi0} = with_iom_range({lo0, hi0}, metric, context, min_d, max_d)
    # A minimum span (7-I): a 1 kg change over 82 kg no longer fills the whole
    # height (an 81.4–82.7 axis made it look like a plunge).
    {lo0, hi0} = min_span(lo0, hi0)
    pad = (hi0 - lo0) * 0.12
    lo = lo0 - pad
    hi = hi0 + pad
    y_of = fn v -> @mt + (hi - v) / (hi - lo) * plot_h end
    unit = metric_unit(metric)
    fmt = &fmt_metric(metric, &1)

    coords = Enum.map(pts, fn p -> {x_of.(p.date), y_of.(p.value * 1.0)} end)

    coords2 = Enum.map(second, fn p -> {x_of.(p.date), y_of.(p.value * 1.0)} end)
    label = if metric == "bp_systolic", do: gettext("Blood pressure"), else: metric_label(metric)

    title =
      if metric_unit(metric),
        do: "#{label} (#{metric_unit(metric)})",
        else: label

    svg =
      ~s(<svg viewBox="0 0 #{@w} #{@h}" class="mh-chart mh-axis-chart w-full h-auto block" font-family="ui-sans-serif, system-ui, sans-serif" role="img" aria-label="#{title} over time">) <>
        band_svg(band, {lo, hi}, y_of, plot_w, unit) <>
        iom_band_svg(metric, context, {min_d, max_d}, x_of, y_of, {lo, hi}) <>
        gridlines_svg(lo, hi, y_of, plot_w, fmt) <>
        goal_svg(goal, {lo, hi}, y_of, plot_w) <>
        line_svg(coords2, "4 3") <>
        points_svg(coords2, second, unit, false, fmt) <>
        line_svg(coords, nil) <>
        points_svg(coords, pts, unit, true, fmt) <>
        x_labels_svg(Enum.sort_by(pts ++ second, & &1.date, Date), x_of, base) <>
        y_title_svg(title, plot_h) <>
        "</svg>"

    raw(svg)
  end

  @doc """
  A lab marker's trend (outside review D-2) as a raw SVG: every reading a dot,
  the line through one point per date (that date's last-entered reading), the
  latest reading marked. No band, goal or good/bad colour — a lab's own
  reference range applies. `points` are `%{date:, value:}` in the order they
  were entered; `fmt` formats a value. nil unless they span 2 dates or more.
  """
  def lab_trend_svg(points, title, unit, fmt) do
    points = Enum.map(points, &Map.put(&1, :source, :lab))
    dates = points |> Enum.map(& &1.date) |> Enum.uniq()

    if length(dates) < 2 do
      nil
    else
      build_lab_chart(points, title, unit, fmt)
    end
  end

  defp build_lab_chart(points, title, unit, fmt) do
    plot_w = @w - @ml - @mr
    plot_h = @h - @mt - @mb
    base = @mt + plot_h

    sorted = Enum.sort_by(points, & &1.date, Date)
    min_d = List.first(sorted).date
    max_d = List.last(sorted).date
    span = Date.diff(max_d, min_d)
    x_of = fn d -> @ml + Date.diff(d, min_d) / span * plot_w end

    {lo0, hi0} =
      points
      |> Enum.map(&(&1.value * 1.0))
      |> Enum.min_max()
      |> then(&min_span(elem(&1, 0), elem(&1, 1)))

    pad = (hi0 - lo0) * 0.12
    lo = lo0 - pad
    hi = hi0 + pad
    y_of = fn v -> @mt + (hi - v) / (hi - lo) * plot_h end

    # The line: each date's last-entered reading.
    per_date =
      points
      |> Enum.group_by(& &1.date)
      |> Enum.map(fn {_date, readings} -> List.last(readings) end)
      |> Enum.sort_by(& &1.date, Date)

    line = Enum.map(per_date, fn p -> {x_of.(p.date), y_of.(p.value * 1.0)} end)
    coords = Enum.map(sorted, fn p -> {x_of.(p.date), y_of.(p.value * 1.0)} end)
    axis_title = if unit in [nil, ""], do: title, else: "#{title} (#{unit})"

    svg =
      ~s(<svg viewBox="0 0 #{@w} #{@h}" class="mh-chart mh-axis-chart w-full h-auto block" font-family="ui-sans-serif, system-ui, sans-serif" role="img" aria-label="#{esc(axis_title)}">) <>
        gridlines_svg(lo, hi, y_of, plot_w, fmt) <>
        line_svg(line, nil) <>
        points_svg(coords, sorted, unit, true, fmt) <>
        x_labels_svg(sorted, x_of, base) <>
        y_title_svg(axis_title, plot_h) <>
        "</svg>"

    raw(svg)
  end

  # Widen a narrow range around its middle to at least 6% of the value
  # (≈ 5 kg at 82 kg, 0.05 for a waist-to-hip ratio).
  defp min_span(lo, hi) do
    mid = (lo + hi) / 2
    need = max(abs(mid) * 0.06, 0.02)

    if hi - lo < need, do: {mid - need / 2, mid + need / 2}, else: {lo, hi}
  end

  defp band_svg(nil, _range, _y_of, _plot_w, _unit), do: ""

  defp band_svg({blo, bhi}, {lo, hi}, y_of, plot_w, unit) do
    range_text =
      gettext("healthy range %{low}–%{high}",
        low: fmt_num(blo * 1.0),
        high: fmt_num(bhi * 1.0)
      ) <> maybe_unit(unit)

    cond do
      # Wholly above or below the readings: say where it is, at that edge.
      blo > hi ->
        edge_note("▲ " <> range_text, @mt + 12, plot_w)

      bhi < lo ->
        edge_note("▼ " <> range_text, @h - @mb - 6, plot_w)

      true ->
        y1 = y_of.(min(bhi, hi))
        y2 = y_of.(max(blo, lo))

        # Drawn as a band; the legend names it (its label used to sit on the
        # latest point at the right edge).
        ~s(<rect x="#{@ml}" y="#{f(y1)}" width="#{plot_w}" height="#{f(y2 - y1)}" fill="#{@c_basil}" opacity="0.12"/>)
    end
  end

  # The IOM 2009 weight range in pregnancy (9-A): the weight before plus the
  # expected gain for each week, so the band widens and rises along the dates.
  # Drawn as a polygon through weekly points, clipped to the axis.
  # Readings on one date (10-C): the band is that week's range, across the plot.
  defp iom_band_svg("weight_kg", %{pregnancy: %{} = p}, {d, d}, _x_of, y_of, {lo, hi}) do
    case Mehungry.Professionals.Pregnancy.gain_band(p, d) do
      {blo, bhi} ->
        y1 = y_of.(min(bhi, hi))
        y2 = y_of.(max(blo, lo))

        ~s(<rect id="iom-band" x="#{@ml}" y="#{f(y1)}" width="#{@w - @ml - @mr}" height="#{f(max(y2 - y1, 0))}" fill="#{@c_basil}" opacity="0.15"/>)

      nil ->
        ""
    end
  end

  defp iom_band_svg("weight_kg", %{pregnancy: %{} = p}, {d0, d1}, x_of, y_of, {lo, hi}) do
    days = Date.diff(d1, d0)
    steps = max(div(days, 7), 1)

    points =
      for i <- 0..steps,
          d = Date.add(d0, div(days * i, steps)),
          band = Mehungry.Professionals.Pregnancy.gain_band(p, d),
          band != nil,
          do: {d, band}

    case points do
      [_, _ | _] ->
        clip = fn v -> v |> max(lo) |> min(hi) end
        top = Enum.map(points, fn {d, {_l, h}} -> "#{f(x_of.(d))},#{f(y_of.(clip.(h)))}" end)

        bottom =
          points
          |> Enum.reverse()
          |> Enum.map(fn {d, {l, _h}} -> "#{f(x_of.(d))},#{f(y_of.(clip.(l)))}" end)

        ~s(<polygon id="iom-band" points="#{Enum.join(top ++ bottom, " ")}" fill="#{@c_basil}" opacity="0.15"/>)

      _ ->
        ""
    end
  end

  defp iom_band_svg(_metric, _context, _dates, _x_of, _y_of, _range), do: ""

  defp with_iom_range({lo, hi}, "weight_kg", %{pregnancy: %{} = p}, d0, d1) do
    bands =
      [d0, d1]
      |> Enum.map(&Mehungry.Professionals.Pregnancy.gain_band(p, &1))
      |> Enum.reject(&is_nil/1)

    case bands do
      [] ->
        {lo, hi}

      _ ->
        {min(lo, bands |> Enum.map(&elem(&1, 0)) |> Enum.min()),
         max(hi, bands |> Enum.map(&elem(&1, 1)) |> Enum.max())}
    end
  end

  defp with_iom_range(range, _metric, _context, _d0, _d1), do: range

  defp edge_note(text, y, plot_w) do
    ~s(<text x="#{@ml + plot_w - 6}" y="#{f(y)}" text-anchor="end" fill="#{@c_basil}" font-size="12">) <>
      esc(text) <> "</text>"
  end

  defp esc(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  defp gridlines_svg(lo, hi, y_of, plot_w, fmt) do
    Enum.map_join(0..4, fn t ->
      v = lo + (hi - lo) * t / 4
      y = y_of.(v)

      ~s(<line x1="#{@ml}" y1="#{f(y)}" x2="#{@ml + plot_w}" y2="#{f(y)}" stroke="#{@c_grid}" stroke-width="1"/>) <>
        ~s(<text x="#{@ml - 8}" y="#{f(y + 3.5)}" text-anchor="end" fill="#{@c_dim}" font-size="12">#{esc(fmt.(v))}</text>)
    end)
  end

  defp goal_svg(nil, _range, _y_of, _plot_w), do: ""

  # A goal outside the readings' range is noted at that edge, on the left.
  defp goal_svg(goal, {lo, hi}, _y_of, _plot_w) when goal > hi or goal < lo do
    {arrow, y} = if goal > hi, do: {"▲", @mt + 12}, else: {"▼", @h - @mb - 6}
    label = gettext("goal %{value}", value: fmt_num(Float.round(goal * 1.0, 1)))

    ~s(<text x="#{@ml + 4}" y="#{f(y)}" fill="#{@c_paprika}" font-size="12" font-weight="600">) <>
      esc("#{arrow} #{label}") <> "</text>"
  end

  defp goal_svg(goal, _range, y_of, plot_w) do
    gy = y_of.(goal)

    ~s(<line x1="#{@ml}" y1="#{f(gy)}" x2="#{@ml + plot_w}" y2="#{f(gy)}" stroke="#{@c_paprika}" stroke-width="1.6" stroke-dasharray="5 4"/>) <>
      ~s(<text x="#{@ml + 4}" y="#{f(gy - 6)}" fill="#{@c_paprika}" font-size="12" font-weight="600">) <>
      gettext("goal %{value}", value: fmt_num(Float.round(goal, 1))) <> "</text>"
  end

  # A plain line through the readings (7-I: no area fill under it).
  defp line_svg([], _dash), do: ""

  defp line_svg(coords, dash) do
    line_d =
      coords
      |> Enum.with_index()
      |> Enum.map_join(" ", fn {{x, y}, i} ->
        "#{if i == 0, do: "M", else: "L"}#{f(x)} #{f(y)}"
      end)

    dash_attr = if dash, do: ~s( stroke-dasharray="#{dash}"), else: ""

    ~s(<path d="#{line_d}" fill="none" stroke="#{@c_basil}" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"#{dash_attr}/>)
  end

  # Each point carries a tooltip (<title>) on a larger invisible hit target.
  # `mark_last?` emphasises the latest reading (the legend's "latest").
  defp points_svg(coords, pts, unit, mark_last?, fmt) do
    last_i = if mark_last?, do: length(pts) - 1, else: -1

    coords
    |> Enum.zip(pts)
    |> Enum.with_index()
    |> Enum.map_join(fn {{{x, y}, p}, i} ->
      ~s(<g><title>#{esc(point_title(p, unit, fmt))}</title>) <>
        ~s(<circle cx="#{f(x)}" cy="#{f(y)}" r="11" fill="transparent"/>) <>
        point_mark(x, y, p, i == last_i) <> "</g>"
    end)
  end

  # A lab reading (D-2) has no source to name.
  defp point_title(%{source: :lab} = p, unit, fmt),
    do: "#{MehungryWeb.DateFmt.short(p.date)} · #{fmt.(p.value * 1.0)}#{maybe_unit(unit)}"

  defp point_title(p, unit, fmt) do
    "#{MehungryWeb.DateFmt.short(p.date)} · #{fmt.(p.value * 1.0)}#{maybe_unit(unit)} · #{source_label(p.source)}"
  end

  @doc "How a reading was taken, for tooltips and the table view."
  def source_label(:intake), do: gettext("intake")
  def source_label(:self), do: gettext("logged by the client")
  def source_label(_), do: gettext("visit")

  defp point_mark(x, y, p, last?) do
    cond do
      last? ->
        ~s(<circle cx="#{f(x)}" cy="#{f(y)}" r="8" fill="#{@c_paprika}" opacity="0.18"/>) <>
          ~s(<circle cx="#{f(x)}" cy="#{f(y)}" r="4.3" fill="#{@c_paprika}" stroke="#{@c_panel}" stroke-width="1.5"/>)

      p.source == :intake ->
        ~s(<circle cx="#{f(x)}" cy="#{f(y)}" r="3.6" fill="#{@c_basil}"/>)

      p.source == :self ->
        ~s(<circle cx="#{f(x)}" cy="#{f(y)}" r="3.6" fill="#{@c_paprika}" opacity="0.75"/>)

      true ->
        ~s(<circle cx="#{f(x)}" cy="#{f(y)}" r="3.6" fill="#{@c_panel}" stroke="#{@c_basil}" stroke-width="1.8"/>)
    end
  end

  # Horizontal date labels (worklist 3-C 2), thinned so two are never closer
  # than @label_gap: the first and the last always show.
  @label_gap 64

  defp x_labels_svg(pts, x_of, base) do
    y = base + 18
    pts = Enum.uniq_by(pts, & &1.date)
    xs = pts |> Enum.map(&x_of.(&1.date)) |> Enum.zip(pts)
    {last_x, last_p} = List.last(xs)

    kept =
      xs
      |> Enum.drop(-1)
      |> Enum.reduce([], fn {x, p}, acc ->
        case acc do
          [{px, _} | _] when x - px < @label_gap -> acc
          _ -> [{x, p} | acc]
        end
      end)
      |> Enum.reject(fn {x, _} -> last_x - x < @label_gap end)
      |> Enum.reverse()

    (kept ++ [{last_x, last_p}])
    |> Enum.map_join(fn {x, p} ->
      anchor =
        cond do
          x <= @ml + 1 -> "start"
          x >= @w - @mr - 1 -> "end"
          true -> "middle"
        end

      ~s|<text x="#{f(x)}" y="#{y}" text-anchor="#{anchor}" fill="#{@c_dim}" font-size="12">#{MehungryWeb.DateFmt.strftime(p.date, "%b %d")}</text>|
    end)
  end

  defp y_title_svg(title, plot_h) do
    cy = @mt + plot_h / 2

    ~s|<text x="14" y="#{f(cy)}" text-anchor="middle" fill="#{@c_dim}" font-size="12" transform="rotate(-90 14 #{f(cy)})">#{esc(title)}</text>|
  end

  # ── sparkline (card thumbnail) ─────────────────────────────────────────────────

  defp sparkline_svg(pts, color) do
    w = 120
    h = 26
    pad = 3
    vals = Enum.map(pts, &(&1.value * 1.0))
    {mn, mx} = Enum.min_max(vals)
    range = if mx - mn == 0, do: 1.0, else: mx - mn
    n = length(pts)

    coords =
      pts
      |> Enum.with_index()
      |> Enum.map(fn {p, i} ->
        x = pad + if n == 1, do: (w - 2 * pad) / 2, else: i / (n - 1) * (w - 2 * pad)
        y = h - pad - (p.value * 1.0 - mn) / range * (h - 2 * pad)
        {x, y}
      end)

    points = Enum.map_join(coords, " ", fn {x, y} -> "#{f(x)},#{f(y)}" end)
    {lx, ly} = List.last(coords)

    raw(
      ~s(<svg viewBox="0 0 #{w} #{h}" preserveAspectRatio="none" class="mh-chart block w-full mt-1.5" style="height:22px" aria-hidden="true">) <>
        ~s(<polyline points="#{points}" fill="none" stroke="#{color}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>) <>
        ~s(<circle cx="#{f(lx)}" cy="#{f(ly)}" r="2.4" fill="#{color}"/>) <>
        "</svg>"
    )
  end

  # ── shared internals ───────────────────────────────────────────────────────────

  @doc """
  The readings behind the chart as table rows (newest first): date, the
  formatted value with its unit, and how it was taken.
  """
  def table_rows(_history, nil), do: []

  def table_rows(history, key) do
    unit = metric_unit(key)

    dia =
      if key == "bp_systolic",
        do: Map.new(present_points(history, "bp_diastolic"), &{&1.date, &1.value}),
        else: %{}

    history
    |> present_points(key)
    |> Enum.reverse()
    |> Enum.map(fn p ->
      value =
        case dia[p.date] do
          # One reading, "128/84 mmHg" (7-I), not two rows.
          d when is_number(d) -> bp_text(p.value, d)
          _ -> fmt_metric(key, p.value * 1.0)
        end

      %{date: p.date, value: value <> maybe_unit(unit), source: source_label(p.source)}
    end)
  end

  @doc """
  The readings as one table of change between visits (the printable progress
  report, outside review C-9): a column per measurement with at least one
  reading, a row per date, and the total change per measurement.

      %{columns: [%{key:, label:}],
        rows: [%{date:, cells: [%{value: "82,4" | nil, delta: "▼ 1,2" | "–" | nil}]}],
        total: ["▼ 3,1" | "–" | nil]}

  An intake and a visit on one date make one row (the later entry's value
  wins). Changes and totals are worked out from these rows, so the table
  agrees with itself. Blood pressure is one column, read "128/84". No
  good/bad judgement is made.
  """
  def change_table(history, context \\ %{}) do
    keys =
      metric_keys()
      |> Enum.reject(&(&1 in @not_cards))
      |> Enum.reject(&(&1 == "bmi" and match?(%{pregnant: true}, context)))
      |> Enum.filter(fn key -> Enum.any?(history, &is_number(&1[metric_atom(key)])) end)

    days =
      history
      |> Enum.filter(& &1.date)
      |> Enum.group_by(& &1.date)
      |> Enum.sort_by(&elem(&1, 0), Date)
      |> Enum.map(fn {date, points} -> {date, merge_day(points)} end)

    {rows, _previous} =
      Enum.map_reduce(days, %{}, fn {date, day}, previous ->
        cells =
          Enum.map(keys, fn key ->
            case reading(day, key) do
              nil -> %{value: nil, delta: nil}
              now -> %{value: reading_text(key, now), delta: change_text(key, previous[key], now)}
            end
          end)

        seen = for key <- keys, now = reading(day, key), into: %{}, do: {key, now}
        {%{date: date, cells: cells}, Map.merge(previous, seen)}
      end)

    total =
      Enum.map(keys, fn key ->
        case for({_date, day} <- days, now = reading(day, key), do: now) do
          [first, _ | _] = all -> change_text(key, first, List.last(all))
          _ -> nil
        end
      end)

    %{columns: Enum.map(keys, &%{key: &1, label: column_label(&1)}), rows: rows, total: total}
  end

  # One date's readings: per measurement, the last one entered that day.
  defp merge_day(points) do
    Enum.reduce(points, %{}, fn point, acc ->
      Enum.reduce(metric_keys(), acc, fn key, acc ->
        case point[metric_atom(key)] do
          v when is_number(v) -> Map.put(acc, key, v)
          _ -> acc
        end
      end)
    end)
  end

  # Blood pressure is read as a pair; the diastolic may be missing.
  defp reading(day, "bp_systolic"),
    do: day["bp_systolic"] && {day["bp_systolic"], day["bp_diastolic"]}

  defp reading(day, key), do: day[key]

  defp reading_text(_key, {sys, dia}) when is_number(dia), do: bp_text(sys, dia)
  defp reading_text(key, {sys, _dia}), do: fmt_metric(key, sys)
  defp reading_text(key, value), do: fmt_metric(key, value)

  defp change_text(_key, nil, _now), do: nil

  defp change_text(_key, {sys0, dia0}, {sys, dia}) when is_number(dia0) and is_number(dia),
    do: signed(sys - sys0) <> "/" <> signed(dia - dia0)

  defp change_text(key, {sys0, _}, {sys, _}), do: change_text(key, sys0, sys)

  defp change_text(key, before, now) do
    # Rounded first: 82.4 − 82.4 can leave a float crumb that is no change.
    delta = Float.round((now - before) * 1.0, 2)
    if delta == 0, do: "–", else: arrow(delta) <> " " <> fmt_metric(key, abs(delta))
  end

  defp column_label("bp_systolic"), do: gettext("Blood pressure") <> " (mmHg)"

  defp column_label(key) do
    case metric_unit(key) do
      nil -> metric_label(key)
      unit -> "#{metric_label(key)} (#{unit})"
    end
  end

  defp present_points(history, key) do
    atom = metric_atom(key)

    history
    |> Enum.filter(&(&1[atom] && &1.date))
    |> Enum.map(&%{date: &1.date, value: &1[atom], source: Map.get(&1, :source, :visit)})
    |> Enum.sort_by(& &1.date, Date)
  end

  defp maybe_unit(nil), do: ""
  defp maybe_unit(""), do: ""
  defp maybe_unit(u), do: " " <> u

  @doc """
  Format a reading the way the KPI cards do (1 dp, trailing `.0` dropped) —
  public so companion surfaces (e.g. the client-file summary strip) display
  numbers consistently with the dashboard.
  """
  def fmt_num(v) when is_integer(v), do: MehungryWeb.NumFmt.num(v)

  def fmt_num(v) when is_float(v) do
    r = Float.round(v, 1)

    if r == Float.round(r, 0),
      do: MehungryWeb.NumFmt.num(trunc(r)),
      else: MehungryWeb.NumFmt.num(:erlang.float_to_binary(r, decimals: 1))
  end

  @doc """
  A reading of `key` as the dashboard shows it: the waist-to-hip ratio to two
  decimals (7-I: 0.85 is the female cut-off, and 1 dp showed it as 0.8),
  everything else as `fmt_num/1`.
  """
  def fmt_metric("waist_hip_ratio", v) when is_number(v),
    do: MehungryWeb.NumFmt.num(:erlang.float_to_binary(v * 1.0, decimals: 2))

  def fmt_metric(_key, v), do: fmt_num(v)

  # Format a number as a 1-decimal SVG coordinate string.
  defp f(n), do: :erlang.float_to_binary(n * 1.0, decimals: 1)

  # ── dashboard component ────────────────────────────────────────────────────────

  @doc """
  The progress dashboard: a KPI-card grid (each card drives the detail chart via a
  `select_metric` event the host LiveView handles) above the focused trend chart
  for `selected`. Assumes `cards` is non-empty — the caller shows its own
  "not enough data" copy otherwise.
  """
  attr(:cards, :list, required: true)
  attr(:selected, :string, default: nil)
  attr(:chart, :any, default: nil)
  attr(:legend, :list, default: [])
  attr(:table, :list, default: [], doc: "rows from table_rows/2 for the table view")
  attr(:id, :string, default: "progress")

  def progress_dashboard(assigns) do
    assigns =
      assigns
      |> assign(:selected_card, Enum.find(assigns.cards, &(&1.key == assigns.selected)))
      |> assign(
        :band_text,
        Enum.find_value(assigns.legend, fn
          {:band, text} -> text
          _ -> nil
        end)
      )

    ~H"""
    <div class="grid grid-cols-2 sm:grid-cols-4 gap-2.5 mb-5">
      <button
        :for={c <- @cards}
        type="button"
        phx-click="select_metric"
        phx-value-metric={c.key}
        aria-pressed={to_string(c.key == @selected)}
        class={[
          "text-left rounded-xl p-3 border transition flex flex-col gap-0.5",
          if(c.key == @selected,
            do: "bg-ink-panel border-parchment ring-1 ring-parchment",
            else: "bg-ink-panel2 border-ink-panel2 hover:border-line"
          )
        ]}
      >
        <span class={[
          "text-xs uppercase tracking-wide font-semibold",
          if(c.key == @selected, do: "text-parchment", else: "text-parchment-dim")
        ]}>
          {c.label}
        </span>
        <span class="text-xl font-semibold text-basil leading-tight tabular-nums">
          {c.current}<span :if={c.unit != ""} class="text-xs text-parchment-dim ml-0.5 font-normal">{c.unit}</span>
        </span>
        <span :if={!c.first_only?} class={["text-xs font-semibold tabular-nums", tone_text(c.tone)]}>
          {c.arrow} {c.delta_abs}
        </span>
        <span class="text-xs text-parchment-dim">{c.since}</span>
        {c.spark}
      </button>
    </div>

    <%!-- The selected card already shows the value and change; the chart
         just names the metric (worklist 3-C 2: each number shown once). --%>
    <h3 :if={@selected_card} class="text-sm font-semibold text-parchment mb-1">
      {@selected_card.label}
    </h3>

    <div class="w-full">{@chart}</div>

    <div class="flex gap-4 flex-wrap mt-2 text-xs text-parchment-dim">
      <span :if={:intake in @legend} class="inline-flex items-center gap-1.5">
        <span class="w-2.5 h-2.5 rounded-full" style="background:rgb(var(--c-basil))"></span>{gettext(
          "intake"
        )}
      </span>
      <span :if={:visit in @legend} class="inline-flex items-center gap-1.5">
        <span
          class="w-2.5 h-2.5 rounded-full"
          style="background:rgb(var(--c-ink-panel));border:1.5px solid rgb(var(--c-basil))"
        ></span>{gettext("visit")}
      </span>
      <span :if={:self in @legend} class="inline-flex items-center gap-1.5">
        <span class="w-2.5 h-2.5 rounded-full" style="background:rgb(var(--c-paprika));opacity:0.85"></span>{gettext(
          "logged by you"
        )}
      </span>
      <span :if={:latest in @legend} class="inline-flex items-center gap-1.5">
        <span class="w-2.5 h-2.5 rounded-full" style="background:rgb(var(--c-paprika))"></span>{gettext(
          "latest"
        )}
      </span>
      <span :if={:diastolic in @legend} class="inline-flex items-center gap-1.5">
        <span class="inline-block w-4" style="border-top:2px dashed rgb(var(--c-basil))"></span>{gettext(
          "diastolic"
        )}
      </span>
      <span :if={:goal in @legend} class="inline-flex items-center gap-1.5">
        <span class="inline-block w-4" style="border-top:2px dashed rgb(var(--c-paprika))"></span>{gettext(
          "goal"
        )}
      </span>
      <span :if={:iom_band in @legend} class="inline-flex items-center gap-1.5">
        <span class="inline-block w-3.5 h-2.5 rounded-sm" style="background:rgba(69,196,174,0.18)"></span>{gettext(
          "IOM 2009 gain range for the week"
        )}
      </span>
      <span :if={@band_text} class="inline-flex items-center gap-1.5">
        <span class="inline-block w-3.5 h-2.5 rounded-sm" style="background:rgba(69,196,174,0.18)"></span>{gettext(
          "healthy range %{range}",
          range: @band_text
        )}
      </span>
    </div>

    <details :if={@table != []} id={"#{@id}-table"} class="mt-3 group">
      <summary class="cursor-pointer select-none list-none text-sm text-paprika hover:underline w-fit">
        <span class="group-open:hidden">{gettext("Show as table")}</span>
        <span class="hidden group-open:inline">{gettext("Hide table")}</span>
      </summary>
      <table class="mt-2 w-full text-sm">
        <caption class="sr-only">{@selected_card && @selected_card.label}</caption>
        <thead class="bg-ink-panel2 text-left text-xs font-semibold text-parchment-dim">
          <tr>
            <th scope="col" class="px-3 py-2">{gettext("Date")}</th>
            <th scope="col" class="px-3 py-2 text-right">{gettext("Value")}</th>
            <th scope="col" class="px-3 py-2">{gettext("From")}</th>
          </tr>
        </thead>
        <tbody class="divide-y divide-line">
          <tr :for={row <- @table}>
            <td class="px-3 py-2 text-parchment tabular-nums">
              {MehungryWeb.DateFmt.short(row.date)}
            </td>
            <td class="px-3 py-2 text-right text-basil font-semibold tabular-nums">{row.value}</td>
            <td class="px-3 py-2 text-parchment-dim">{row.source}</td>
          </tr>
        </tbody>
      </table>
    </details>
    """
  end

  defp tone_text(:good), do: "text-status-ok"
  defp tone_text(:bad), do: "text-status-crit"
  defp tone_text(_), do: "text-parchment-dim"

  # ── progress-photo strip (pinned under the trend chart's date axis) ────────────

  @doc """
  A row of progress-photo thumbnails rendered directly **below the trend
  chart**, each pinned horizontally to its entry's date using the same
  x-fraction math as the chart itself (so a photo sits under its data point).
  Thumbnails emit `open_photo` (with `url`/`date`) for the host's lightbox.
  Renders nothing without markers.
  """
  attr(:markers, :list, required: true)
  attr(:min_date, :any, required: true)
  attr(:max_date, :any, required: true)

  def photo_strip(assigns) do
    ~H"""
    <div :if={@markers != []} class="relative h-16 mt-1" aria-label={gettext("progress photos")}>
      <button
        :for={m <- @markers}
        type="button"
        phx-click="open_photo"
        phx-value-id={m.photo_id}
        phx-value-date={Date.to_iso8601(m.date)}
        class="absolute top-0 -translate-x-1/2 flex flex-col items-center group focus:outline-none"
        style={"left: #{marker_left_pct(m.date, @min_date, @max_date)}%"}
        title={MehungryWeb.DateFmt.strftime(m.date, "%b %d")}
      >
        <span class="block w-px h-2" style="background:rgb(var(--c-parchment-dim))"></span>
        <img
          src={m.url}
          alt={
            gettext("progress photo, %{date}", date: MehungryWeb.DateFmt.strftime(m.date, "%b %d"))
          }
          loading="lazy"
          class="w-11 h-11 object-cover rounded-lg border border-ink-panel2 group-hover:border-paprika group-focus:border-paprika transition"
        />
      </button>
    </div>
    """
  end

  # Mirror the chart's x_of/1: position within the plot area (left margin @ml,
  # right margin @mr of the @w-wide viewBox), as a percentage of full width —
  # the SVG scales to 100% width, so percentages line up with the date axis.
  defp marker_left_pct(date, min_date, max_date) do
    span = Date.diff(max_date, min_date)
    frac = if span == 0, do: 0.5, else: Date.diff(date, min_date) / span
    Float.round((@ml + frac * (@w - @ml - @mr)) / @w * 100, 2)
  end

  # ── before → now photo comparison ──────────────────────────────────────────────

  @doc """
  The before→now comparison: the period's earliest and latest photo-carrying
  diary entries side by side, with the measurement deltas between them.
  `comparison` is `Mehungry.Progress.comparison/1`'s `%{before:, now:}` (or
  `nil` — renders nothing).
  """
  attr(:comparison, :any, default: nil)

  def before_now(assigns) do
    ~H"""
    <div :if={@comparison} class="mb-5">
      <div class="grid grid-cols-2 gap-3">
        <figure :for={
          {label, side} <- [
            {gettext("Before"), @comparison.before},
            {gettext("Now"), @comparison.now}
          ]
        }>
          <button
            type="button"
            phx-click="open_photo"
            phx-value-url={side.url}
            phx-value-date={Date.to_iso8601(side.date)}
            class="block w-full focus:outline-none focus:ring-2 focus:ring-paprika rounded-xl"
          >
            <img
              src={side.url}
              alt={"#{label} — #{MehungryWeb.DateFmt.strftime(side.date, "%b %d, %Y")}"}
              loading="lazy"
              class="w-full aspect-[3/4] object-cover rounded-xl border border-ink-panel2"
            />
          </button>
          <figcaption class="mt-1 text-xs text-parchment-dim flex items-baseline justify-between">
            <span class="font-semibold uppercase tracking-wide">{label}</span>
            <span class="tabular-nums">{MehungryWeb.DateFmt.strftime(side.date, "%b %d, %Y")}</span>
          </figcaption>
        </figure>
      </div>
      <div
        :if={comparison_deltas(@comparison) != []}
        class="flex gap-x-4 gap-y-1 flex-wrap mt-2 text-sm"
      >
        <span :for={d <- comparison_deltas(@comparison)} class="inline-flex items-baseline gap-1.5">
          <span class="text-parchment-dim text-xs">{d.label}</span>
          <span class={["font-semibold tabular-nums", tone_text(d.tone)]}>{d.arrow} {d.delta_abs}</span>
        </span>
      </div>
    </div>
    """
  end

  # Per-metric deltas between the two compared entries (only metrics present on
  # both sides), reusing the KPI cards' tone/arrow/format rules.
  defp comparison_deltas(%{before: %{entry: before_e}, now: %{entry: now_e}}) do
    Enum.flat_map(metric_keys(), fn key ->
      atom = metric_atom(key)
      b = Map.get(before_e, atom)
      n = Map.get(now_e, atom)

      if is_number(b) and is_number(n) do
        delta = n - b

        [
          %{
            label: metric_label(key),
            delta_abs: fmt_num(abs(delta)) <> maybe_unit(delta_unit(key)),
            arrow: arrow(delta),
            tone: tone(key, delta, %{}, b)
          }
        ]
      else
        []
      end
    end)
  end

  defp comparison_deltas(_), do: []
end
