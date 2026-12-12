defmodule MehungryWeb.NutritionistLive.AppointmentCalendarBusyTest do
  @moduledoc """
  Google Calendar busy times shade the day the schedule opens on, not only a
  day reached with the arrows (found by the workspace tutorials, 2026-12-12).
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Subscriptions}

  @busy "div[title='Busy (Google Calendar)']"

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})

    {:ok, _} =
      Professionals.connect_google_calendar(pro.id, %{
        "access_token" => "ya29.test",
        "refresh_token" => "1//refresh",
        "expires_in" => 3600,
        "scope" => "calendar"
      })

    today = Date.utc_today()

    {:ok, _} =
      Professionals.replace_calendar_busy(pro.id, [
        %{
          starts_at: NaiveDateTime.new!(today, ~T[10:00:00]),
          ends_at: NaiveDateTime.new!(today, ~T[12:00:00])
        }
      ])

    %{conn: log_in_user(conn, pro), today: today}
  end

  test "the day opened on shows its busy times", %{conn: conn, today: today} do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments?date=#{Date.to_iso8601(today)}")
    assert has_element?(view, @busy)
  end

  test "a day with nothing busy shows none, and coming back shows it again", %{
    conn: conn,
    today: today
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments?date=#{Date.to_iso8601(today)}")

    render_click(view, "select_date", %{"date" => Date.to_iso8601(Date.add(today, 1))})
    refute has_element?(view, @busy)

    render_click(view, "select_date", %{"date" => Date.to_iso8601(today)})
    assert has_element?(view, @busy)
  end
end
