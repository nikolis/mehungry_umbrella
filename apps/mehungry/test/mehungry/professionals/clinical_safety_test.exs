defmodule Mehungry.Professionals.ClinicalSafetyTest do
  @moduledoc """
  Worklist 5-A — numbers the nutritionist and the AI planner act on are never
  absurd: height in cm, plausible BMI/BMR only, a draft checked against the
  calorie range before approval, a failed draft that stays visible, and
  appointments that can't end before they start.
  """
  use Mehungry.DataCase

  import Ecto.Query
  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures, only: [recipe_fixture: 2]

  alias Mehungry.ObanWorkers.NutritionistAgentWorker
  alias Mehungry.Professionals

  alias Mehungry.Professionals.{
    Anthropometrics,
    Appointment,
    CalorieBand,
    ClientIntake,
    PlanDraft,
    PlanDrafts
  }

  alias Mehungry.Repo

  describe "height and weight on the intake" do
    test "a height typed in centimetres is stored in metres, with sane BMI/BMR" do
      cs =
        ClientIntake.changeset(%ClientIntake{}, %{
          professional_client_id: 1,
          height_m: "165",
          weight_kg: "70",
          sex: "female",
          age: 40
        })

      assert cs.valid?
      assert Ecto.Changeset.get_field(cs, :height_m) == 1.65
      assert Ecto.Changeset.get_field(cs, :bmi) == 25.7
      assert Ecto.Changeset.get_field(cs, :bmr_kcal) in 1300..1400
    end

    test "metres still work, with a Greek decimal comma" do
      cs = ClientIntake.changeset(%ClientIntake{}, %{professional_client_id: 1, height_m: "1,65"})
      assert Ecto.Changeset.get_field(cs, :height_m) == 1.65
    end

    test "implausible height or weight is refused" do
      for attrs <- [%{height_m: "1650"}, %{height_m: "0.3"}, %{weight_kg: "7000"}] do
        cs = ClientIntake.changeset(%ClientIntake{}, Map.put(attrs, :professional_client_id, 1))
        refute cs.valid?, "expected #{inspect(attrs)} to be refused"
      end
    end

    test "a visit's measurements get the same plausible ranges" do
      alias Mehungry.Professionals.ConsultationNote

      for attrs <- [%{weight_kg: "7500"}, %{waist_cm: "850"}, %{muscle_mass_kg: "900"}] do
        cs =
          ConsultationNote.create_changeset(
            %ConsultationNote{},
            Map.merge(attrs, %{professional_client_id: 1, visit_date: ~D[2020-01-01]})
          )

        refute cs.valid?, "expected #{inspect(attrs)} to be refused"
      end

      cs =
        ConsultationNote.create_changeset(%ConsultationNote{}, %{
          professional_client_id: 1,
          visit_date: ~D[2020-01-01],
          weight_kg: "72.5",
          waist_cm: "85"
        })

      assert cs.valid?
    end

    test "BMI and BMR are not derived from out-of-range inputs" do
      assert Anthropometrics.bmi(165, 70) == nil
      assert Anthropometrics.bmr_kcal("female", 40, 165, 70) == nil
      assert Anthropometrics.bmi(1.65, 70) == 25.7
    end
  end

  describe "the draft check before approving" do
    setup do
      pro = user_fixture()
      client = user_fixture()

      # 2,000 kcal for the whole recipe, which serves 4 → 500 kcal a portion.
      recipe =
        pro
        |> recipe_fixture(%{})
        |> Ecto.Changeset.change(servings: 4, nutrients: %{"Energy" => %{"amount" => 2000.0}})
        |> Repo.update!()

      %{pro: pro, client: client, recipe: recipe}
    end

    defp draft(ctx, entries, mode \\ "replace_week") do
      Repo.insert!(%PlanDraft{
        professional_id: ctx.pro.id,
        client_id: ctx.client.id,
        start_date: ~D[2099-03-02],
        status: "pending",
        mode: mode,
        entries: entries
      })
    end

    defp meal(day, type, recipe, servings) do
      %{
        "day_index" => day,
        "meal_type" => type,
        "items" => [%{"recipe_id" => recipe.id, "servings" => servings}]
      }
    end

    test "a full day inside the range passes; a short day is flagged", ctx do
      full = for type <- ~w(breakfast lunch dinner), do: meal(1, type, ctx.recipe, 1)
      short = [meal(2, "breakfast", ctx.recipe, 1)]
      band = CalorieBand.around(1500)

      days = ctx |> draft(full ++ short) |> PlanDrafts.check(band, ~D[2099-03-01])

      assert length(days) == 7
      [mon, tue | rest] = days

      assert %{total_kcal: 1500, fit: :within, missing: []} = mon
      assert %{total_kcal: 500, fit: :below, missing: ["lunch", "dinner"]} = tue
      assert Enum.all?(rest, &(&1.missing == ~w(breakfast lunch dinner)))

      issues = PlanDrafts.issues(days)
      refute Enum.any?(issues, &(&1.date == mon.date))
      assert Enum.any?(issues, &(&1.date == tue.date))
    end

    test "a day above the range is flagged", ctx do
      entries = for type <- ~w(breakfast lunch dinner), do: meal(1, type, ctx.recipe, 2)

      [mon | _] =
        ctx |> draft(entries) |> PlanDrafts.check(CalorieBand.around(1500), ~D[2099-03-01])

      assert %{total_kcal: 3000, fit: :above} = mon
    end

    test "without a band only missing meals are checked", ctx do
      entries = for type <- ~w(breakfast lunch dinner), do: meal(1, type, ctx.recipe, 1)
      [mon | _] = ctx |> draft(entries) |> PlanDrafts.check(nil, ~D[2099-03-01])
      assert %{fit: nil, missing: []} = mon
    end

    test "days already over are not checked", ctx do
      days = ctx |> draft([]) |> PlanDrafts.check(nil, ~D[2099-03-05])
      assert hd(days).date == ~D[2099-03-05]
      assert length(days) == 4
    end
  end

  describe "a failed draft stays visible" do
    setup do
      %{pro: user_fixture(), client: user_fixture()}
    end

    defp failed_job(ctx, error, discarded_at) do
      %{"professional_id" => ctx.pro.id, "client_id" => ctx.client.id}
      |> NutritionistAgentWorker.new()
      |> Oban.insert!()
      |> then(fn job ->
        from(j in Oban.Job, where: j.id == ^job.id)
        |> Repo.update_all(
          set: [
            state: "discarded",
            discarded_at: discarded_at,
            errors: [%{"attempt" => 1, "at" => discarded_at, "error" => error}]
          ]
        )
      end)
    end

    test "the latest failed run's message is returned", ctx do
      failed_job(ctx, "** (Oban.PerformError) failed with {:error, :no_plan_submitted}", now())

      assert NutritionistAgentWorker.last_failure(ctx.pro.id, ctx.client.id) =~
               "could not build a plan"
    end

    test "an old failure, or one followed by a stored draft, is not shown", ctx do
      failed_job(ctx, "{:error, :crashed}", DateTime.add(now(), -3 * 3600, :second))
      assert NutritionistAgentWorker.last_failure(ctx.pro.id, ctx.client.id) == nil

      other = %{ctx | client: user_fixture()}
      failed_job(other, "{:error, :crashed}", DateTime.add(now(), -60, :second))

      Repo.insert!(%PlanDraft{
        professional_id: other.pro.id,
        client_id: other.client.id,
        start_date: ~D[2099-03-02],
        status: "pending",
        entries: []
      })

      assert NutritionistAgentWorker.last_failure(other.pro.id, other.client.id) == nil
    end

    defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
  end

  describe "appointment times" do
    setup do
      %{pro: user_fixture(), client: user_fixture()}
    end

    test "an appointment can't end before it starts", ctx do
      cs =
        Appointment.changeset(%Appointment{}, %{
          professional_id: ctx.pro.id,
          external_client_name: "Walk-in",
          title: "Session",
          scheduled_at: ~N[2099-03-02 17:30:00],
          ends_at: ~N[2099-03-02 10:00:00]
        })

      assert %{ends_at: [_]} = errors_on(cs)
    end

    test "moving only the start keeps the session's length", ctx do
      {:ok, appt} =
        Professionals.create_appointment(%{
          professional_id: ctx.pro.id,
          external_client_name: "Walk-in",
          title: "Session",
          scheduled_at: ~N[2099-03-02 10:00:00],
          ends_at: ~N[2099-03-02 10:45:00]
        })

      {:ok, moved} =
        Professionals.update_appointment(appt, %{scheduled_at: ~N[2099-03-03 17:00:00]})

      assert moved.ends_at == ~N[2099-03-03 17:45:00]
    end

    test "a session the nutritionist books is confirmed, not a request", ctx do
      {:ok, appt} =
        Professionals.create_professional_appointment(%{
          "professional_id" => ctx.pro.id,
          "client_id" => ctx.client.id,
          "title" => "Follow-up",
          "scheduled_at" => ~N[2099-03-02 10:00:00],
          "ends_at" => ~N[2099-03-02 10:45:00]
        })

      assert appt.status == "accepted"
    end
  end
end
