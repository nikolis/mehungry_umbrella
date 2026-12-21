defmodule Mehungry.Accounts.UserTotp do
  @moduledoc """
  A user's authenticator-app secret for two-step login (outside review D-9).

  Two-step login is on only when `confirmed_at` is set; an unconfirmed row is a
  setup in progress. The secret is stored as is (redacted from inspect and
  never shown again after setup). Recovery codes are stored only as SHA-256
  hashes. See `Mehungry.Accounts.TwoFactor`.
  """

  use Ecto.Schema
  import Ecto.Changeset

  schema "user_totps" do
    field :secret, :binary, redact: true
    field :confirmed_at, :utc_datetime
    field :last_used_at, :utc_datetime

    embeds_many :recovery_codes, RecoveryCode, on_replace: :delete do
      field :hashed_code, :string, redact: true
      field :used_at, :utc_datetime
    end

    belongs_to :user, Mehungry.Accounts.User

    timestamps(type: :utc_datetime)
  end

  @doc false
  def setup_changeset(totp, attrs) do
    totp
    |> cast(attrs, [:secret])
    |> validate_required([:secret])
    |> unique_constraint(:user_id)
  end
end
