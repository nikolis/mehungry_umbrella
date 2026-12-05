defmodule Mehungry.Professionals.BlockedDate do
  @moduledoc """
  A nutritionist's days off — a holiday, leave, a conference — as an inclusive
  date range `[starts_on, ends_on]` on their own calendar. No booking slots are
  offered on those dates (`Professionals.available_slots/4`). Public holidays
  are not stored here; `Professionals.Holidays` computes them.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "professional_blocked_dates" do
    field :starts_on, :date
    field :ends_on, :date
    field :reason, :string

    belongs_to :professional, Mehungry.Accounts.User

    timestamps()
  end

  def changeset(blocked, attrs) do
    blocked
    |> cast(attrs, [:professional_id, :starts_on, :ends_on, :reason])
    |> default_ends_on()
    |> validate_required([:professional_id, :starts_on, :ends_on])
    |> validate_length(:reason, max: 120)
    |> validate_order()
    |> check_constraint(:ends_on, name: :ends_on_not_before_starts_on)
    |> foreign_key_constraint(:professional_id)
  end

  # A single day off: leaving "to" empty means just that day.
  defp default_ends_on(changeset) do
    if is_nil(get_field(changeset, :ends_on)) and get_field(changeset, :starts_on),
      do: put_change(changeset, :ends_on, get_field(changeset, :starts_on)),
      else: changeset
  end

  defp validate_order(changeset) do
    with %Date{} = from <- get_field(changeset, :starts_on),
         %Date{} = to <- get_field(changeset, :ends_on),
         :lt <- Date.compare(to, from) do
      add_error(changeset, :ends_on, "must be on or after the first day")
    else
      _ -> changeset
    end
  end
end
