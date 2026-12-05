defmodule Mehungry.Professionals.Appointment do
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(requested accepted declined cancelled no_show)
  @modalities ~w(in_person online)

  def statuses, do: @statuses

  @doc "Where an appointment happens: `\"in_person\"` (the office) or `\"online\"` (a video call)."
  def modalities, do: @modalities

  @doc """
  The appointment's modality: the stored one, else `"online"` when it carries a
  meeting link (rows from before the field existed), else nil (unknown).
  """
  def modality(%__MODULE__{modality: m}) when m in @modalities, do: m

  def modality(%__MODULE__{meeting_url: url}) when is_binary(url) and url != "",
    do: "online"

  def modality(_), do: nil

  schema "professional_appointments" do
    field(:scheduled_at, :naive_datetime)
    field(:ends_at, :naive_datetime)
    field(:title, :string)
    field(:notes, :string)
    field(:external_client_name, :string)
    field(:status, :string, default: "requested")
    field(:meeting_url, :string)
    # "in_person" | "online" (P2-09); nil on older rows — read via modality/1.
    field(:modality, :string)
    field(:google_event_id, :string)
    # Set by AppointmentReminderWorker; cleared when the time changes.
    field(:reminder_sent_at, :utc_datetime)

    belongs_to(:professional, Mehungry.Accounts.User)
    belongs_to(:client, Mehungry.Accounts.User)

    belongs_to(:service, Mehungry.Professionals.ProfessionalService,
      foreign_key: :professional_service_id
    )

    has_one(:payment, Mehungry.Professionals.AppointmentPayment)

    timestamps()
  end

  def changeset(appointment, attrs) do
    appointment
    |> cast(attrs, [
      :professional_id,
      :client_id,
      :professional_service_id,
      :external_client_name,
      :scheduled_at,
      :ends_at,
      :title,
      :notes,
      :status,
      :meeting_url,
      :modality,
      :google_event_id
    ])
    |> validate_required([:professional_id, :scheduled_at, :title])
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:modality, @modalities)
    |> validate_client_present()
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:client_id)
    |> foreign_key_constraint(:professional_service_id)
    |> unique_constraint(:scheduled_at,
      name: :professional_appointments_active_slot_unique,
      message: "is no longer available"
    )
  end

  @doc "Changeset for a status transition (accept/decline/cancel), optionally attaching a meeting URL."
  def status_changeset(appointment, attrs) do
    appointment
    |> cast(attrs, [:status, :meeting_url])
    |> validate_required([:status])
    |> validate_inclusion(:status, @statuses)
  end

  defp validate_client_present(changeset) do
    client_id = get_field(changeset, :client_id)
    external = get_field(changeset, :external_client_name)

    if is_nil(client_id) and (is_nil(external) or String.trim(external) == "") do
      add_error(changeset, :client_id, "must select a client or provide an external client name")
    else
      changeset
    end
  end
end
