defmodule MehungryWeb.NutritionistLive.SearchBoxTest do
  @moduledoc """
  Worklist 10-F: the ingredient search box searches on input changes (phone
  keyboards that compose text send no keyup) and keeps its id across
  re-renders, so typed text isn't lost.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  test "typing in the ingredient search finds foods and keeps the box", %{conn: conn} do
    pro = user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    Mehungry.FoodFixtures.ingredient_fixture(%{
      name: "Lentils, test #{System.unique_integer([:positive])}"
    })

    conn =
      conn
      |> log_in_user(pro)
      |> put_connect_params(%{"viewport" => %{"width" => 1280}})

    date = Date.to_iso8601(Date.add(Date.utc_today(), 1))
    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}/plan/#{date}/Lunch")

    view |> element("button[phx-click=set_mode][phx-value-mode=ingredient]", "") |> render_click()
    view |> element("[id^=select-component-] button[phx-click=open_modal]") |> render_click()

    [id_before] = Regex.run(~r/id="(search-input-[^"]+)"/, render(view), capture: :all_but_first)

    html =
      view
      |> element("##{id_before}")
      |> render_change(%{"search_term" => "lentils"})

    assert html =~ ~s(phx-click="select_item")
    assert html =~ "Lentils"
    # Same box after the re-render: the text typed into it stays.
    assert html =~ ~s(id="#{id_before}")
  end
end
