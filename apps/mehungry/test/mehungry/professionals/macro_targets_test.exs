defmodule Mehungry.Professionals.MacroTargetsTest do
  @moduledoc "The nutritionist's macro split for a client (outside review C-8)."
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.Professionals
  alias Mehungry.Professionals.{ClientIntake, MacroTargets}

  @split %{protein_pct: 25, carbs_pct: 45, fat_pct: 30}

  describe "split/1" do
    test "all three set → the split; none or some → nil" do
      assert MacroTargets.split(%{
               target_protein_pct: 25,
               target_carbs_pct: 45,
               target_fat_pct: 30
             }) == @split

      assert MacroTargets.split(%ClientIntake{}) == nil

      assert MacroTargets.split(%{
               target_protein_pct: 25,
               target_carbs_pct: nil,
               target_fat_pct: 30
             }) == nil

      assert MacroTargets.split(nil) == nil
    end
  end

  describe "daily/2" do
    test "grams at the aim of the calorie range, 4/4/9 kcal per gram" do
      band = %{min: 1620, max: 1980, aim: 1800, basis: :target}

      assert MacroTargets.daily(@split, band) == %{
               protein: %{pct: 25, g: 113},
               carbs: %{pct: 45, g: 203},
               fat: %{pct: 30, g: 60},
               kcal: 1800
             }
    end

    test "no range → percentages only; no split → nil" do
      assert %{protein: %{pct: 25, g: nil}, carbs: %{g: nil}, fat: %{g: nil}, kcal: nil} =
               MacroTargets.daily(@split, nil)

      assert MacroTargets.daily(nil, %{aim: 1800}) == nil
    end
  end

  describe "status/2" do
    setup do
      # 100 g of each, so the ±10% edges are 90 and 110.
      %{daily: %{protein: %{pct: 0, g: 100}, carbs: %{pct: 0, g: 100}, fat: %{pct: 0, g: 100}}}
    end

    test "on target within ±10% of the target grams", %{daily: daily} do
      assert [
               %{key: :protein, amount_g: 90, target_g: 100, state: :ok},
               %{key: :carbs, amount_g: 110, target_g: 100, state: :ok},
               %{key: :fat, amount_g: 100, target_g: 100, state: :ok}
             ] = MacroTargets.status(%{protein_g: 90.2, carbs_g: 110.0, fat_g: 100}, daily)
    end

    test "under and over outside it", %{daily: daily} do
      assert [%{state: :under}, %{state: :over}, %{state: :under}] =
               MacroTargets.status(%{protein_g: 89, carbs_g: 111, fat_g: 0}, daily)
    end

    test "nothing without grams, targets or a day", %{daily: daily} do
      day = %{protein_g: 80, carbs_g: 80, fat_g: 80}

      assert MacroTargets.status(day, MacroTargets.daily(@split, nil)) == []
      assert MacroTargets.status(day, nil) == []
      assert MacroTargets.status(nil, daily) == []
    end
  end

  describe "the intake's macro split" do
    setup do
      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: user_fixture().id,
          user_id: user_fixture().id,
          full_name: "Macro Client"
        })

      %{record: record}
    end

    defp intake(record, pcts) do
      [p, c, f] = pcts

      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "target_protein_pct" => p,
        "target_carbs_pct" => c,
        "target_fat_pct" => f
      })
    end

    test "all three adding up to 100 are saved", %{record: record} do
      assert {:ok, intake} = intake(record, [25, 45, 30])
      assert MacroTargets.split(intake) == @split
    end

    test "all three or none", %{record: record} do
      assert {:error, changeset} = intake(record, [25, "", 30])
      assert %{target_carbs_pct: ["is required with the other two"]} = errors_on(changeset)
      assert {:ok, %{target_protein_pct: nil}} = intake(record, ["", "", ""])
    end

    test "the sum must be 100, each between 1 and 98", %{record: record} do
      assert {:error, changeset} = intake(record, [30, 45, 30])
      assert "the three percentages must add up to 100" in errors_on(changeset).target_fat_pct

      assert {:error, changeset} = intake(record, [0, 50, 50])
      assert errors_on(changeset)[:target_protein_pct]

      assert {:error, changeset} = intake(record, [99, 1, 0])
      assert errors_on(changeset)[:target_protein_pct]
      assert errors_on(changeset)[:target_fat_pct]
    end

    test "blanks clear a saved split; another field leaves it alone", %{record: record} do
      {:ok, intake} = intake(record, [25, 45, 30])

      {:ok, intake} = Professionals.update_intake(intake, %{"target_kcal" => "1800"})
      assert MacroTargets.split(intake) == @split

      {:ok, intake} =
        Professionals.update_intake(intake, %{
          "target_protein_pct" => "",
          "target_carbs_pct" => "",
          "target_fat_pct" => ""
        })

      assert MacroTargets.split(intake) == nil
      assert intake.target_kcal == 1800
    end
  end
end
