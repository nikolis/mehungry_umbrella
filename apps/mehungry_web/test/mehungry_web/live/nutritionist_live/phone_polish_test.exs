defmodule MehungryWeb.NutritionistLive.PhonePolishTest do
  @moduledoc """
  Worklist 6-J: the workspace leaves room for the bottom tab bar and the
  phone's safe area; the Plan's day strip is seven columns that always fit
  (it scrolled and cut off Sunday); the progress charts' axis text is marked
  for the small-screen size rule.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    %{conn: log_in_user(conn, pro), pro: pro, client: client}
  end

  test "the workspace leaves room for the tab bar and the safe area", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/nutritionist")
    assert html =~ "pb-[calc(6rem+env(safe-area-inset-bottom))]"
  end

  test "the Plan's day strip is seven columns, with no minimum width", %{
    conn: conn,
    client: client
  } do
    {:ok, view, _html} =
      conn
      |> put_connect_params(%{"viewport" => %{"width" => 390}})
      |> live("/nutritionist/clients/#{client.id}/plan/#{Date.utc_today()}")

    html = render(view)
    assert has_element?(view, ~s(div.grid.grid-cols-7 > button[phx-click="focus-day"]))
    assert length(Regex.scan(~r/phx-click="focus-day"/, html)) == 7
    refute html =~ "min-w-[2.9rem]"
  end

  test "the progress charts carry the axis-text class", %{pro: pro, client: client} do
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)

    for {d, kg} <- [{~D[2026-11-01], 80.0}, {~D[2026-11-15], 79.0}, {~D[2026-12-01], 78.0}] do
      {:ok, _} =
        Professionals.create_consultation_note(%{
          professional_client_id: record.id,
          visit_date: d,
          weight_kg: kg
        })
    end

    svg =
      MehungryWeb.MeasurementChart.chart_svg(
        Professionals.measurement_history(record.id),
        "weight_kg",
        Professionals.measurement_context(record.id)
      )

    assert svg |> Phoenix.HTML.safe_to_string() =~ "mh-axis-chart"
  end
end
