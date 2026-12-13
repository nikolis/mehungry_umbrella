defmodule Mehungry.Professionals.DecimalCommaTest do
  @moduledoc "Worklist P2-01: a measurement typed with a decimal comma is accepted."
  use ExUnit.Case, async: true

  alias Mehungry.Professionals.{ClientIntake, ConsultationNote}

  test "a visit takes 77,3 kg as 77.3" do
    cs =
      ConsultationNote.create_changeset(%ConsultationNote{}, %{
        "weight_kg" => "77,3",
        "waist_cm" => "81.5"
      })

    assert Ecto.Changeset.get_change(cs, :weight_kg) == 77.3
    assert Ecto.Changeset.get_change(cs, :waist_cm) == 81.5
  end

  test "an intake takes 1,66 m; text fields keep their commas" do
    cs = ClientIntake.changeset(%ClientIntake{}, %{height_m: "1,66"})
    assert Ecto.Changeset.get_change(cs, :height_m) == 1.66

    assert Mehungry.Professionals.DecimalComma.normalize(%{"body" => "1,5"}, [:weight_kg]) ==
             %{"body" => "1,5"}
  end
end
