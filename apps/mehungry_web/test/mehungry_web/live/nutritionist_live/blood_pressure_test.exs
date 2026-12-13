defmodule MehungryWeb.NutritionistLive.BloodPressureTest do
  @moduledoc """
  Worklist 6-H: blood pressure is recorded on a visit, checked like the other
  measurements, and charted in the progress trend.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{ConsultationNote, TutorClientAssignment}

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    %{conn: log_in_user(conn, pro), client: client, record: record}
  end

  test "plausible values are kept; the two the wrong way round are refused", ctx do
    ok =
      ConsultationNote.create_changeset(%ConsultationNote{}, %{
        professional_client_id: ctx.record.id,
        bp_systolic: 128,
        bp_diastolic: 82
      })

    assert ok.valid?

    swapped =
      ConsultationNote.create_changeset(%ConsultationNote{}, %{
        professional_client_id: ctx.record.id,
        bp_systolic: 80,
        bp_diastolic: 120
      })

    refute swapped.valid?
    assert swapped.errors[:bp_diastolic]

    silly =
      ConsultationNote.create_changeset(%ConsultationNote{}, %{
        professional_client_id: ctx.record.id,
        bp_systolic: 1280
      })

    refute silly.valid?
  end

  test "the visit form records it and the progress trend charts it", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}")
    view |> element("#latest-visit button", "New visit") |> render_click()

    assert has_element?(view, ~s(input[name="consultation_note[bp_systolic]"]))
    assert has_element?(view, ~s(input[name="consultation_note[bp_diastolic]"]))

    for {d, sys, dia} <- [{~D[2026-11-01], 142, 92}, {~D[2026-11-20], 131, 85}] do
      {:ok, _} =
        Professionals.create_consultation_note(%{
          professional_client_id: ctx.record.id,
          visit_date: d,
          bp_systolic: sys,
          bp_diastolic: dia
        })
    end

    history = Professionals.measurement_history(ctx.record.id)
    assert Enum.map(history, & &1.bp_systolic) == [142, 131]
    assert "bp_systolic" in MehungryWeb.MeasurementChart.available_metrics(history)

    assert MehungryWeb.MeasurementChart.metric_label("bp_diastolic") ==
             "Blood pressure (diastolic)"

    # The visit card shows it beside the weight, and every reading when open.
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}")
    assert has_element?(view, "#latest-visit", "131/85 mmHg")
    assert has_element?(view, "#latest-visit", "Measurements")
  end
end
