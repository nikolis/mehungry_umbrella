defmodule Mehungry.Professionals.ClientJoinInvitation do
  @moduledoc """
  An invitation to someone who had no account: the nutritionist typed their
  email, a login-less managed client (`client`) was created for them and a
  claim link emailed (`Professionals.onboard_client_by_email/4`). Pending while
  that account is unclaimed. Kept apart from `TutorInvitation`, which connects
  an existing account and has its own accept/decline flow.

  `email` is the address the nutritionist typed; it is shown back only to them.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "client_join_invitations" do
    field :email, :string
    # Set when the nutritionist sent their questionnaire with the invitation (D-6).
    field :questionnaire_requested_at, :utc_datetime

    belongs_to :professional, Mehungry.Accounts.User
    belongs_to :client, Mehungry.Accounts.User

    timestamps()
  end

  def changeset(invitation, attrs) do
    invitation
    |> cast(attrs, [:professional_id, :client_id, :email, :questionnaire_requested_at])
    |> validate_required([:professional_id, :client_id, :email])
    |> unique_constraint(:client_id)
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:client_id)
  end
end
