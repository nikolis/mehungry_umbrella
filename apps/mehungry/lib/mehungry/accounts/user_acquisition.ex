defmodule Mehungry.Accounts.UserAcquisition do
  @moduledoc """
  First-touch marketing attribution for one user: which campaign (UTM labels,
  ad click id) brought them in, captured on the first tagged landing and
  written once at sign-up. See `Mehungry.Accounts.Acquisition`.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @string_fields ~w(utm_source utm_medium utm_campaign utm_term utm_content
                    gclid gbraid wbraid fbclid landing_path referrer_host)a

  schema "user_acquisitions" do
    belongs_to :user, Mehungry.Accounts.User
    field :signup_method, :string
    field :utm_source, :string
    field :utm_medium, :string
    field :utm_campaign, :string
    field :utm_term, :string
    field :utm_content, :string
    field :gclid, :string
    field :gbraid, :string
    field :wbraid, :string
    field :fbclid, :string
    field :landing_path, :string
    field :referrer_host, :string
    field :first_seen_at, :utc_datetime

    timestamps()
  end

  def string_fields, do: @string_fields

  def changeset(acquisition, attrs) do
    acquisition
    |> cast(attrs, [:user_id, :signup_method, :first_seen_at | @string_fields])
    |> validate_required([:user_id, :signup_method])
    |> unique_constraint(:user_id)
    |> foreign_key_constraint(:user_id)
  end
end
