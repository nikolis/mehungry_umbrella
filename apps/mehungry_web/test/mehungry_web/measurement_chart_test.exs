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

      assert [%{key: "weight_kg", tone: :flat, arrow: "–"}] = MeasurementChart.cards(history)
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

      assert [%{tone: :good, arrow: "▼"}] = MeasurementChart.cards(down)
      assert [%{tone: :bad, arrow: "▲"}] = MeasurementChart.cards(up)
    end

    test "BMR is never judged — tone stays :flat either way" do
      history = [
        %{date: ~D[2026-01-01], source: :visit, bmr_kcal: 1400},
        %{date: ~D[2026-02-01], source: :visit, bmr_kcal: 1500}
      ]

      assert [%{key: "bmr_kcal", tone: :flat, arrow: "▲"}] = MeasurementChart.cards(history)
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
        Regex.scan(~r/text-anchor="end" fill="#A9A08C" font-size="11">([\d.,]+)</, out)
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
end
