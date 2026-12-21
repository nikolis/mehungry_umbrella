defmodule Mehungry.Accounts.TwoFactorTest do
  @moduledoc """
  Outside review D-9: optional two-step login with an authenticator app.
  """
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures
  import Swoosh.TestAssertions

  alias Mehungry.Accounts
  alias Mehungry.Accounts.UserTotp

  defp code(secret, time \\ System.os_time(:second)),
    do: NimbleTOTP.verification_code(secret, time: time)

  # Turns two-step login on and returns {totp, plain recovery codes}.
  defp enable(user) do
    {:ok, totp} = Accounts.begin_two_factor_setup(user)
    {:ok, codes} = Accounts.confirm_two_factor(user, code(totp.secret))
    {Repo.reload!(totp), codes}
  end

  describe "setup" do
    test "reuses the unconfirmed secret until it is confirmed" do
      user = user_fixture()
      {:ok, first} = Accounts.begin_two_factor_setup(user)
      {:ok, again} = Accounts.begin_two_factor_setup(user)

      assert first.id == again.id
      assert first.secret == again.secret
      refute Accounts.two_factor_enabled?(user)
      assert Accounts.two_factor_otpauth_uri(user, first) =~ "otpauth://totp/M3Hungry"
      assert Accounts.two_factor_manual_key(first) =~ ~r/^[A-Z2-7]{4}( [A-Z2-7]{1,4})+$/
    end

    test "a wrong code does not turn it on" do
      user = user_fixture()
      {:ok, _totp} = Accounts.begin_two_factor_setup(user)

      assert {:error, :invalid_code} = Accounts.confirm_two_factor(user, "000000x")
      refute Accounts.two_factor_enabled?(user)
      assert_no_email_sent()
    end

    test "a right code turns it on and returns 10 recovery codes, stored hashed" do
      user = user_fixture()
      {totp, codes} = enable(user)

      assert Accounts.two_factor_enabled?(user)
      assert length(codes) == 10
      assert Enum.all?(codes, &(&1 =~ ~r/^[a-z2-7]{5}-[a-z2-7]{5}$/))
      assert length(totp.recovery_codes) == 10
      stored = Enum.map(totp.recovery_codes, & &1.hashed_code)
      refute Enum.any?(codes, &(&1 in stored))
      refute Enum.any?(codes, &(String.replace(&1, "-", "") in stored))
      assert Accounts.recovery_codes_left(totp) == 10

      assert {:error, :already_enabled} = Accounts.begin_two_factor_setup(user)
      assert_email_sent(subject: "Two-step login is on for your M3Hungry account")
    end
  end

  describe "verify_two_factor/2" do
    test "accepts the previous step for clock drift" do
      user = user_fixture()
      {totp, _} = enable(user)
      previous = code(totp.secret, System.os_time(:second) - 30)

      # The setup code used the current step; the previous one is older, so it
      # counts as already used. A fresh user with no use yet takes it.
      other = user_fixture()
      {:ok, other_totp} = Accounts.begin_two_factor_setup(other)

      Repo.update!(
        Ecto.Changeset.change(other_totp,
          confirmed_at: DateTime.utc_now() |> DateTime.truncate(:second)
        )
      )

      assert :ok =
               Accounts.verify_two_factor(
                 other,
                 code(other_totp.secret, System.os_time(:second) - 30)
               )

      assert {:error, :invalid_code} = Accounts.verify_two_factor(user, previous)
    end

    test "the same step is not accepted twice" do
      user = user_fixture()
      {totp, _} = enable(user)
      # The setup used the current step already.
      assert {:error, :invalid_code} = Accounts.verify_two_factor(user, code(totp.secret))

      Repo.update!(Ecto.Changeset.change(totp, last_used_at: ~U[2020-01-01 00:00:00Z]))
      assert :ok = Accounts.verify_two_factor(user, code(totp.secret))
      assert {:error, :invalid_code} = Accounts.verify_two_factor(user, code(totp.secret))
    end

    test "a recovery code works once, typed any way" do
      user = user_fixture()
      {_totp, [first | _]} = enable(user)

      assert {:ok, :recovery_code} =
               Accounts.verify_two_factor(user, " " <> String.upcase(first) <> " ")

      assert {:error, :invalid_code} = Accounts.verify_two_factor(user, first)
      assert Accounts.recovery_codes_left(Accounts.get_two_factor(user)) == 9
    end

    test "the 6th attempt in 10 minutes is refused" do
      user = user_fixture()
      enable(user)

      # `enable` spent one attempt on the confirm.
      for _ <- 1..4, do: assert({:error, :invalid_code} = Accounts.verify_two_factor(user, "1"))
      assert {:error, :rate_limited} = Accounts.verify_two_factor(user, "1")
    end

    test "is refused when two-step login is off" do
      user = user_fixture()
      {:ok, totp} = Accounts.begin_two_factor_setup(user)
      assert {:error, :invalid_code} = Accounts.verify_two_factor(user, code(totp.secret))
    end
  end

  describe "disable_two_factor/2" do
    test "needs a valid code" do
      user = user_fixture()
      {_totp, [recovery | _]} = enable(user)

      assert {:error, :invalid_code} = Accounts.disable_two_factor(user, "nope")
      assert Accounts.two_factor_enabled?(user)

      assert_email_sent(subject: "Two-step login is on for your M3Hungry account")
      assert :ok = Accounts.disable_two_factor(user, recovery)
      refute Accounts.two_factor_enabled?(user)
      assert Accounts.get_two_factor(user) == nil
      assert_email_sent(subject: "Two-step login is off for your M3Hungry account")
    end
  end

  test "the emails follow the account language" do
    user = user_fixture()

    {:ok, _} =
      user.id
      |> Accounts.get_user_profile_by_user_id()
      |> Accounts.update_user_profile(%{language_preference: "el"})

    {:ok, email} = Accounts.UserNotifier.deliver_two_factor_changed(user, :enabled)
    assert email.subject =~ "Η σύνδεση δύο βημάτων ενεργοποιήθηκε"
    assert email.text_body =~ "Αν δεν το κάνατε εσείς"
    assert email.html_body =~ "/users/settings#two-factor"

    other = user_fixture()
    {:ok, email} = Accounts.UserNotifier.deliver_two_factor_changed(other, :disabled)
    assert email.subject == "Two-step login is off for your M3Hungry account"
    assert email.text_body =~ "If this wasn't you, secure your account now"
  end

  test "deleting the user deletes the secret" do
    user = user_fixture()
    enable(user)
    {:ok, _} = Accounts.delete_user(user)
    assert Repo.aggregate(from(t in UserTotp, where: t.user_id == ^user.id), :count) == 0
  end
end
