defmodule MehungryWeb.GoogleCalendarOAuthController do
  @moduledoc """
  Starts/ends a nutritionist's Google Calendar connection — a **separate** OAuth
  flow from Google login. `connect/2` marks the session with the professional's
  id and redirects into the standard Ueberauth Google request phase, but with the
  calendar scopes + `access_type=offline`/`prompt=consent` so Google returns a
  refresh token. The callback (in `AuthController`) reads the marker and persists
  the tokens. `disconnect/2` drops the stored tokens + cached busy intervals.
  """
  use MehungryWeb, :controller

  alias Mehungry.Professionals

  # The narrowest scopes the sync needs (Google's verification asks for the
  # least access): writing the app's appointment events on calendars the
  # nutritionist owns, and reading availability (free/busy) only. Before
  # 2026-12-12 this asked for calendar.events + calendar.readonly. The event
  # scope can be overridden (GOOGLE_CALENDAR_EVENT_SCOPE) without a deploy,
  # e.g. back to calendar.events should Meet links need it.
  @default_event_scope "https://www.googleapis.com/auth/calendar.events.owned"
  @freebusy_scope "https://www.googleapis.com/auth/calendar.freebusy"

  @doc "The scopes requested when a nutritionist connects Google Calendar."
  def calendar_scopes do
    event_scope =
      Application.get_env(:mehungry, :google_calendar_event_scope) || @default_event_scope

    Enum.join(["openid", "email", "profile", event_scope, @freebusy_scope], " ")
  end

  def connect(conn, _params) do
    user = conn.assigns.current_user

    if Professionals.google_calendar_available?(user) do
      start_connect(conn, user)
    else
      conn
      |> put_flash(:error, gettext("Google Calendar sync is not available yet."))
      |> redirect(to: "/nutritionist/appointments")
    end
  end

  defp start_connect(conn, user) do
    conn
    |> put_session("google_calendar_connect", user.id)
    |> redirect(
      to:
        "/auth/google?" <>
          URI.encode_query(%{
            "scope" => calendar_scopes(),
            "access_type" => "offline",
            "prompt" => "consent"
          })
    )
  end

  def disconnect(conn, _params) do
    user = conn.assigns.current_user
    Professionals.disconnect_google_calendar(user.id)

    conn
    |> put_flash(:info, "Google Calendar disconnected.")
    |> redirect(to: "/nutritionist/appointments")
  end
end
