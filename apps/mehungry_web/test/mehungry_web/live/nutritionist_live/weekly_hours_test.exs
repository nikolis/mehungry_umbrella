defmodule MehungryWeb.NutritionistLive.WeeklyHoursTest do
  use ExUnit.Case, async: true

  alias Mehungry.Professionals.ProfessionalAvailability
  alias MehungryWeb.NutritionistLive.WeeklyHours

  defp row(dow, from, to),
    do: %ProfessionalAvailability{day_of_week: dow, start_time: from, end_time: to}

  test "from_rows groups windows per day; days without rows are off" do
    model =
      WeeklyHours.from_rows([
        row(1, ~T[17:00:00], ~T[21:00:00]),
        row(1, ~T[09:00:00], ~T[14:00:00])
      ])

    assert model[1] == %{
             enabled: true,
             windows: [%{start: "09:00", end: "14:00"}, %{start: "17:00", end: "21:00"}]
           }

    assert %{enabled: false, windows: [_]} = model[0]
    assert map_size(model) == 7
  end

  test "merge_params folds in submitted values and keeps a disabled day's windows" do
    model = WeeklyHours.from_rows([row(1, ~T[09:00:00], ~T[14:00:00])])

    params = %{
      "1" => %{
        "enabled" => "true",
        "windows" => %{
          "1" => %{"start" => "17:00", "end" => "21:00"},
          "0" => %{"start" => "08:00", "end" => "13:00"}
        }
      },
      # Off: its selects are disabled, so only the flag arrives.
      "2" => %{"enabled" => "false"}
    }

    merged = WeeklyHours.merge_params(model, params)

    assert merged[1].windows == [%{start: "08:00", end: "13:00"}, %{start: "17:00", end: "21:00"}]
    assert merged[2] == %{model[2] | enabled: false}
  end

  test "add_window adds an evening block; remove_window keeps at least one" do
    model = WeeklyHours.from_rows([row(1, ~T[09:00:00], ~T[14:00:00])])

    model = WeeklyHours.add_window(model, 1)
    assert List.last(model[1].windows) == %{start: "17:00", end: "21:00"}

    model = WeeklyHours.remove_window(model, 1, 1)
    assert model[1].windows == [%{start: "09:00", end: "14:00"}]
    assert WeeklyHours.remove_window(model, 1, 0) == model
  end

  test "errors flags reversed and overlapping windows on days that are on" do
    model = %{
      1 => %{enabled: true, windows: [%{start: "10:00", end: "09:00"}]},
      2 => %{
        enabled: true,
        windows: [%{start: "09:00", end: "14:00"}, %{start: "13:00", end: "18:00"}]
      },
      3 => %{enabled: false, windows: [%{start: "10:00", end: "09:00"}]},
      4 => %{
        enabled: true,
        windows: [%{start: "09:00", end: "14:00"}, %{start: "14:00", end: "18:00"}]
      }
    }

    errors = WeeklyHours.errors(model)
    assert Map.keys(errors) |> Enum.sort() == [1, 2]
  end

  test "to_rows stores every window of the days that are on" do
    model = %{
      1 => %{
        enabled: true,
        windows: [%{start: "09:00", end: "14:00"}, %{start: "17:00", end: "21:00"}]
      },
      2 => %{enabled: false, windows: [%{start: "09:00", end: "17:00"}]}
    }

    assert WeeklyHours.to_rows(model) == [
             %{day_of_week: 1, start_time: ~T[09:00:00], end_time: ~T[14:00:00]},
             %{day_of_week: 1, start_time: ~T[17:00:00], end_time: ~T[21:00:00]}
           ]
  end

  test "time options run 06:00–22:00 in 15-minute steps and keep an out-of-range saved time" do
    options = WeeklyHours.time_options()
    assert hd(options) == "06:00"
    assert List.last(options) == "22:00"
    assert length(options) == 65
    assert "23:00" in WeeklyHours.time_options(["23:00"])
  end
end
