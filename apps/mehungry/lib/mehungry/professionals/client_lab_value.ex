defmodule Mehungry.Professionals.ClientLabValue do
  @moduledoc """
  One lab reading on a client file (outside review D-2): a marker from
  `Mehungry.Professionals.LabMarkers`, its value in the marker's fixed unit,
  the date it was measured and, optionally, the visit it was recorded at.

  The ids, the marker, the unit and the visit are set by
  `Mehungry.Professionals.ClientLabs` only — the form gives the value and the
  date. The unit always comes from the marker, never from the request.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Accounts.User
  alias Mehungry.Professionals.{ConsultationNote, DecimalComma, LabMarkers, ProfessionalClient}

  schema "professional_client_lab_values" do
    field :marker, :string
    field :value, :float
    field :unit, :string
    field :measured_on, :date

    belongs_to :professional_client, ProfessionalClient
    belongs_to :professional, User
    belongs_to :consultation_note, ConsultationNote

    timestamps(type: :utc_datetime)
  end

  @doc """
  Casts `value` (a decimal comma is accepted) and `measured_on`. Errors carry a
  structured `:reason` (`{:out_of_range, min, max}`, `:future_date`) where Ecto
  has none of its own.
  """
  def changeset(lab_value, attrs) do
    attrs = DecimalComma.normalize(attrs, [:value])

    lab_value
    |> cast(attrs, [:value, :measured_on])
    |> validate_required([:marker, :unit, :value, :measured_on])
    |> validate_marker()
    |> validate_bounds()
    |> validate_not_future()
    |> foreign_key_constraint(:professional_client_id)
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:consultation_note_id)
  end

  # The marker is set on the struct, so `validate_inclusion/3` (changes only)
  # would never see it.
  defp validate_marker(changeset) do
    marker = get_field(changeset, :marker)

    if is_nil(marker) or marker in LabMarkers.keys(),
      do: changeset,
      else: add_error(changeset, :marker, "is invalid", reason: :unknown_marker)
  end

  defp validate_bounds(changeset) do
    with %{min: min, max: max} <- LabMarkers.get(get_field(changeset, :marker)),
         value when is_number(value) <- get_change(changeset, :value),
         true <- value < min or value > max do
      add_error(changeset, :value, "is out of range", reason: {:out_of_range, min, max})
    else
      _ -> changeset
    end
  end

  # Tomorrow is allowed: a reading typed late in the evening on a practice
  # clock ahead of UTC.
  defp validate_not_future(changeset) do
    case get_field(changeset, :measured_on) do
      %Date{} = date ->
        if Date.compare(date, Date.add(Date.utc_today(), 1)) == :gt,
          do: add_error(changeset, :measured_on, "is in the future", reason: :future_date),
          else: changeset

      _ ->
        changeset
    end
  end
end
