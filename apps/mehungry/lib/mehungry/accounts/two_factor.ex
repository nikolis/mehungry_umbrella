defmodule Mehungry.Accounts.TwoFactor do
  @moduledoc """
  Optional two-step login with an authenticator app (TOTP, outside review D-9).

  Any account can turn it on; nobody is forced to. Setup makes an unconfirmed
  `Mehungry.Accounts.UserTotp` row; the first right code confirms it and hands
  back ten one-time recovery codes (stored only as SHA-256 hashes). From then
  on every browser login (`MehungryWeb.UserAuth.log_in_user/4`) and every
  mobile password/OAuth login asks for a code before a session is issued.

  Code checks are limited to 5 per account per 10 minutes by
  `Mehungry.RateLimit` — a per-node Cachex counter, so with N app machines the
  real limit is about 5 × N.
  """

  import Ecto.Query

  alias Mehungry.Accounts.{UserNotifier, UserTotp}
  alias Mehungry.{RateLimit, Repo}

  @issuer "M3Hungry"
  @recovery_code_count 10
  @attempt_limit 5
  @attempt_window_ms 600_000
  @period 30

  @doc "Whether two-step login is on (a confirmed secret exists)."
  def two_factor_enabled?(nil), do: false

  def two_factor_enabled?(user) do
    user_id = user_id(user)

    from(t in UserTotp, where: t.user_id == ^user_id and not is_nil(t.confirmed_at))
    |> Repo.exists?()
  end

  @doc "The user's TOTP row (confirmed or a setup in progress), or nil."
  def get_two_factor(user), do: Repo.get_by(UserTotp, user_id: user_id(user))

  @doc """
  Starts (or resumes) setup: returns the unconfirmed row, making one with a new
  secret when there is none. `{:error, :already_enabled}` when it is on.
  """
  def begin_two_factor_setup(user) do
    case get_two_factor(user) do
      %UserTotp{confirmed_at: nil} = totp ->
        {:ok, totp}

      %UserTotp{} ->
        {:error, :already_enabled}

      nil ->
        %UserTotp{user_id: user_id(user)}
        |> UserTotp.setup_changeset(%{secret: NimbleTOTP.secret()})
        |> Repo.insert()
    end
  end

  @doc "The `otpauth://` URI an authenticator app scans."
  def two_factor_otpauth_uri(user, %UserTotp{secret: secret}) do
    NimbleTOTP.otpauth_uri("#{@issuer}:#{user.email}", secret, issuer: @issuer)
  end

  @doc "The secret as grouped base32, for typing into an app by hand."
  def two_factor_manual_key(%UserTotp{secret: secret}) do
    secret
    |> Base.encode32(padding: false)
    |> String.graphemes()
    |> Enum.chunk_every(4)
    |> Enum.map_join(" ", &Enum.join/1)
  end

  @doc "How many recovery codes are still unused."
  def recovery_codes_left(%UserTotp{recovery_codes: codes}),
    do: Enum.count(codes, &is_nil(&1.used_at))

  def recovery_codes_left(_), do: 0

  @doc """
  Confirms setup with a code from the app. On success two-step login is on and
  the ten plain recovery codes are returned — the only time they exist in
  plain text. Sends the "turned on" email.
  """
  def confirm_two_factor(user, code) do
    with :ok <- rate_limit(user),
         {:ok, plain} <- Repo.transaction(fn -> confirm_locked(user, normalize(code)) end) do
      UserNotifier.deliver_two_factor_changed(user, :enabled)
      {:ok, plain}
    end
  end

  # Under a row lock, so a double-submitted form cannot turn it on twice and
  # show recovery codes that a second request has already replaced.
  defp confirm_locked(user, code) do
    user_id = user_id(user)

    totp =
      from(t in UserTotp, where: t.user_id == ^user_id, lock: "FOR UPDATE")
      |> Repo.one()

    now = now()

    case totp do
      nil ->
        Repo.rollback(:not_started)

      %UserTotp{confirmed_at: %DateTime{}} ->
        Repo.rollback(:already_enabled)

      %UserTotp{} ->
        case match_totp(totp.secret, code, nil, now) do
          {:ok, used_at} ->
            plain = Enum.map(1..@recovery_code_count, fn _ -> new_recovery_code() end)

            totp
            |> Ecto.Changeset.change(confirmed_at: now, last_used_at: used_at)
            |> Ecto.Changeset.put_embed(
              :recovery_codes,
              Enum.map(plain, &%UserTotp.RecoveryCode{hashed_code: hash(&1)})
            )
            |> Repo.update!()

            plain

          :error ->
            Repo.rollback(:invalid_code)
        end
    end
  end

  @doc """
  Checks a login code: a six-digit code from the app (current or previous
  30-second step, never one already used) or an unused recovery code (spent
  on use). Runs under a row lock so two requests cannot both pass with one
  code.

  Returns `:ok`, `{:ok, :recovery_code}`, `{:error, :invalid_code}` or
  `{:error, :rate_limited}`.
  """
  def verify_two_factor(user, code) do
    with :ok <- rate_limit(user) do
      code = normalize(code)
      user_id = user_id(user)

      Repo.transaction(fn ->
        totp =
          from(t in UserTotp,
            where: t.user_id == ^user_id and not is_nil(t.confirmed_at),
            lock: "FOR UPDATE"
          )
          |> Repo.one()

        case totp && check(totp, code) do
          {:totp, used_at} ->
            totp |> Ecto.Changeset.change(last_used_at: used_at) |> Repo.update!()
            :ok

          {:recovery, codes} ->
            totp
            |> Ecto.Changeset.change()
            |> Ecto.Changeset.put_embed(:recovery_codes, codes)
            |> Repo.update!()

            {:ok, :recovery_code}

          _ ->
            Repo.rollback(:invalid_code)
        end
      end)
      |> case do
        {:ok, result} -> result
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @doc """
  Turns two-step login off; a valid code (or recovery code) is needed. Sends
  the "turned off" email.
  """
  def disable_two_factor(user, code) do
    case verify_two_factor(user, code) do
      ok when ok in [:ok, {:ok, :recovery_code}] ->
        from(t in UserTotp, where: t.user_id == ^user_id(user)) |> Repo.delete_all()
        UserNotifier.deliver_two_factor_changed(user, :disabled)
        :ok

      error ->
        error
    end
  end

  # ── internals ────────────────────────────────────────────────────────────

  defp check(totp, code) do
    if code =~ ~r/^\d{6}$/ do
      case match_totp(totp.secret, code, totp.last_used_at, now()) do
        {:ok, used_at} -> {:totp, used_at}
        :error -> nil
      end
    else
      check_recovery(totp.recovery_codes, code)
    end
  end

  # The current step, else the previous one (clock drift). `used_at` is the
  # time of the matched step, so a code of the previous step does not block the
  # current one, while `since:` refuses any step at or before the last used.
  defp match_totp(secret, code, since, now) do
    Enum.find_value([now, DateTime.add(now, -@period, :second)], :error, fn time ->
      if NimbleTOTP.valid?(secret, code, time: time, since: since), do: {:ok, time}
    end)
  end

  defp check_recovery(codes, code) do
    hashed = hash(code)

    case Enum.find(
           codes,
           &(is_nil(&1.used_at) and Plug.Crypto.secure_compare(&1.hashed_code, hashed))
         ) do
      nil ->
        nil

      match ->
        {:recovery,
         Enum.map(codes, fn c ->
           if c.id == match.id, do: Ecto.Changeset.change(c, used_at: now()), else: c
         end)}
    end
  end

  defp rate_limit(user),
    do: RateLimit.hit("two_factor:#{user_id(user)}", @attempt_limit, @attempt_window_ms)

  defp new_recovery_code do
    <<a::binary-size(5), b::binary-size(5), _::binary>> =
      :crypto.strong_rand_bytes(10) |> Base.encode32(case: :lower, padding: false)

    a <> "-" <> b
  end

  defp normalize(code) when is_binary(code) do
    code |> String.trim() |> String.replace([" ", "-"], "") |> String.downcase()
  end

  defp normalize(_), do: ""

  defp hash(code), do: :crypto.hash(:sha256, normalize(code)) |> Base.encode16(case: :lower)

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  defp user_id(%{id: id}), do: id
  defp user_id(id) when is_integer(id), do: id
end
