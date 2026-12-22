defmodule MehungryWeb.NutritionistLive.LiveRefreshTest do
  @moduledoc """
  The client calendar keeps the viewed week loaded and the schedule keeps its
  loaded range between clicks, so changes made elsewhere arrive by PubSub:
  a meal the client changes, a session a client books.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{History, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    pro = user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        specialization: "Dietitian",
        timezone: "Etc/UTC"
      })

    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    # The nutritionist sees the client's own meals only with their
    # health-data consent (D-3/D-7 follow-up).
    {:ok, _} =
      Mehungry.Professionals.grant_clinical_consent(
        client.id,
        Mehungry.Professionals.clinical_consent_version()
      )

    {:ok, _} =
      Professionals.create_client_record(%{
        professional_id: pro.id,
        user_id: client.id,
        full_name: "Eleni Refresh"
      })

    conn =
      conn
      |> log_in_user(pro)
      |> put_connect_params(%{"viewport" => %{"width" => 1280}})

    %{conn: conn, pro: pro, client: client}
  end

  test "a meal the client adds elsewhere shows on the open week", %{conn: conn, client: client} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}/plan")
    refute render(view) =~ "Logged From The App"

    {:ok, _} =
      History.create_user_meal(%{
        user_id: client.id,
        title: "Logged From The App",
        meal_type: "lunch",
        start_dt: NaiveDateTime.new!(Date.utc_today(), ~T[13:00:00]),
        free_food_user_meals: [
          %{name: "Logged From The App", grams: 150.0, nutrients_per_100g: %{}}
        ]
      })

    # Past the window in which a broadcast is taken for the page's own echo.
    Process.sleep(1_100)
    History.broadcast_meals_changed(client.id)

    assert render(view) =~ "Logged From The App"
  end

  test "a session a client books shows on the open schedule", %{
    conn: conn,
    pro: pro,
    client: client
  } do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/appointments")

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: pro.id,
        client_id: client.id,
        scheduled_at: NaiveDateTime.new!(Date.utc_today(), ~T[15:00:00]),
        ends_at: NaiveDateTime.new!(Date.utc_today(), ~T[16:00:00]),
        title: "Booked Online",
        status: "requested"
      })

    refute render(view) =~ "appt-#{appt.id}\""

    Professionals.broadcast_bookings_changed(pro.id)

    assert render(view) =~ "Booked Online"
  end
end
