defmodule Mehungry.Professionals.Appointment do
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(requested accepted declined cancelled no_show)
  @modalities ~w(in_person online)

  def statuses, do: @statuses

  @doc "Where an appointment happens: `\"in_person\"` (the office) or `\"online\"` (a video call)."
  def modalities, do: @modalities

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
    # Set by FollowUpRemindersWorker when the nutritionist was reminded to write
    # this session's visit note (D-7); cleared when the time changes.
    field(:note_reminder_sent_at, :utc_datetime)
    # Last "no payment on record" email the nutritionist sent the client for
    # this session (C-6). Set only by `PracticePayments.send_reminder/2`.
    field(:payment_reminder_sent_at, :utc_datetime)

    # A payment taken at the practice (6-F), set only through
    # `practice_payment_changeset/2`. Method: cash | card | transfer | free.
    field(:practice_amount_cents, :integer)
    field(:practice_payment_method, :string)
    field(:practice_paid_at, :naive_datetime)

    # The client's own moves of this appointment (C-5): how many, and when the
    # last one was. Not in `changeset/2`: set only by
    # `Professionals.reschedule_appointment_by_client/3`.
    field(:client_reschedule_count, :integer, default: 0)
    field(:client_rescheduled_at, :naive_datetime)

    # The cancellation rule this booking was made under, in hours before the
    # session (D-12): everything back except the fee at `full` or more, half at
    # `half` or more. Nil on a row booked before the rule existed or by the
    # nutritionist → the platform rule. Not in `changeset/2`: set only by
    # `put_cancellation_rule/2` when a client books.
    field(:cancel_full_refund_hours, :integer)
    field(:cancel_half_refund_hours, :integer)

    belongs_to(:professional, Mehungry.Accounts.User)
    belongs_to(:client, Mehungry.Accounts.User)

    belongs_to(:service, Mehungry.Professionals.ProfessionalService,
      foreign_key: :professional_service_id
    )

    has_one(:payment, Mehungry.Professionals.AppointmentPayment)

    # The package this session is counted against (C-4). Not in `changeset/2`:
    # set only by `Mehungry.Professionals.ClientPackages`.
    belongs_to(:client_package, Mehungry.Professionals.ClientPackage)

    timestamps()
  end

  @practice_methods ~w(cash card transfer free)

  @doc "How a payment at the practice can be taken; `free` = no charge."
  def practice_methods, do: @practice_methods

  @doc """
  Records (paid) or clears (unpaid) a payment taken at the practice. `free`
  stores 0. Kept apart from `changeset/2` so a form for the session itself
  never touches the money.
  """
  def practice_payment_changeset(appointment, attrs) do
    appointment
    |> cast(attrs, [:practice_amount_cents, :practice_payment_method, :practice_paid_at])
    |> then(fn cs ->
      if get_field(cs, :practice_payment_method) == "free",
        do: put_change(cs, :practice_amount_cents, 0),
        else: cs
    end)
    |> validate_inclusion(:practice_payment_method, @practice_methods)
    |> validate_number(:practice_amount_cents,
      greater_than_or_equal_to: 0,
      less_than: 10_000_000
    )
    |> then(fn cs ->
      if get_field(cs, :practice_paid_at),
        do: validate_required(cs, [:practice_amount_cents, :practice_payment_method]),
        else: cs
    end)
  end

  @doc """
  The appointment's modality: the stored one, else `"online"` when it carries a
  meeting link (rows from before the field existed), else nil (unknown).
  """
  def modality(%__MODULE__{modality: m}) when m in @modalities, do: m

  def modality(%__MODULE__{meeting_url: url}) when is_binary(url) and url != "",
    do: "online"

  def modality(_), do: nil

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
    |> keep_length_on_move()
    |> validate_ends_after_start()
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:client_id)
    |> foreign_key_constraint(:professional_service_id)
    |> unique_constraint(:scheduled_at,
      name: :professional_appointments_active_slot_unique,
      message: "is no longer available"
    )
  end

  @doc """
  Copies a cancellation rule's hours onto a new booking
  (`Mehungry.Professionals.CancellationPolicy`), so it keeps them whatever the
  nutritionist chooses later.
  """
  def put_cancellation_rule(changeset, %{full_hours: full, half_hours: half}) do
    changeset
    |> put_change(:cancel_full_refund_hours, full)
    |> put_change(:cancel_half_refund_hours, half)
  end

  @doc "Changeset for a status transition (accept/decline/cancel), optionally attaching a meeting URL."
  def status_changeset(appointment, attrs) do
    appointment
    |> cast(attrs, [:status, :meeting_url])
    |> validate_required([:status])
    |> validate_inclusion(:status, @statuses)
    # Back to an active status (undoing a no-show) onto a time taken since.
    |> unique_constraint(:scheduled_at,
      name: :professional_appointments_active_slot_unique,
      message: "is no longer available"
    )
  end

  # Moving only the start of an existing session moves its end too, keeping the
  # length (a reschedule that sends just the new `scheduled_at`).
  defp keep_length_on_move(changeset) do
    old_start = changeset.data.scheduled_at
    old_end = changeset.data.ends_at

    with %NaiveDateTime{} = new_start <- get_change(changeset, :scheduled_at),
         nil <- get_change(changeset, :ends_at),
         %NaiveDateTime{} <- old_start,
         %NaiveDateTime{} <- old_end do
      put_change(
        changeset,
        :ends_at,
        NaiveDateTime.add(new_start, NaiveDateTime.diff(old_end, old_start))
      )
    else
      _ -> changeset
    end
  end

  # A session can't end before it starts (5-A — a manual appointment once saved
  # as 17:30–10:00).
  defp validate_ends_after_start(changeset) do
    starts = get_field(changeset, :scheduled_at)
    ends = get_field(changeset, :ends_at)

    if starts && ends && NaiveDateTime.compare(ends, starts) != :gt do
      add_error(changeset, :ends_at, "must be after the start time")
    else
      changeset
    end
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
