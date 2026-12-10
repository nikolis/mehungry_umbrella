defmodule MehungryWeb.NutritionistLive.ClinicalFileTest do
  @moduledoc """
  Conditions and measurements that look clinical (worklist P2-06): conditions on
  every tab with their ICD-10 code, no diets in the picker, the standard
  measurement sites with the change since the last visit and the waist-to-hip
  ratio, and email/phone inputs.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Health.Condition
  alias Mehungry.Professionals.TutorClientAssignment
  alias MehungryWeb.VisitMeasurements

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
        full_name: "Clinical Client"
      })

    %{conn: log_in_user(conn, nutritionist), client: client, record: record}
  end

  test "conditions show in the header on every tab, with ICD-10; diets stay out of the picker",
       %{conn: conn, client: client, record: record} do
    ibs =
      Repo.insert!(%Condition{
        name: "Irritable Bowel Syndrome",
        category: "Digestive",
        icd10_code: "K58"
      })

    Repo.insert!(%Condition{name: "Mediterranean Diet", category: "dietary_pattern"})
    Repo.insert!(%Condition{name: "Gout", category: "Musculoskeletal", icd10_code: "M10"})
    {:ok, _} = Professionals.add_client_condition(record.id, ibs.id)

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
    assert has_element?(view, "#client-header-conditions", "Irritable Bowel Syndrome")
    assert has_element?(view, "#client-header-conditions", "K58")

    html = render_patch(view, ~p"/nutritionist/clients/#{client.id}?tab=record")
    assert html =~ "Gout (M10)"
    refute html =~ "Mediterranean Diet"
    # Gout is a common condition: offered before anything is typed (5-F).
    assert has_element?(view, "#condition-matches", "Gout (M10)")

    # Food poisoning is not a client's diagnosis, so the search never offers it.
    Repo.insert!(%Condition{name: "Botulism", category: "Foodborne Illness"})
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}?tab=record")
    view |> form("#condition-picker form", %{q: "botul"}) |> render_change()
    refute has_element?(view, "#condition-matches", "Botulism")
    assert has_element?(view, "#condition-picker", "No condition matches")
  end

  test "the visit form has the standard sites, the change since last visit and the ratio",
       %{conn: conn, client: client, record: record} do
    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        visit_date: Date.add(Date.utc_today(), -14),
        weight_kg: 80.0
      })

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
    view |> element("button", "New visit") |> render_click()

    html = render(view)

    for label <- ["Hip", "Mid-upper arm", "Thigh", "Calf", "Waist-to-hip ratio"],
        do: assert(html =~ label)

    refute html =~ "Hands"
    refute html =~ "Feet"

    html =
      view
      |> form("#new-visit-form",
        consultation_note: %{weight_kg: "78,5", waist_cm: "80", glutes_cm: "100"}
      )
      |> render_change()

    assert html =~ "▼ 1.5 kg since last visit"
    assert has_element?(view, "#waist-hip-ratio", "0.8")
  end

  test "readings include the computed ratio and old hands/feet values only when present" do
    readings =
      VisitMeasurements.readings(%{
        waist_cm: 88.0,
        glutes_cm: 100.0,
        hands_cm: nil,
        weight_kg: 70.0
      })

    assert {"Waist-to-hip ratio", "0.88", ""} in readings
    refute Enum.any?(readings, fn {label, _, _} -> label == "Hands" end)

    assert {:hands_cm, "cm"} in VisitMeasurements.inputs(%{hands_cm: 19.0, feet_cm: nil})
    refute {:feet_cm, "cm"} in VisitMeasurements.inputs(%{hands_cm: 19.0, feet_cm: nil})
  end

  test "the progress history carries the new sites and the ratio", %{record: record} do
    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        visit_date: Date.utc_today(),
        waist_cm: 90.0,
        glutes_cm: 100.0,
        arm_cm: 29.0
      })

    assert [%{waist_hip_ratio: 0.9, arm_cm: 29.0}] = Professionals.measurement_history(record.id)
  end

  test "the client-details form uses email and tel inputs", %{conn: conn, client: client} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
    view |> element("#edit-client-details") |> render_click()
    assert has_element?(view, ~s(input[type="email"][name*="email"]))
    assert has_element?(view, ~s(input[type="tel"][name*="phone"]))
  end
end
