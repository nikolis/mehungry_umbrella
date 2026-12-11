defmodule MehungryWeb.NutritionistLive.WeekStatusTest do
  @moduledoc "Worklist 10-D: one week, one status, one clock."
  use MehungryWeb.ConnCase

  alias Mehungry.Professionals.Anthropometrics
  alias MehungryWeb.NutritionistLive.AiDraftStatus

  test "two visits on one date: the later one, whatever the list order" do
    intake = %{
      height_m: 1.70,
      weight_kg: 80.0,
      sex: "female",
      age: 40,
      assessed_on: ~D[2026-12-01],
      activity_level: "light",
      bmi: nil,
      bmr_kcal: nil,
      tdee_kcal: nil
    }

    v5 = %{
      visit_date: ~D[2026-12-11],
      visit_number: 5,
      weight_kg: 79.4,
      inserted_at: ~N[2026-12-11 09:00:00]
    }

    v6 = %{
      visit_date: ~D[2026-12-11],
      visit_number: 6,
      weight_kg: 78.6,
      inserted_at: ~N[2026-12-11 10:00:00]
    }

    assert Anthropometrics.current(intake, [v5, v6], ~D[2026-12-12]).weight_kg == 78.6
    assert Anthropometrics.current(intake, [v6, v5], ~D[2026-12-12]).weight_kg == 78.6
  end

  test "a failed draft shows on its own week; a running one everywhere" do
    failed = %{state: :failed, week: ~D[2026-12-21]}
    assert AiDraftStatus.for_week?(failed, ~D[2026-12-21])
    refute AiDraftStatus.for_week?(failed, ~D[2026-12-14])
    assert AiDraftStatus.for_week?(%{state: :running}, ~D[2026-12-14])
    refute AiDraftStatus.for_week?(nil, ~D[2026-12-14])
  end

  test "a client's country gives their clock" do
    assert Mehungry.Time.country_zone("gr") == "Europe/Athens"
    assert Mehungry.Time.country_zone("US") == nil
  end
end
