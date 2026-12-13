defmodule MehungryWeb.NutritionistLive.ClinicalNumbersTest do
  @moduledoc """
  Worklist 7-I: the visit form and the clinical numbers — an implausible weight
  states the range and its live change is a warning, Save stays in reach, the
  waist-to-hip ratio keeps two decimals, the progress deltas say what they
  count from, blood pressure reads as one "128/84 mmHg", free text on the
  printout keeps its full stop, and the chart is a plain line with a minimum
  span and the healthy range named in the legend.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{ConsultationNote, TutorClientAssignment}
  alias MehungryWeb.{MeasurementChart, NumFmt, VisitMeasurements}

  setup %{conn: conn} do
    nutritionist = user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client.id,
        full_name: "Numbers Client"
      })

    %{conn: log_in_user(conn, nutritionist), client: client, record: record}
  end

  test "an implausible weight states the range, and its live change is a warning",
       %{conn: conn, client: client, record: record} do
    changeset =
      ConsultationNote.create_changeset(%ConsultationNote{}, %{professional_client_id: 1, weight_kg: 900})

    assert {"outside the plausible range (2–400 kg)", _} = changeset.errors[:weight_kg]

    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        visit_date: Date.add(Date.utc_today(), -14),
        weight_kg: 80.9
      })

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
    view |> element("button", "New visit") |> render_click()

    # Save sits in a sticky bar at the foot of the long form.
    assert has_element?(view, "#visit-form-actions.sticky")

    view
    |> form("#new-visit-form", consultation_note: %{weight_kg: "900"})
    |> render_change()

    assert has_element?(view, "#new-visit-form [data-implausible]", "819")

    view
    |> form("#new-visit-form", consultation_note: %{weight_kg: "80"})
    |> render_change()

    refute has_element?(view, "#new-visit-form [data-implausible]")
  end

  test "blood pressure is one reading and the ratio keeps two decimals" do
    readings =
      VisitMeasurements.readings(%{
        bp_systolic: 128,
        bp_diastolic: 84,
        waist_cm: 85.0,
        glutes_cm: 100.0
      })

    assert {"Blood pressure", "128/84", "mmHg"} in readings
    refute Enum.any?(readings, fn {label, _, _} -> label =~ "diastolic" end)
    assert {"Waist-to-hip ratio", "0.85", ""} in readings

    history = [
      %{
        date: ~D[2026-01-01],
        source: :visit,
        bp_systolic: 132,
        bp_diastolic: 86,
        waist_hip_ratio: 0.88
      },
      %{
        date: ~D[2026-02-01],
        source: :visit,
        bp_systolic: 128,
        bp_diastolic: 84,
        waist_hip_ratio: 0.85
      }
    ]

    cards = MeasurementChart.cards(history)
    refute Enum.any?(cards, &(&1.key == "bp_diastolic"))

    assert %{label: "Blood pressure", current: "128/84"} =
             Enum.find(cards, &(&1.key == "bp_systolic"))

    assert %{current: "0.85"} = Enum.find(cards, &(&1.key == "waist_hip_ratio"))

    assert [%{value: "128/84 mmHg"} | _] = MeasurementChart.table_rows(history, "bp_systolic")
  end

  test "deltas say what they count from; a single date is the first measurement" do
    two = [
      %{date: ~D[2026-01-05], source: :intake, weight_kg: 82.0},
      %{date: ~D[2026-02-01], source: :visit, weight_kg: 82.1}
    ]

    assert [%{since: since, first_only?: false}] = MeasurementChart.cards(two)
    assert since =~ "since"
    assert since =~ "2026"

    same_day = [
      %{date: ~D[2026-01-05], source: :intake, weight_kg: 82.0},
      %{date: ~D[2026-01-05], source: :visit, weight_kg: 82.0}
    ]

    assert [%{since: "first measurement", first_only?: true}] = MeasurementChart.cards(same_day)
  end

  test "the chart is a plain line with a minimum span; the band is named in the legend" do
    history = [
      %{date: ~D[2026-01-01], source: :intake, weight_kg: 82.4},
      %{date: ~D[2026-02-01], source: :visit, weight_kg: 81.7},
      %{date: ~D[2026-03-01], source: :visit, weight_kg: 81.4}
    ]

    svg =
      history
      |> MeasurementChart.chart_svg("weight_kg", %{height_m: 1.70})
      |> Phoenix.HTML.safe_to_string()

    refute svg =~ "mc-area"
    # A 1 kg change spans ~5 kg of axis, not 81.4–82.7.
    labels =
      Regex.scan(~r/text-anchor="end" fill="#A9A08C" font-size="12">([\d.]+)</, svg)
      |> Enum.map(fn [_, v] -> v |> Float.parse() |> elem(0) end)

    assert Enum.max(labels) - Enum.min(labels) >= 4.5

    legend = MeasurementChart.legend_items(%{height_m: 1.70}, "weight_kg")
    assert :latest in legend
    assert {:band, "53.5–72 kg"} in legend
  end

  test "free text keeps its full stop in Greek; numbers take the comma" do
    assert NumFmt.num("(1–3 days/wk.)", "el") == "(1–3 days/wk.)"
    assert NumFmt.num("77.3", "el") == "77,3"
  end
end
