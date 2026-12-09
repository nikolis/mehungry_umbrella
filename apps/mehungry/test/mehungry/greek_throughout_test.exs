defmodule Mehungry.GreekThroughoutTest do
  @moduledoc """
  Worklist 5-C: Greek where a nutritionist works in Greek — condition names (and
  a Greek search for them), the questionnaire's Greek prompts, and foods on a
  plan shown in Greek sent for translation when they have no Greek name yet.
  """
  use Mehungry.DataCase
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.{FactMining, Health, History, Onboarding, Professionals, Repo}
  alias Mehungry.Health.ConditionTranslation
  alias Mehungry.Languages.Translations
  alias Mehungry.ObanWorkers.ResourceTranslationWorker
  alias Mehungry.Professionals.TutorClientAssignment

  setup do
    Mehungry.Languages.get_language_by_name("el") ||
      Mehungry.Languages.create_language(%{name: "el"})

    :ok
  end

  defp condition(name, greek \\ nil) do
    {:ok, c} = Health.create_condition(%{name: name, category: "metabolic"})

    if greek do
      Repo.insert!(%ConditionTranslation{condition_id: c.id, language_name: "el", name: greek})
    end

    c
  end

  describe "condition names" do
    test "are shown in Greek where translated, else as they are" do
      t2d = condition("Type 2 Diabetes #{System.unique_integer()}", "Διαβήτης τύπου 2")
      other = condition("Rare thing #{System.unique_integer()}")

      [named_t2d, named_other] = Health.localize_conditions([t2d, other], "el")
      assert named_t2d.name == "Διαβήτης τύπου 2"
      assert named_other.name == other.name

      assert Health.localize_conditions([t2d], "en") == [t2d]
    end

    test "a Greek search finds the condition by its Greek name" do
      t2d = condition("Type 2 Diabetes #{System.unique_integer()}", "Διαβήτης τύπου 2")

      ids = Enum.map(FactMining.search_conditions("διαβητης").entries, & &1.condition.id)
      assert t2d.id in ids
    end

    test "the client roster names a client's conditions in Greek" do
      pro = user_fixture()
      client = user_fixture()
      Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
      {:ok, record} = Professionals.ensure_client_record(pro.id, client)
      t2d = condition("Type 2 Diabetes #{System.unique_integer()}", "Διαβήτης τύπου 2")
      Professionals.add_client_condition(record.id, t2d.id)

      assert %{conditions: ["Διαβήτης τύπου 2"]} =
               Professionals.roster_overview(pro.id, "el")[client.id]
    end
  end

  test "questionnaire prompts left in English get their Greek back" do
    {:ok, q} =
      Onboarding.create_question(%{
        scope: "client_default",
        prompt_en: "Age",
        prompt_el: "Age",
        source_key: "age",
        question_type: "value",
        value_kind: "text",
        active: true
      })

    Onboarding.seed_defaults()
    assert Repo.reload!(q).prompt_el == "Ηλικία"
  end

  describe "foods on a plan shown in Greek" do
    test "those without a Greek name are sent for translation, once" do
      user = user_fixture()
      named = ingredient_fixture(%{name: "Cheese, feta #{System.unique_integer()}"})
      unnamed = ingredient_fixture(%{name: "Yogurt, plain #{System.unique_integer()}"})
      mu = measurement_unit_fixture()

      Repo.insert!(%Mehungry.Food.IngredientTranslation{
        ingredient_id: named.id,
        language_name: "el",
        name: "φέτα"
      })

      monday = ~D[2099-03-02]

      {:ok, _meal} =
        History.create_user_meal(%{
          user_id: user.id,
          title: "Breakfast",
          meal_type: "breakfast",
          start_dt: ~N[2099-03-03 08:00:00],
          end_dt: ~N[2099-03-03 08:30:00],
          ingredient_user_meals: [
            %{ingredient_id: named.id, measurement_unit_id: mu.id, quantity: 30},
            %{ingredient_id: unnamed.id, measurement_unit_id: mu.id, quantity: 200}
          ]
        })

      assert :ok = History.request_week_translations(user.id, monday, "el")

      assert [job] = all_enqueued(worker: ResourceTranslationWorker)
      assert job.args["resource"] == "ingredients"
      assert job.args["language"] == "el"
      assert unnamed.id in job.args["ids"]
      refute named.id in job.args["ids"]

      # Opened again before the job runs: not queued twice.
      History.request_week_translations(user.id, monday, "el")
      assert length(all_enqueued(worker: ResourceTranslationWorker)) == 1
      assert job.priority == 5

      # Finished without managing to translate it (the worker logs and moves
      # on): not re-sent within the hour either.
      import Ecto.Query

      mine =
        from(j in Oban.Job, where: j.worker == "Mehungry.ObanWorkers.ResourceTranslationWorker")

      Repo.update_all(where(mine, id: ^job.id), set: [state: "completed"])
      History.request_week_translations(user.id, monday, "el")
      assert Repo.aggregate(mine, :count) == 1

      # English needs nothing.
      assert {:ok, 0} = Translations.request_missing("ingredients", "en", [unnamed.id])
    end
  end
end
