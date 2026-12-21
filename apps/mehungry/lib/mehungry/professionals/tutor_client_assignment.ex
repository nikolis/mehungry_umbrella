defmodule Mehungry.Professionals.TutorClientAssignment do
  use Ecto.Schema
  import Ecto.Changeset

  schema "tutor_client_assignments" do
    belongs_to :professional, Mehungry.Accounts.User
    belongs_to :client, Mehungry.Accounts.User
    # Last "nothing logged for a while" email to the client (D-7). Set only by
    # `Professionals.claim_logging_nudge/1`.
    field :logging_nudge_sent_at, :utc_datetime

    timestamps()
  end

  def changeset(assignment, attrs) do
    assignment
    |> cast(attrs, [:professional_id, :client_id])
    |> validate_required([:professional_id, :client_id])
    |> unique_constraint(:client_id)
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:client_id)
  end
end
