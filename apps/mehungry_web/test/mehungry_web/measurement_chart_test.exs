defmodule MehungryWeb.MeasurementChartTest do
  @moduledoc """
  Unit tests for the KPI-card math of the shared progress dashboard
  (`MehungryWeb.MeasurementChart`). Pure functions — no DB.
  """
  use ExUnit.Case, async: true

  alias MehungryWeb.MeasurementChart

  describe "cards/1 delta tone" do
    test "an unchanged float metric reads as :flat, not :bad" do
      # Float deltas arrive as 0.0 — a literal integer `0` pattern would miss
      # them and tint flat progress red (regression test).
      history = [
        %{date: ~D[2026-01-01], source: :visit, weight_kg: 80.0},
        %{date: ~D[2026-02-01], source: :visit, weight_kg: 80.0}
      ]

      assert [%{key: "weight_kg", tone: :flat, arrow: "", delta_abs: "no change"}] =
               MeasurementChart.cards(history)
    end

    test "a drop in weight reads as :good, a rise as :bad" do
      down = [
        %{date: ~D[2026-01-01], source: :visit, weight_kg: 82.0},
        %{date: ~D[2026-02-01], source: :visit, weight_kg: 80.5}
      ]

      up = [
        %{date: ~D[2026-01-01], source: :visit, weight_kg: 80.5},
        %{date: ~D[2026-02-01], source: :visit, weight_kg: 82.0}
      ]

      lose = %{goal_type: "lose"}
      assert [%{tone: :good, arrow: "▼"}] = MeasurementChart.cards(down, lose)
      assert [%{tone: :bad, arrow: "▲"}] = MeasurementChart.cards(up, lose)
    end

    test "weight is coloured by the client's goal, not the direction (7-I)" do
      up = [
        %{date: ~D[2026-01-01], source: :visit, weight_kg: 52.0},
        %{date: ~D[2026-02-01], source: :visit, weight_kg: 52.7}
      ]

      assert [%{tone: :good}] = MeasurementChart.cards(up, %{goal_type: "gain"})
      assert [%{tone: :good}] = MeasurementChart.cards(up, %{goal_type: "maintain"})
      # No goal recorded: shown, not judged.
      assert [%{tone: :flat, arrow: "▲"}] = MeasurementChart.cards(up)
      # Toward the goal weight when there is no goal type.
      assert [%{tone: :good}] = MeasurementChart.cards(up, %{ideal_weight_kg: 58})

      assert %{tone: :good} =
               MeasurementChart.trend([52.0, 52.7], "weight_kg", %{goal_type: "gain"})
    end

    test "BMR is not a card (it is on the Energy card)" do
      history = [
        %{date: ~D[2026-01-01], source: :visit, bmr_kcal: 1400},
        %{date: ~D[2026-02-01], source: :visit, bmr_kcal: 1500}
      ]

      assert MeasurementChart.cards(history) == []
    end
  end

  describe "chart_svg/3 (worklist 3-C 2)" do
    defp svg(history, metric),
      do: history |> MeasurementChart.chart_svg(metric, %{}) |> Phoenix.HTML.safe_to_string()

    @bmi [
      %{date: ~D[2026-01-01], source: :intake, bmi: 31.0},
      %{date: ~D[2026-02-01], source: :visit, bmi: 30.2},
      %{date: ~D[2026-03-01], source: :visit, bmi: 29.4}
    ]

    test "the y-axis follows the readings; a band outside them is noted at the edge" do
      out = svg(@bmi, "bmi")

      # Gridline labels stay near the readings (29–31), never down at 18.5.
      labels =
        Regex.scan(~r/text-anchor="end" fill="#A9A08C" font-size="12">([\d.,]+)</, out)
        |> Enum.map(fn [_, v] -> v |> String.replace(",", ".") |> String.to_float() end)

      assert Enum.min(labels) > 28
      assert out =~ "▼ healthy range 18.5–24.9"
      refute out =~ ~s(opacity="0.1"/>)
    end

    test "every point has a tooltip; date labels are horizontal" do
      out = svg(@bmi, "bmi")
      assert length(Regex.scan(~r/<title>/, out)) == 3
      assert out =~ "intake"
      refute out =~ "rotate(-32"
    end

    test "table_rows/2 lists the readings newest first, with how each was taken" do
      assert [%{source: "visit"} = first, _, %{source: "intake"}] =
               MeasurementChart.table_rows(@bmi, "bmi")

      assert first.date == ~D[2026-03-01]
      assert first.value =~ "29"
    end
  end

  describe "change_table/2 (progress report, C-9)" do
    test "an intake and a visit on one day are one row; changes come from the rows" do
      history = [
        %{date: ~D[2026-01-10], source: :intake, weight_kg: 84.0},
        %{date: ~D[2026-01-10], source: :visit, weight_kg: 83.6, waist_cm: 92.0},
        %{date: ~D[2026-02-05], source: :visit, weight_kg: 82.4},
        %{date: ~D[2026-03-05], source: :visit, weight_kg: 82.4, waist_cm: 90.5}
      ]

      table = MeasurementChart.change_table(history)

      assert Enum.map(table.columns, & &1.key) == ["weight_kg", "waist_cm"]
      assert Enum.map(table.columns, & &1.label) == ["Weight (kg)", "Waist (cm)"]

      assert [
               %{date: ~D[2026-01-10], cells: [first_weight, first_waist]},
               %{date: ~D[2026-02-05], cells: [second_weight, no_waist]},
               %{date: ~D[2026-03-05], cells: [third_weight, third_waist]}
             ] = table.rows

      # The visit's value wins the day; a first reading has no change.
      assert first_weight == %{value: "83.6", delta: nil}
      assert first_waist == %{value: "92", delta: nil}
      assert second_weight == %{value: "82.4", delta: "▼ 1.2"}
      assert no_waist == %{value: nil, delta: nil}
      assert third_weight == %{value: "82.4", delta: "–"}
      # Against the previous reading of that measurement, two rows back.
      assert third_waist == %{value: "90.5", delta: "▼ 1.5"}

      assert table.total == ["▼ 1.2", "▼ 1.5"]
    end

    test "a measurement taken once shows its value and no change" do
      history = [
        %{date: ~D[2026-01-10], source: :visit, weight_kg: 84.0, arm_cm: 31.0},
        %{date: ~D[2026-02-05], source: :visit, weight_kg: 85.0}
      ]

      table = MeasurementChart.change_table(history)

      assert Enum.map(table.columns, & &1.key) == ["weight_kg", "arm_cm"]

      assert [%{cells: [_, %{value: "31", delta: nil}]}, %{cells: [_, %{value: nil}]}] =
               table.rows

      assert table.total == ["▲ 1", nil]
    end

    test "blood pressure is one column, read as a pair" do
      history = [
        %{date: ~D[2026-01-10], source: :visit, bp_systolic: 132, bp_diastolic: 86},
        %{date: ~D[2026-02-05], source: :visit, bp_systolic: 128, bp_diastolic: 84},
        %{date: ~D[2026-03-05], source: :visit, bp_systolic: 130}
      ]

      table = MeasurementChart.change_table(history)

      assert [%{key: "bp_systolic", label: "Blood pressure (mmHg)"}] = table.columns

      assert Enum.map(table.rows, &hd(&1.cells)) == [
               %{value: "132/86", delta: nil},
               %{value: "128/84", delta: "−4/−2"},
               %{value: "130", delta: "▲ 2"}
             ]

      assert table.total == ["▼ 2"]
    end

    test "the waist-to-hip ratio keeps two decimals; BMR is no column" do
      history = [
        %{date: ~D[2026-01-10], source: :visit, waist_hip_ratio: 0.91, bmr_kcal: 1500},
        %{date: ~D[2026-02-05], source: :visit, waist_hip_ratio: 0.88, bmr_kcal: 1480}
      ]

      table = MeasurementChart.change_table(history)

      assert [%{key: "waist_hip_ratio", label: "Waist-to-hip ratio"}] = table.columns
      assert List.last(table.rows).cells == [%{value: "0.88", delta: "▼ 0.03"}]
    end

    test "BMI is left out in pregnancy" do
      history = [
        %{date: ~D[2026-01-10], source: :visit, weight_kg: 66.0, bmi: 24.2},
        %{date: ~D[2026-02-05], source: :visit, weight_kg: 68.0, bmi: 25.0}
      ]

      assert ["weight_kg", "bmi"] ==
               history
               |> MeasurementChart.change_table()
               |> Map.fetch!(:columns)
               |> Enum.map(& &1.key)

      assert ["weight_kg"] ==
               history
               |> MeasurementChart.change_table(%{pregnant: true})
               |> Map.fetch!(:columns)
               |> Enum.map(& &1.key)
    end

    test "no readings: an empty table" do
      assert MeasurementChart.change_table([]) == %{columns: [], rows: [], total: []}
    end
  end

  describe "lab_trend_svg/4 (D-2)" do
    defp lab_svg(points, key \\ "tsh") do
      MeasurementChart.lab_trend_svg(
        points,
        MehungryWeb.LabLabels.marker_label(key),
        MehungryWeb.LabLabels.unit(key),
        &MehungryWeb.LabLabels.value_text(key, &1)
      )
    end

    test "nil below two dates" do
      assert lab_svg([]) == nil
      assert lab_svg([%{date: ~D[2026-01-01], value: 2.0}]) == nil

      assert lab_svg([%{date: ~D[2026-01-01], value: 2.0}, %{date: ~D[2026-01-01], value: 2.5}]) ==
               nil
    end

    test "every reading a dot, keeping its decimals; no band, goal or red" do
      html =
        [
          %{date: ~D[2026-01-01], value: 2.35},
          %{date: ~D[2026-01-01], value: 2.5},
          %{date: ~D[2026-03-01], value: 3.1}
        ]
        |> lab_svg()
        |> Phoenix.HTML.safe_to_string()

      assert html =~ ~s(class="mh-chart mh-axis-chart)
      assert html =~ "2.35 µIU/mL"
      assert length(Regex.scan(~r/<title>/, html)) == 3
      # One line through one point per date.
      assert [[d]] = Regex.scan(~r/<path d="([^"]+)"/, html, capture: :all_but_first)
      assert length(String.split(d, "L")) == 2
      refute html =~ "#EF4444"
      refute html =~ "healthy range"
      refute html =~ "goal"
      refute html =~ "visit"
      assert html =~ "TSH (µIU/mL)"
    end
  end
end
