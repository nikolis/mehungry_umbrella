defmodule Mehungry.Professionals.CancellationPolicy do
  @moduledoc """
  The cancellation rule for sessions paid online (outside review D-12).

  A nutritionist picks one of a fixed set of rules on their profile
  (`professional_profiles.cancellation_policy`). A rule is two limits, in hours
  before the session:

    * `full_hours` or more before → the client gets everything back except the
      booking fee;
    * `half_hours` or more before (but under `full_hours`) → half;
    * under `half_hours`, or a no-show → nothing.

  The hours in force when a client books are copied onto the appointment
  (`cancel_full_refund_hours` / `cancel_half_refund_hours`), so a later change
  of the setting — or of a preset's numbers — never alters a booking already
  made. An appointment without that copy follows the platform rule (the
  `standard` one, read from config).

  Pure: plain maps, no database, and it never calls back into
  `Mehungry.Professionals`.
  """

  @keys ~w(flexible standard strict)
  @default_key "standard"

  # `standard` is not listed: its hours are the platform rule, read from config.
  # `strict` stops at 12h (not 24h) so the 24-hour reminder still arrives while
  # half is refundable.
  @presets %{
    "flexible" => {12, 2},
    "strict" => {48, 12}
  }

  @doc "The rules a nutritionist can choose from, mildest first."
  def keys, do: @keys

  @doc "The rule of a profile that never chose one."
  def default_key, do: @default_key

  @doc "The platform rule's first limit, in hours (config `:consultation_free_cancel_hours`)."
  def platform_full_hours,
    do: Application.get_env(:mehungry, :consultation_free_cancel_hours, 24)

  @doc "The platform rule's second limit, in hours (config `:consultation_partial_refund_hours`)."
  def platform_half_hours,
    do: Application.get_env(:mehungry, :consultation_partial_refund_hours, 4)

  @doc """
  The rule for a key: `%{key:, full_hours:, half_hours:}`. `"standard"`, an
  unknown key and nil all give the standard (platform) rule.
  """
  def rule(key) do
    case Map.get(@presets, key) do
      {full, half} ->
        %{key: key, full_hours: full, half_hours: half}

      nil ->
        %{key: @default_key, full_hours: platform_full_hours(), half_hours: platform_half_hours()}
    end
  end

  @doc "The rule a nutritionist's profile currently offers (nil profile → standard)."
  def for_profile(nil), do: rule(@default_key)
  def for_profile(profile), do: rule(Map.get(profile, :cancellation_policy))

  @doc """
  The rule a booking was made under: the hours stored on the appointment
  (`key: nil` — the booking keeps hours, not a name), else the platform rule.
  The one function the refund reads.
  """
  def for_appointment(appointment) do
    full = Map.get(appointment, :cancel_full_refund_hours)
    half = Map.get(appointment, :cancel_half_refund_hours)

    if is_integer(full) and is_integer(half),
      do: %{key: nil, full_hours: full, half_hours: half},
      else: rule(@default_key)
  end

  @doc """
  What a client cancellation refunds on a captured payment, in cents, under
  `rule` at `now`. The booking fee is never returned, and the half tier is
  capped at `amount − fee` so the nutritionist never pays for a late
  cancellation of a tiny booking.
  """
  def refund_cents(rule, amount_cents, fee_cents, scheduled_at, now) do
    keepable = max(amount_cents - fee_cents, 0)
    seconds = NaiveDateTime.diff(scheduled_at, now, :second)

    cond do
      seconds >= rule.full_hours * 3600 -> keepable
      seconds >= rule.half_hours * 3600 -> min(div(amount_cents, 2), keepable)
      true -> 0
    end
  end
end
