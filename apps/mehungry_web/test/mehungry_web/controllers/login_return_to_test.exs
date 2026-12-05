defmodule MehungryWeb.LoginReturnToTest do
  @moduledoc """
  Worklist P1-12: a visitor who picked a time on a nutritionist's page signs in
  through `/users/log_in?return_to=…` and lands back on that page. Only a local
  path is honoured, so the parameter can't be used to redirect off-site.
  """
  use MehungryWeb.ConnCase

  import Mehungry.AccountsFixtures

  defp log_in_from(conn, return_to) do
    # Sign-in requires a confirmed email.
    user =
      user_fixture()
      |> Ecto.Changeset.change(
        confirmed_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
      )
      |> Mehungry.Repo.update!()

    conn = get(conn, "/users/log_in", %{"return_to" => return_to})

    post(conn, "/users/log_in", %{
      "user" => %{"email" => user.email, "password" => valid_user_password()}
    })
  end

  test "a local return path is where signing in lands", %{conn: conn} do
    back = "/nutritionists/maria?slot=2099-01-05T09%3A00%3A00"
    assert redirected_to(log_in_from(conn, back)) == back
  end

  test "an off-site return path is ignored", %{conn: conn} do
    for evil <- ["https://evil.example/x", "//evil.example/x"] do
      refute redirected_to(log_in_from(build_conn(), evil)) =~ "evil"
    end

    _ = conn
  end
end
