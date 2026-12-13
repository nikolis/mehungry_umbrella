defmodule Mehungry.Professionals.ConsultationNoteTest do
  use ExUnit.Case, async: true

  alias Mehungry.Professionals.ConsultationNote

  defp changeset(visit_date),
    do:
      ConsultationNote.create_changeset(%ConsultationNote{}, %{
        professional_client_id: 1,
        visit_date: visit_date
      })

  describe "visit_date" do
    test "today and past dates are accepted" do
      assert changeset(Date.utc_today()).valid?
      assert changeset(~D[2025-03-01]).valid?
    end

    # One day of slack: "today" in Athens can already be tomorrow's UTC date.
    test "tomorrow's UTC date is accepted" do
      assert changeset(Date.add(Date.utc_today(), 1)).valid?
    end

    test "a date further in the future is rejected" do
      cs = changeset(Date.add(Date.utc_today(), 2))
      refute cs.valid?
      assert {"can't be in the future", _} = cs.errors[:visit_date]
    end
  end
end
