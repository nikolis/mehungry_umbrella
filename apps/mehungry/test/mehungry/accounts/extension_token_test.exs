defmodule Mehungry.Accounts.ExtensionTokenTest do
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.Accounts
  alias Mehungry.Accounts.UserToken

  setup do
    user = user_fixture()
    %{user: user, token: Accounts.generate_extension_token(user)}
  end

  test "is its own context: it is not a session, and a session is not it", %{
    user: user,
    token: token
  } do
    assert Repo.get_by(UserToken, token: token).context == "browser_extension"
    assert Accounts.get_user_by_extension_token(token).id == user.id
    refute Accounts.get_user_by_session_token(token)

    session = Accounts.generate_user_session_token(user)
    refute Accounts.get_user_by_extension_token(session)
    refute Accounts.get_user_by_extension_token("oops")
  end

  test "ends after 90 days", %{token: token} do
    eighty =
      NaiveDateTime.add(NaiveDateTime.utc_now(), -80 * 86_400) |> NaiveDateTime.truncate(:second)

    {1, nil} = Repo.update_all(UserToken, set: [inserted_at: eighty])
    assert Accounts.get_user_by_extension_token(token)

    hundred = NaiveDateTime.add(eighty, -20 * 86_400)
    {1, nil} = Repo.update_all(UserToken, set: [inserted_at: hundred])
    refute Accounts.get_user_by_extension_token(token)
  end

  test "revoking one, or all of a user's, leaves sessions and other users alone", %{
    user: user,
    token: token
  } do
    second = Accounts.generate_extension_token(user)
    session = Accounts.generate_user_session_token(user)
    other = user_fixture()
    others = Accounts.generate_extension_token(other)

    assert Accounts.count_extension_tokens(user) == 2
    assert Accounts.delete_extension_token(token) == :ok
    refute Accounts.get_user_by_extension_token(token)
    assert Accounts.get_user_by_extension_token(second)

    assert Accounts.delete_extension_tokens(user) == 1
    assert Accounts.count_extension_tokens(user) == 0
    assert Accounts.get_user_by_session_token(session)
    assert Accounts.get_user_by_extension_token(others)
  end

  test "a password change ends it", %{user: user, token: token} do
    {:ok, _} =
      Accounts.update_user_password(user, valid_user_password(), %{password: "new valid password"})

    refute Accounts.get_user_by_extension_token(token)
  end
end
