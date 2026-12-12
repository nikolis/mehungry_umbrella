defmodule MehungryWeb.NutritionistLive.CalendarViewsTest do
  @moduledoc """
  P2-09 — the appointments calendar: Day / Week / Agenda views, status shown by
  icon and name (not colour alone), in person / online on each appointment,
  the schedule before the month grid on a phone, and a quiet Google button.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Subscriptions}
  alias Mehungry.Professionals.Appointment

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()
    client = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(nutritionist.id)

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: nutritionist.id,
        specialization: "Dietitian",
        timezone: "Etc/UTC",
        consults_online: true
      })

    today = Date.utc_today()

    {:ok, online} =
      Professionals.create_appointment(%{
        professional_id: nutritionist.id,
        external_client_name: "Online Olga",
        scheduled_at: NaiveDateTime.new!(Date.add(today, 2), ~T[10:00:00]),
        ends_at: NaiveDateTime.new!(Date.add(today, 2), ~T[11:00:00]),
        title: "Video follow-up",
        modality: "online",
        status: "accepted"
      })

    {:ok, requested} =
      Professionals.create_appointment(%{
        professional_id: nutritionist.id,
        client_id: client.id,
        scheduled_at: NaiveDateTime.new!(Date.add(today, 9), ~T[12:00:00]),
        ends_at: NaiveDateTime.new!(Date.add(today, 9), ~T[13:00:00]),
        title: "First visit",
        modality: "in_person",
        status: "requested"
      })

    %{
      conn: log_in_user(conn, nutritionist),
      nutritionist: nutritionist,
      online: online,
      requested: requested,
      today: today
    }
  end

  test "the agenda lists the next two weeks with status and modality", %{
    conn: conn,
    online: online,
    requested: requested
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    html = view |> element(~s|#view-switch button[phx-value-view="agenda"]|) |> render_click()

    assert html =~ "agenda-view"
    online_row = view |> element("#agenda-appt-#{online.id}") |> render()
    assert online_row =~ "Video follow-up"
    assert online_row =~ "Accepted"
    assert online_row =~ "hero-check-circle"
    assert online_row =~ "hero-video-camera"

    requested_row = view |> element("#agenda-appt-#{requested.id}") |> render()
    assert requested_row =~ "Requested"
    assert requested_row =~ "hero-clock"
    assert requested_row =~ "hero-building-office"
  end

  test "the week view shows the week's appointments in day columns", %{
    conn: conn,
    online: online,
    today: today
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    # Select the appointment's day, then switch to its week.
    render_click(view, "select_date", %{"date" => Date.to_iso8601(Date.add(today, 2))})

    html = view |> element(~s|#view-switch button[phx-value-view="week"]|) |> render_click()

    assert html =~ "week-view"

    assert view
           |> element("#week-day-#{Date.to_iso8601(Date.add(today, 2))} #appt-#{online.id}")
           |> has_element?()
  end

  test "next and previous move by the view's step", %{conn: conn, today: today} do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")
    view |> element(~s|#view-switch button[phx-value-view="week"]|) |> render_click()

    html = view |> element(~s|button[phx-click="shift"][phx-value-dir="next"]|) |> render_click()

    next_week_monday = Date.add(today, 7) |> then(&Date.add(&1, 1 - Date.day_of_week(&1)))
    assert html =~ "week-day-#{Date.to_iso8601(next_week_monday)}"
  end

  test "an appointment saved from the form keeps in person / online", %{
    conn: conn,
    nutritionist: n,
    today: today
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")
    view |> element(~s|button[phx-click="new_appointment"]|, "+ New") |> render_click()

    view
    |> form("#appointment-modal form", %{
      "appointment" => %{
        "title" => "Call",
        "external_client_name" => "Walk-in",
        "modality" => "online",
        "date" => Date.to_iso8601(Date.add(today, 3)),
        "start_hour" => "9",
        "start_minute" => "0",
        "end_hour" => "10",
        "end_minute" => "0"
      }
    })
    |> render_submit()

    assert %Appointment{modality: "online"} =
             Professionals.list_appointments_for_professional(
               n.id,
               NaiveDateTime.new!(Date.add(today, 3), ~T[00:00:00]),
               NaiveDateTime.new!(Date.add(today, 3), ~T[23:59:59])
             )
             |> Enum.find(&(&1.title == "Call"))
  end

  test "on a phone the schedule comes before the month; Google is a secondary button", %{
    conn: conn
  } do
    # Connecting is owner-only by default; open it to everyone to see the button.
    previous = Application.get_env(:mehungry, :google_calendar_sync)
    Application.put_env(:mehungry, :google_calendar_sync, true)
    on_exit(fn -> Application.put_env(:mehungry, :google_calendar_sync, previous) end)

    {:ok, _view, html} = live(conn, "/nutritionist/appointments")

    # Order classes: Needs you (1), schedule (2), month (3) — the left rail
    # dissolves on small screens.
    assert html =~ ~r/id="schedule"[^>]*class="[^"]*order-2/
    assert html =~ ~r/id="month-navigator"[^>]*class="[^"]*order-3/
    assert html =~ ~r/class="contents lg:block/

    [google] = Regex.run(~r/<a[^>]*google-calendar\/connect[^>]*>/, html)
    refute google =~ "bg-paprika"
  end

  test "a day off is marked in the day and week views", %{
    conn: conn,
    nutritionist: n,
    today: today
  } do
    day = Date.add(today, 4)
    {:ok, _} = Professionals.create_blocked_date(n.id, %{starts_on: day, reason: "Leave"})

    {:ok, view, _html} = live(conn, "/nutritionist/appointments")
    html = render_click(view, "select_date", %{"date" => Date.to_iso8601(day)})

    assert html =~ "closed-day"
    assert html =~ "Day off"

    html = view |> element(~s|#view-switch button[phx-value-view="week"]|) |> render_click()
    assert html =~ ~r/id="week-day-#{Date.to_iso8601(day)}"[^>]*class="[^"]*bg-ink-panel2/
  end

  # 7-A: a session shorter than ~25 min got the integer minimum height (22) and
  # Float.round/2 raised, crashing the whole calendar.
  test "a 15-minute session renders in the day and week views", %{
    conn: conn,
    nutritionist: n,
    today: today
  } do
    day = Date.add(today, 3)

    {:ok, intro} =
      Professionals.create_appointment(%{
        professional_id: n.id,
        external_client_name: "Short Sam",
        scheduled_at: NaiveDateTime.new!(day, ~T[09:00:00]),
        ends_at: NaiveDateTime.new!(day, ~T[09:15:00]),
        title: "Free 15-minute intro",
        modality: "online",
        status: "accepted"
      })

    {:ok, view, _html} = live(conn, "/nutritionist/appointments")
    html = render_click(view, "select_date", %{"date" => Date.to_iso8601(day)})
    assert html =~ "Free 15-minute intro"
    assert html =~ "height: 22.0px"

    view |> element(~s|#view-switch button[phx-value-view="week"]|) |> render_click()

    block = element(view, "#week-day-#{Date.to_iso8601(day)} #appt-#{intro.id}")
    assert has_element?(block)

    # 8-B: the block is one line tall, so the name sits on that line.
    assert render(block) =~ ~r/09:00<\/span>\s*<span class="truncate">· Short Sam<\/span>/
  end
end
