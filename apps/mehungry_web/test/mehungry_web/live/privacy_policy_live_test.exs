defmodule MehungryWeb.PrivacyPolicyLiveTest do
  use MehungryWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  # Google's OAuth verification reviews this page: it must explain the calendar
  # scopes and carry the Limited Use statement.
  test "discloses Google Calendar use with the Limited Use statement", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/privacy_policy")

    assert html =~ ~s(id="google-calendar")
    assert html =~ "calendar.events.owned"
    assert html =~ "calendar.freebusy"
    refute html =~ "calendar.readonly"
    assert html =~ "Google API Services User Data Policy"
    assert html =~ "Limited Use requirements"
  end
end
