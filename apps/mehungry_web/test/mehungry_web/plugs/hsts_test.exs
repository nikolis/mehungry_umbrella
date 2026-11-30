defmodule MehungryWeb.Plugs.HstsTest do
  # Mutates application env, so not async.
  use MehungryWeb.ConnCase, async: false

  alias MehungryWeb.Plugs.Hsts

  setup do
    previous = Application.get_env(:mehungry_web, :hsts_max_age)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:mehungry_web, :hsts_max_age, previous),
        else: Application.delete_env(:mehungry_web, :hsts_max_age)
    end)
  end

  test "sends Strict-Transport-Security when a max-age is configured" do
    Application.put_env(:mehungry_web, :hsts_max_age, 31_536_000)
    conn = Hsts.call(build_conn(), Hsts.init([]))
    assert get_resp_header(conn, "strict-transport-security") == ["max-age=31536000"]
  end

  test "sends nothing when not configured (dev/test)" do
    Application.delete_env(:mehungry_web, :hsts_max_age)
    conn = Hsts.call(build_conn(), Hsts.init([]))
    assert get_resp_header(conn, "strict-transport-security") == []
  end

  test "is wired into the endpoint", %{conn: conn} do
    Application.put_env(:mehungry_web, :hsts_max_age, 600)
    conn = get(conn, "/robots.txt")
    assert get_resp_header(conn, "strict-transport-security") == ["max-age=600"]
  end
end
