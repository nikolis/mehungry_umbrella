defmodule Mehungry.Professionals.ProfessionalClient do
  @moduledoc """
  A nutritionist-owned client file ("patient record").

  Like `TutorClientAssignment`, a `ProfessionalClient` is always anchored to a
  registered platform `User` (`user_id`) — a record is **never headless**. On
  top of that association it holds the client's dietary-history PII directly
  (name, contact, anthropometrics, consultation notes).
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Professionals.{ClientIntake, ConsultationNote, ClientCondition}

  schema "professional_clients" do
    field(:full_name, :string)
    field(:date_of_birth, :date)
    field(:email, :string)
    field(:phone, :string)
    field(:address, :string)
    field(:postal_code, :string)
    field(:work_schedule, :string)

    # Past clients (P2-04). A file is "past" when there is no live connection
    # between its nutritionist and client; these only record when that started
    # and whether the client asked for deletion. Set by `Professionals`, never cast.
    field(:archived_at, :utc_datetime)
    field(:deletion_requested_at, :utc_datetime)

    # A clinical dietary phase AI drafts must respect (P2-05), see
    # `Mehungry.Professionals.DietaryPhase`; nil when none applies.
    field(:dietary_phase, :string)
    # Daily exchanges per group (`Mehungry.Food.Exchanges`), e.g. %{"starch" => 6.0}.
    field(:exchange_plan, :map, default: %{})

    # Filled by `list_past_clients/1` and `past_files_for_client/1`.
    field(:last_visit, :date, virtual: true)
    field(:nutritionist_name, :string, virtual: true)

    belongs_to(:professional, Mehungry.Accounts.User)
    belongs_to(:user, Mehungry.Accounts.User)

    has_many(:intakes, ClientIntake)
    has_many(:consultation_notes, ConsultationNote)

    # Structured links to existing Health.Condition entities (nutritionist-only).
    has_many(:client_conditions, ClientCondition)
    many_to_many(:conditions, Mehungry.Health.Condition, join_through: ClientCondition)

    timestamps()
  end

  def changeset(client, attrs) do
    client
    |> cast(attrs, [
      :professional_id,
      :user_id,
      :full_name,
      :date_of_birth,
      :email,
      :phone,
      :address,
      :postal_code,
      :work_schedule
    ])
    |> validate_required([:professional_id, :user_id, :full_name])
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:user_id)
  end
end
