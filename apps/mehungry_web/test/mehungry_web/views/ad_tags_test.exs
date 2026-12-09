defmodule MehungryWeb.AdTagsTest do
  # Mutates global app env (:google_ads_id / :clarity_project_id).
  use MehungryWeb.ConnCase, async: false

  setup do
    Application.put_env(:mehungry_web, :google_ads_id, "AW-123456789")
    Application.put_env(:mehungry_web, :clarity_project_id, "clar1ty")

    on_exit(fn ->
      Application.delete_env(:mehungry_web, :google_ads_id)
      Application.delete_env(:mehungry_web, :clarity_project_id)
    end)
  end

  # GA is suppressed on localhost, so render under a production-like host.
  defp page(conn), do: %{conn | host: "www.m3hungry.com"} |> get("/cookies") |> html_response(200)

  test "before consent: ad signals denied, Ads tag present, no Clarity", %{conn: conn} do
    html = page(conn)
    assert html =~ "ad_storage: 'denied'"
    assert html =~ "ad_user_data: 'denied'"
    assert html =~ "ad_personalization: 'denied'"
    assert html =~ "gtag('config', 'AW-123456789')"
    refute html =~ "clarity.ms"
  end

  test "after consent: ad signals granted (no personalisation) and Clarity loads", %{conn: conn} do
    conn = post(conn, "/cookie-consent/accept") |> recycle()
    html = page(conn)
    assert html =~ "ad_storage: 'granted'"
    assert html =~ "ad_user_data: 'granted'"
    assert html =~ "ad_personalization: 'denied'"
    assert html =~ "clarity.ms/tag/"
    assert html =~ "clar1ty"
  end

  test "GA and Clarity only load when the browser is not automated", %{conn: conn} do
    conn = post(conn, "/cookie-consent/accept") |> recycle()
    html = page(conn)
    # gtag.js is injected from a script guarded on navigator.webdriver, not a static tag.
    refute html =~ ~s(<script async src="https://www.googletagmanager.com)
    assert html =~ "if (!navigator.webdriver)"
    assert length(String.split(html, "if (!navigator.webdriver)")) == 3
  end
end
