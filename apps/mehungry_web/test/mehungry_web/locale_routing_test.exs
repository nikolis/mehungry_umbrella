defmodule MehungryWeb.LocaleRoutingTest do
  use MehungryWeb.ConnCase, async: true

  describe "locale-prefixed routing" do
    test "bare / sends an unrecognized visitor to a prefixed welcome and still offers the chooser",
         %{conn: conn} do
      conn = get(conn, "/")
      # No bare `/welcome` hop any more (an unprefixed duplicate of the
      # canonical page): go straight to the guessed locale, and flag the session
      # so the landing still offers the first-visit language chooser.
      assert redirected_to(conn) == "/en/welcome"
      assert get_session(conn, "offer_language_choice") == true
    end

    test "bare / sends a visitor who already chose a language to their localized welcome",
         %{conn: conn} do
      conn =
        conn
        |> init_test_session(%{"locale_selected" => true, "locale" => "el"})
        |> get("/")

      assert redirected_to(conn) == "/el/welcome"
    end

    test "a supported locale prefix serves the page and sets the session locale", %{conn: conn} do
      conn = get(conn, "/el/welcome")
      assert html_response(conn, 200)
      assert get_session(conn, "locale") == "el"
      assert conn.assigns[:locale] == "el"
    end

    test "an unsupported locale prefix redirects to the detected default", %{conn: conn} do
      conn = get(conn, "/xx/welcome")
      assert redirected_to(conn) == "/en/welcome"
    end

    test "the bare unprefixed page still resolves", %{conn: conn} do
      conn = get(conn, "/welcome")
      assert html_response(conn, 200)
    end

    test "an unrecognized visitor sees the language chooser on a bare public page", %{conn: conn} do
      html = conn |> get("/welcome") |> html_response(200)
      assert html =~ ~s(id="language-chooser")
    end

    test "a browser that asks for a language we have gets no chooser (9-B)", %{conn: conn} do
      conn =
        conn
        |> put_req_header("accept-language", "el-GR,el;q=0.9,en;q=0.8")
        |> get("/for-nutritionists")

      html = html_response(conn, 200)
      refute html =~ ~s(id="language-chooser")
      assert html =~ ~s(lang="el")
      assert get_session(conn, "locale_from_browser") == true
    end

    test "a browser that asks only for a language we don't have still gets the chooser", %{
      conn: conn
    } do
      html =
        conn
        |> put_req_header("accept-language", "de-DE,de;q=0.9")
        |> get("/welcome")
        |> html_response(200)

      assert html =~ ~s(id="language-chooser")
    end

    test "a locale-prefixed page does not show the language chooser", %{conn: conn} do
      html = conn |> get("/el/welcome") |> html_response(200)
      refute html =~ ~s(id="language-chooser")
    end

    test "a visitor who already chose a language sees no chooser on a bare page", %{conn: conn} do
      html =
        conn
        |> init_test_session(%{"locale_selected" => true})
        |> get("/welcome")
        |> html_response(200)

      refute html =~ ~s(id="language-chooser")
    end

    test "a localized content page renders localized chrome, html lang, and hreflang", %{
      conn: conn
    } do
      conn = get(conn, "/el/browse")
      html = html_response(conn, 200)
      # <html lang="el"> from the root layout
      assert html =~ ~s(lang="el")
      # Greek menu label from the Gettext-backed chrome
      assert html =~ "Περιήγηση"
      # hreflang alternates in <head>
      assert html =~ ~s(hreflang="el")
      assert html =~ ~s(hreflang="x-default")
    end
  end

  describe "canonical + hreflang on routes without a locale twin" do
    test "/register canonicalises to itself and emits no alternates", %{conn: conn} do
      html = conn |> get("/register") |> html_response(200)

      assert html =~ ~s(<link rel="canonical" href="https://www.m3hungry.com/register")
      refute html =~ "hreflang"
      refute html =~ "/en/register"
      refute html =~ "/el/register"
    end

    test "a bare localized page still canonicalises to its prefixed twin", %{conn: conn} do
      html =
        conn |> init_test_session(%{"locale" => "en"}) |> get("/browse") |> html_response(200)

      assert html =~ ~s(<link rel="canonical" href="https://www.m3hungry.com/en/browse")
      assert html =~ ~s(hreflang="el")
    end

    test "Locale.localized_path?/1 follows the router" do
      assert MehungryWeb.Locale.localized_path?("/browse")
      assert MehungryWeb.Locale.localized_path?("/el/foods")
      refute MehungryWeb.Locale.localized_path?("/register")
      refute MehungryWeb.Locale.localized_path?("/login")
      refute MehungryWeb.Locale.localized_path?("/terms")
    end
  end

  describe "language switch" do
    test "swaps the locale segment of the referring page for an anonymous visitor", %{conn: conn} do
      conn =
        conn
        |> put_req_header("referer", "http://localhost/en/foods/tomato")
        |> get("/users/language/el")

      assert redirected_to(conn) == "/el/foods/tomato"
      assert get_session(conn, "locale") == "el"
    end

    test "falls back to the localized home when there is no referer", %{conn: conn} do
      conn = get(conn, "/users/language/el")
      assert redirected_to(conn) == "/el/home"
    end
  end
end
