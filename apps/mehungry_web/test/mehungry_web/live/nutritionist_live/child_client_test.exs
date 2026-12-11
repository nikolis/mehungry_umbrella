defmodule MehungryWeb.NutritionistLive.ChildClientTest do
  @moduledoc """
  Worklist 8-F: a child's client file shows BMI-for-age (WHO z-score and
  category) and the IOM EER — no adult class, BMR, or computed plan range —
  an AI draft needs a typed target, and under 2 nothing is computed.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.ObanWorkers.NutritionistAgentWorker
  alias Mehungry.Professionals.TutorClientAssignment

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
        full_name: "Nikos (10)"
      })

    %{conn: log_in_user(conn, nutritionist), client: client, record: record, pro: nutritionist}
  end

  defp intake(record, attrs) do
    {:ok, intake} =
      Professionals.create_intake(
        Map.merge(
          %{
            professional_client_id: record.id,
            assessed_on: Date.utc_today(),
            height_m: 1.40,
            weight_kg: 45.0,
            sex: "male",
            age: 10,
            activity_level: "moderate",
            goal_type: "lose"
          },
          attrs
        )
      )

    intake
  end

  test "a 10-year-old reads BMI-for-age and EER, with no plan range", %{
    conn: conn,
    client: client,
    record: record
  } do
    stored = intake(record, %{})
    assert stored.bmr_kcal == nil
    # Obese (BMI-for-age z +2.4): IOM 2005 weight-maintenance equation (10-C).
    assert stored.tdee_kcal == 2409

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
    html = render(view)

    assert has_element?(view, "#bmi-for-age", "+2.4")
    assert html =~ "Obesity"
    refute html =~ "Healthy weight"
    assert html =~ "kcal EER"
    refute html =~ "BMR"
    assert has_element?(view, "#child-energy-note")
    refute html =~ "Plan range"
    # The goal type has no effect for a child, so it isn't listed.
    refute html =~ "Lose weight"

    # The printable record reads the same way.
    {:ok, _rec, rec_html} = live(conn, ~p"/nutritionist/records/#{record.id}")
    assert rec_html =~ "BMI-for-age z +2.4"
    assert rec_html =~ "EER"
    refute rec_html =~ "BMR"
  end

  test "an AI draft for a child needs a typed target", %{client: client, record: record, pro: pro} do
    intake(record, %{})

    assert NutritionistAgentWorker.start(%{professional_id: pro.id, client_id: client.id}) ==
             {:error, :child_needs_target}

    {:ok, _} =
      Professionals.create_intake(%{
        professional_client_id: record.id,
        age: 10,
        sex: "male",
        height_m: 1.4,
        weight_kg: 45.0,
        activity_level: "moderate",
        target_kcal: 1900,
        assessed_on: Date.add(Date.utc_today(), 1)
      })

    refute NutritionistAgentWorker.start(%{professional_id: pro.id, client_id: client.id}) ==
             {:error, :child_needs_target}
  end

  test "under 2, nothing is computed", %{conn: conn, client: client, record: record} do
    stored = intake(record, %{age: 1, height_m: 0.75, weight_kg: 10.0})
    assert stored.bmi == nil and stored.tdee_kcal == nil

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
    assert has_element?(view, "#growth-unsupported")
  end
end
