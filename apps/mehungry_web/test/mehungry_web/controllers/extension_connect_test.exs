defmodule MehungryWeb.ExtensionConnectTest do
  @moduledoc """
  Connecting the research browser extension: the consent page on the website,
  the code it hands back, the token exchange, and the workspace page that lists
  and ends the connections.
  """
  use MehungryWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Accounts, Subscriptions}
  alias MehungryWeb.Api.ExtensionAuth

  @extension_id Application.compile_env(:mehungry_web, :browser_extension_ids) |> hd()
  @redirect "https://#{@extension_id}.chromiumapp.org/cb"
  @verifier String.duplicate("v", 64)

  defp request(overrides \\ %{}) do
    Map.merge(
      %{
        "redirect_uri" => @redirect,
        "code_challenge" => ExtensionAuth.challenge_for(@verifier),
        "state" => "st-1"
      },
      overrides
    )
  end

  defp nutritionist do
    user = user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(user.id, %{tier: "pro", status: "active"})
    user
  end

  defp code_from(conn) do
    location = redirected_to(conn, 302)
    assert String.starts_with?(location, @redirect <> "?")
    location |> URI.parse() |> Map.get(:query) |> URI.decode_query()
  end

  describe "the consent page" do
    test "someone not logged in is sent to log in and comes back", %{conn: conn} do
      conn = get(conn, ~p"/extension/connect?#{request()}")
      assert redirected_to(conn) == "/login"
      assert get_session(conn, :user_return_to) =~ "/extension/connect?"
    end

    test "asks the nutritionist, and connects nothing by itself", %{conn: conn} do
      user = nutritionist()

      html =
        conn
        |> log_in_user(user)
        |> get(~p"/extension/connect?#{request()}")
        |> html_response(200)

      assert html =~ "extension-connect-form"
      assert html =~ user.email
      assert Accounts.count_extension_tokens(user) == 0
    end

    test "an account that is not a nutritionist sees the plan, not the form", %{conn: conn} do
      conn = log_in_user(conn, user_fixture())
      html = conn |> get(~p"/extension/connect?#{request()}") |> html_response(200)

      assert html =~ "extension-connect-upgrade"
      refute html =~ "extension-connect-form"
      assert conn |> post(~p"/extension/connect", request()) |> html_response(400)
    end

    test "refuses another extension, a web address, or a missing challenge", %{conn: conn} do
      conn = log_in_user(conn, nutritionist())
      other = "https://#{String.duplicate("a", 32)}.chromiumapp.org/cb"

      for bad <- [
            %{"redirect_uri" => other},
            %{"redirect_uri" => "https://evil.example/cb"},
            %{"redirect_uri" => "http://#{@extension_id}.chromiumapp.org/cb"},
            %{"redirect_uri" => @redirect <> "?x=1"},
            %{"code_challenge" => "short"}
          ] do
        assert conn |> get(~p"/extension/connect?#{request(bad)}") |> html_response(400) =~
                 "extension-connect-invalid"

        assert conn |> post(~p"/extension/connect", request(bad)) |> html_response(400)
      end
    end
  end

  describe "agreeing, then swapping the code for a token" do
    setup %{conn: conn} do
      user = nutritionist()
      agreed = conn |> log_in_user(user) |> post(~p"/extension/connect", request())
      %{user: user, params: code_from(agreed)}
    end

    test "the code and the right verifier give a token that opens the extension API", %{
      user: user,
      params: %{"code" => code, "state" => state}
    } do
      assert state == "st-1"

      body =
        build_conn()
        |> post(~p"/api/v1/extension/token", %{"code" => code, "code_verifier" => @verifier})
        |> json_response(200)

      assert %{"data" => %{"token" => token, "user" => %{"name" => name}}} = body
      assert name == (user.name || user.email)
      assert Accounts.count_extension_tokens(user) == 1

      me =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> token)
        |> get(~p"/api/v1/extension/me")
        |> json_response(200)

      assert me["data"]["user"]["name"] == name
    end

    test "a wrong verifier, a bad code or an old code give nothing", %{
      user: user,
      params: %{"code" => code}
    } do
      for params <- [
            %{"code" => code, "code_verifier" => String.duplicate("x", 64)},
            %{"code" => "nope", "code_verifier" => @verifier},
            %{"code" => code}
          ] do
        assert build_conn() |> post(~p"/api/v1/extension/token", params) |> json_response(401)
      end

      old =
        Phoenix.Token.sign(
          MehungryWeb.Endpoint,
          "browser extension connect",
          %{"u" => user.id, "c" => ExtensionAuth.challenge_for(@verifier)},
          signed_at: System.system_time(:second) - 600
        )

      assert build_conn()
             |> post(~p"/api/v1/extension/token", %{"code" => old, "code_verifier" => @verifier})
             |> json_response(401)

      assert Accounts.count_extension_tokens(user) == 0
    end
  end

  describe "the workspace page" do
    test "shows the connections and ends them all", %{conn: conn} do
      user = nutritionist()
      token = ExtensionAuth.mint(user)
      _second = ExtensionAuth.mint(user)

      {:ok, view, html} = conn |> log_in_user(user) |> live(~p"/nutritionist/research/extension")
      assert html =~ "2 browsers are connected"

      html = view |> element("#extension-disconnect-all") |> render_click()
      assert html =~ "No browser is connected"
      assert ExtensionAuth.verify(token) == :error
    end
  end
end
