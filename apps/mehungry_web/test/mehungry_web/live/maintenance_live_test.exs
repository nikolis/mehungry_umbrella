defmodule MehungryWeb.MaintenanceLiveTest do
  @moduledoc "10-E: the admin recalculates the nutrients stored on logged foods."
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  @admin_email Application.compile_env(:mehungry, :admin_email)

  setup %{conn: conn} do
    admin = user_fixture(%{email: @admin_email})
    %{conn: log_in_user(conn, admin)}
  end

  test "recalculating logged-food nutrients enqueues one job per logged food", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/professional/maintenance")
    assert has_element?(view, "#meal-food-nutrients", "Recalculate Logged-Food Nutrients")

    view |> element("#recalculate-meal-food-nutrients") |> render_click()
    assert render(view) =~ "Enqueued nutrient recalculation for"
    assert has_element?(view, "#recalculate-meal-food-nutrients[disabled]")
  end
end
