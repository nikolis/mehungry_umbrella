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

  # The Chrome Web Store listing links to this page: it must say what the
  # research notes extension sends and carry the store's Limited Use statement.
  test "discloses the research notes browser extension", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/privacy_policy")

    assert html =~ ~s(id="browser-extension")
    assert html =~ "PMID, PMCID or DOI"
    assert html =~ "does not send the rest of the page"
    assert html =~ "Chrome Web Store User Data Policy"
  end

  # The layout's VisitEngagement hook pushes this on the first interaction.
  test "survives the reader's first interaction", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/privacy_policy")

    render_hook(view, "mh:visit_engaged", %{})
    assert render(view) =~ "Privacy Policy"
  end
end
