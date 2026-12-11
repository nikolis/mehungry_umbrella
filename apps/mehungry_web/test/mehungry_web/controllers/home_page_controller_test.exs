defmodule MehungryWeb.HomePageControllerTest do
  use MehungryWeb.ConnCase, async: true

  alias Mehungry.Subscriptions

  describe "GET / (role-aware landing)" do
    test "anonymous visitors go straight to the locale-prefixed landing page", %{conn: conn} do
      conn = get(conn, "/")
      assert redirected_to(conn) == "/en/welcome"
      assert conn.status == 302
    end

    test "anonymous visitors get the landing in their browser language", %{conn: conn} do
      conn = conn |> put_req_header("accept-language", "el-GR,el;q=0.9") |> get("/")
      assert redirected_to(conn) == "/el/welcome"
    end

    test "a first-time visitor is still offered the language chooser after the redirect",
         %{conn: conn} do
      conn = get(conn, "/")
      html = conn |> recycle() |> get(redirected_to(conn)) |> html_response(200)
      assert html =~ ~s(id="language-chooser")
    end

    test "a Greek browser lands on the Greek page without the chooser (9-B)", %{conn: conn} do
      conn = conn |> put_req_header("accept-language", "el-GR,el;q=0.9") |> get("/")
      assert redirected_to(conn) == "/el/welcome"

      html = conn |> recycle() |> get("/el/welcome") |> html_response(200)
      refute html =~ ~s(id="language-chooser")
    end

    test "a visitor who already chose a language is not offered the chooser", %{conn: conn} do
      conn = get(conn, "/users/language/el?return_to=/welcome")
      conn = conn |> recycle() |> get("/")
      assert redirected_to(conn) == "/el/welcome"

      html = conn |> recycle() |> get("/el/welcome") |> html_response(200)
      refute html =~ ~s(id="language-chooser")
    end

    test "logged-in consumers land on the consumer home feed", %{conn: conn} do
      user = Mehungry.AccountsFixtures.user_fixture()
      conn = conn |> log_in_user(user) |> get("/")

      target = redirected_to(conn)
      assert target =~ "/home"
      refute target == "/nutritionist"
    end

    test "logged-in nutritionists (pro) land on their practice dashboard", %{conn: conn} do
      user = Mehungry.AccountsFixtures.user_fixture()
      {:ok, _sub} = Subscriptions.grant_nutritionist(user.id)

      conn = conn |> log_in_user(user) |> get("/")
      assert redirected_to(conn) == "/nutritionist"
    end
  end

  describe "GET /en and /el (bare locale roots)" do
    test "anonymous visitors land on the landing page in that language", %{conn: conn} do
      assert conn |> get("/en") |> redirected_to() == "/en/welcome"
      assert build_conn() |> get("/el") |> redirected_to() == "/el/welcome"
      assert build_conn() |> get("/el/") |> redirected_to() == "/el/welcome"
    end

    test "the named language wins over the browser language", %{conn: conn} do
      conn = conn |> put_req_header("accept-language", "en") |> get("/el")
      assert redirected_to(conn) == "/el/welcome"
    end

    test "logged-in consumers land on the home feed in that language", %{conn: conn} do
      user = Mehungry.AccountsFixtures.user_fixture()
      assert conn |> log_in_user(user) |> get("/el") |> redirected_to() == "/el/home"
    end

    test "the @handle catch-all still works for other single segments", %{conn: conn} do
      assert conn |> get("/xyz") |> response(404)
    end
  end
end
