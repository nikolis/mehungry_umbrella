defmodule MehungryWeb.GoogleCalendarOAuthControllerTest do
  @moduledoc """
  Connecting Google Calendar asks Google for the narrowest scopes the sync
  needs (2026-12-12, for Google's OAuth verification): calendar.events.owned to
  write the app's appointment events, calendar.freebusy to read busy times.
  """
  use MehungryWeb.ConnCase, async: false

  alias Mehungry.Subscriptions

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    # Owner-only until Google verifies the app; open it for these tests.
    previous = Application.get_env(:mehungry, :google_calendar_sync)
    Application.put_env(:mehungry, :google_calendar_sync, true)

    on_exit(fn ->
      Application.delete_env(:mehungry, :google_calendar_event_scope)
      Application.put_env(:mehungry, :google_calendar_sync, previous)
    end)

    %{conn: log_in_user(conn, pro)}
  end

  defp requested_scopes(conn) do
    conn = get(conn, "/nutritionist/google-calendar/connect")
    "/auth/google?" <> query = redirected_to(conn)
    query |> URI.decode_query() |> Map.fetch!("scope") |> String.split(" ")
  end

  test "asks for the narrow event and free/busy scopes, offline, with consent", %{conn: conn} do
    scopes = requested_scopes(conn)

    assert "https://www.googleapis.com/auth/calendar.events.owned" in scopes
    assert "https://www.googleapis.com/auth/calendar.freebusy" in scopes
    refute "https://www.googleapis.com/auth/calendar.readonly" in scopes
    refute "https://www.googleapis.com/auth/calendar.events" in scopes
  end

  test "the event scope can be widened from config without a deploy", %{conn: conn} do
    Application.put_env(
      :mehungry,
      :google_calendar_event_scope,
      "https://www.googleapis.com/auth/calendar.events"
    )

    scopes = requested_scopes(conn)
    assert "https://www.googleapis.com/auth/calendar.events" in scopes
    assert "https://www.googleapis.com/auth/calendar.freebusy" in scopes
  end
end
