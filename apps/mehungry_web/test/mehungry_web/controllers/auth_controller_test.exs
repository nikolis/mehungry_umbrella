defmodule MehungryWeb.AuthControllerTest do
  @moduledoc """
  OAuth sign-in must hand its flashes to the *next* request. `log_in_user`
  sends the redirect, so anything flashed after it is silently dropped — which
  is how Google/Facebook sign-ups stopped firing the GA4 `sign_up` event.

  The action is called directly (with the `ueberauth_auth` assign Ueberauth
  would have set) because the provider round-trip can't run in a test.
  """
  use MehungryWeb.ConnCase, async: true

  import Mehungry.AccountsFixtures

  alias MehungryWeb.AuthController

  defp google_auth(email) do
    %Ueberauth.Auth{
      provider: :google,
      strategy: Ueberauth.Strategy.Google,
      uid: "google-uid-#{System.unique_integer([:positive])}",
      info: %Ueberauth.Auth.Info{email: email, name: "Test Person"}
    }
  end

  defp callback(conn, auth) do
    conn
    |> init_test_session(%{})
    |> fetch_flash()
    |> assign(:ueberauth_auth, auth)
    |> AuthController.callback(%{})
  end

  # What the next request will actually see: the flash persisted to the session.
  defp persisted_flash(conn), do: get_session(conn, "phoenix_flash") || %{}

  test "a new Google account carries the sign_up GA event across the redirect", %{conn: conn} do
    conn = callback(conn, google_auth("new-#{System.unique_integer([:positive])}@example.com"))

    assert redirected_to(conn)
    assert get_session(conn, :user_token)

    flash = persisted_flash(conn)

    assert %{"name" => "sign_up", "params" => %{"method" => "google"}} =
             Jason.decode!(flash["ga_event"])

    assert flash["info"] == "Successfully authenticated."
  end

  test "a returning Google login does not count as a sign-up", %{conn: conn} do
    user = user_fixture()
    conn = callback(conn, google_auth(user.email))

    assert get_session(conn, :user_token)

    flash = persisted_flash(conn)
    refute Map.has_key?(flash, "ga_event")
    assert flash["info"] == "Successfully authenticated."
  end
end
