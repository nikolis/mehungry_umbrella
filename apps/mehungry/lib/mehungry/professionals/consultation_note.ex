defmodule Mehungry.Professionals.ConsultationNote do
  @moduledoc """
  A clinical progress note recorded for a completed visit of a
  `ProfessionalClient`. Distinct from `Appointment` (which handles the booking
  lifecycle) — a note may optionally reference a booked appointment.

  `visit_number` is intentionally not unique: real-world histories skip and
  repeat numbers.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @modalities ~w(in_person phone online)

  def modalities, do: @modalities

  schema "consultation_notes" do
    field :visit_number, :integer
    field :visit_date, :date
    field :modality, :string, default: "in_person"
    field :body, :string
    field :todo, :string
    field :weight_kg, :float
    field :body_fat_percentage, :float
    field :waist_cm, :float
    field :muscle_mass_kg, :float
    field :hands_cm, :float
    field :glutes_cm, :float
    field :feet_cm, :float
    # Standard circumference sites (P2-06). Hip is `glutes_cm`; hands/feet are
    # kept for the readings already taken but no longer offered.
    field :arm_cm, :float
    field :thigh_cm, :float
    field :calf_cm, :float
    # Blood pressure in mmHg (6-H).
    field :bp_systolic, :integer
    field :bp_diastolic, :integer
    field :bmi, :float
    field :bmr_kcal, :integer
    field :details, :map, default: %{}

    belongs_to :professional_client, Mehungry.Professionals.ProfessionalClient
    belongs_to :appointment, Mehungry.Professionals.Appointment

    timestamps()
  end

  @decimal_fields [
    :weight_kg,
    :body_fat_percentage,
    :waist_cm,
    :muscle_mass_kg,
    :hands_cm,
    :glutes_cm,
    :feet_cm,
    :arm_cm,
    :thigh_cm,
    :calf_cm,
    :bmi
  ]

  @doc """
  New visit: the only changeset that sets the owning file
  (`professional_client_id`). Callers set it on the server.
  """
  def create_changeset(note, attrs) do
    note
    |> cast(attrs, [:professional_client_id])
    |> changeset(attrs)
  end

  @doc """
  Edits a visit. Never casts `professional_client_id`, so a forged id in the
  visit form cannot move the note into another file (security worklist S1-04).
  """
  def changeset(note, attrs) do
    attrs = Mehungry.Professionals.DecimalComma.normalize(attrs, @decimal_fields)

    note
    |> cast(attrs, [
      :appointment_id,
      :visit_number,
      :visit_date,
      :modality,
      :body,
      :todo,
      :weight_kg,
      :body_fat_percentage,
      :waist_cm,
      :muscle_mass_kg,
      :hands_cm,
      :glutes_cm,
      :feet_cm,
      :arm_cm,
      :thigh_cm,
      :calf_cm,
      :bp_systolic,
      :bp_diastolic,
      :bmi,
      :bmr_kcal,
      :details
    ])
    |> validate_required([:professional_client_id])
    |> validate_inclusion(:modality, @modalities)
    # The same plausible ranges as the intake (5-A): a weight of 7500 would
    # otherwise land in the progress chart.
    |> validate_number(:weight_kg,
      greater_than_or_equal_to: Mehungry.Professionals.Anthropometrics.min_weight_kg(),
      less_than_or_equal_to: Mehungry.Professionals.Anthropometrics.max_weight_kg(),
      message: Mehungry.Professionals.Anthropometrics.weight_range_message()
    )
    |> validate_number(:body_fat_percentage,
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: 100
    )
    |> validate_number(:muscle_mass_kg,
      greater_than: 0,
      less_than_or_equal_to: Mehungry.Professionals.Anthropometrics.max_weight_kg(),
      message: Mehungry.Professionals.Anthropometrics.weight_range_message()
    )
    |> validate_circumferences()
    |> validate_blood_pressure()
    |> validate_not_future(:visit_date)
    |> foreign_key_constraint(:professional_client_id)
    |> foreign_key_constraint(:appointment_id)
  end

  # Blood pressure in mmHg, within what a cuff reads, systolic above diastolic
  # (the two typed the wrong way round is the usual slip).
  defp validate_blood_pressure(changeset) do
    changeset =
      changeset
      |> validate_number(:bp_systolic,
        greater_than_or_equal_to: 60,
        less_than_or_equal_to: 260,
        message: "enter the systolic (upper) value in mmHg"
      )
      |> validate_number(:bp_diastolic,
        greater_than_or_equal_to: 30,
        less_than_or_equal_to: 160,
        message: "enter the diastolic (lower) value in mmHg"
      )

    case {get_field(changeset, :bp_systolic), get_field(changeset, :bp_diastolic)} do
      {sys, dia} when is_integer(sys) and is_integer(dia) and sys <= dia ->
        add_error(changeset, :bp_diastolic, "must be lower than the systolic value")

      _ ->
        changeset
    end
  end

  # Body circumferences in cm: above zero and below 300 (a value typed in mm
  # or with a slipped digit is refused rather than charted).
  defp validate_circumferences(changeset) do
    Enum.reduce(~w(waist_cm hands_cm glutes_cm feet_cm arm_cm thigh_cm calf_cm)a, changeset, fn f,
                                                                                                acc ->
      validate_number(acc, f, greater_than: 0, less_than: 300, message: "enter it in cm")
    end)
  end

  # A visit records a meeting that has happened. Core has no timezone, so it
  # allows one day of slack past the UTC date (a visit dated "today" in Athens
  # can be tomorrow in UTC); the screens apply the exact rule against the
  # nutritionist's local day.
  defp validate_not_future(changeset, field) do
    validate_change(changeset, field, fn ^field, date ->
      if Date.compare(date, Date.add(Date.utc_today(), 1)) == :gt,
        do: [{field, "can't be in the future"}],
        else: []
    end)
  end
end
