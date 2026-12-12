defmodule MehungryWeb.PrivacyPolicyGoogleTest do
  @moduledoc """
  Google's OAuth verification requires the privacy policy to say what the app
  does with Google user data and to carry the Limited Use statement (the
  Google Calendar sync asks for calendar.events.owned and calendar.freebusy).
  """
  use MehungryWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "the privacy policy explains the Google Calendar data and Limited Use", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/privacy_policy")

    section = view |> element("#google-calendar") |> render()
    assert section =~ "calendar.events.owned"
    assert section =~ "calendar.freebusy"
    refute section =~ "calendar.readonly"
    assert section =~ "Google API Services User Data Policy"
    assert section =~ "Limited Use"
  end
end
