defmodule Mehungry.FactMining.RelevanceTest do
  use Mehungry.DataCase, async: false
  use Oban.Testing, repo: Mehungry.Repo

  alias Mehungry.AI.FactRelevanceClassifier
  alias Mehungry.FactMining
  alias Mehungry.FactMining.{Relevance, SpeciesMinedFact}
  alias Mehungry.Food
  alias Mehungry.ObanWorkers.FactRelevanceWorker

  setup do
    # The shared test DB can hold jobs other suites committed outside the sandbox;
    # clear them (inside this test's transaction) so draining runs only ours.
    Repo.delete_all(Oban.Job)

    {:ok, species} =
      Food.create_foundemental_species(%{
        "name" => "Arrowhead",
        "scientific_name" => "Sagittaria latifolia"
      })

    on_exit(fn -> Application.delete_env(:mehungry, :fact_relevance_classifier_stub) end)
    %{species: species}
  end

  defp fact(species, fact_id, attrs \\ %{}) do
    %SpeciesMinedFact{}
    |> SpeciesMinedFact.changeset(
      Map.merge(
        %{
          foundemental_species_id: species.id,
          fact_id: fact_id,
          text: "Fact #{fact_id}",
          label: "verified",
          certainty: "high",
          study_design: "cohort"
        },
        attrs
      )
    )
    |> Repo.insert!()
  end

  # Classifier stub: facts whose text contains "genetic" are off-topic; "background"
  # ones keep relevance but lose their design.
  defp stub_verdicts do
    Application.put_env(:mehungry, :fact_relevance_classifier_stub, fn facts ->
      {:ok,
       Map.new(facts, fn f ->
         {f.id,
          %{
            relevant: not String.contains?(f.text, "genetic"),
            design_ok: not String.contains?(f.text, "background")
          }}
       end)}
    end)
  end

  describe "classifier parsing" do
    test "keeps only batch ids and real booleans" do
      text = ~s(```json
      {"1": {"relevant": true, "design_ok": false}, "2": {"relevant": "yes"}, "99": {"relevant": false}}
      ```)

      assert {:ok, verdicts} = FactRelevanceClassifier.parse(text, MapSet.new([1, 2]))

      assert verdicts == %{
               1 => %{relevant: true, design_ok: false},
               2 => %{relevant: nil, design_ok: nil}
             }
    end

    test "unparseable output is an error, not a guess" do
      assert {:error, _} = FactRelevanceClassifier.parse("sorry, no", MapSet.new([1]))
    end
  end

  describe "pending + classification" do
    test "only verified, non-hidden, unclassified facts are pending", %{species: species} do
      a = fact(species, "a")
      _contradicted = fact(species, "b", %{label: "contradicted"})
      _hidden = fact(species, "c", %{lay_tier: "hide"})

      assert Relevance.pending_ids() == [a.id]
      assert Relevance.pending_count(species_id: species.id) == 1
    end

    test "a run classifies every pending fact and the curated set drops off-topic ones",
         %{species: species} do
      stub_verdicts()
      fact(species, "diet", %{text: "Arrowhead tubers are rich in starch."})
      fact(species, "gen", %{text: "Subdioecy has a genetic origin."})
      bg = fact(species, "bg", %{text: "A background statement.", study_design: "rct"})

      assert {:ok, run} = Relevance.enqueue_classification()
      assert run.total == 3

      assert %{success: 2, failure: 0} =
               Oban.drain_queue(queue: :ai_agents, with_recursion: true)

      assert Relevance.pending_count() == 0
      assert Relevance.get_run(run.id).status == "completed"
      assert Relevance.get_run(run.id).processed == 3

      curated = FactMining.curated_facts_for_species(species.id)
      ids = Enum.map(curated.relevant ++ curated.mechanistic, & &1.fact_id)
      assert Enum.sort(ids) == ["bg", "diet"]

      # The misleading "RCT" chip is dropped, and the coverage tally reflects both calls.
      bg = Repo.get!(SpeciesMinedFact, bg.id)
      assert FactMining.display_study_design(bg) == nil

      assert %{eligible: 3, classified: 3, pending: 0, irrelevant: 1, design_unsupported: 1} =
               Relevance.coverage()
    end

    test "unclassified facts are still shown (never emptier than before)", %{species: species} do
      fact(species, "x")
      assert [%{fact_id: "x"}] = FactMining.curated_facts_for_species(species.id).relevant

    end

    test "a human-study design is displayed only once confirmed" do
      show = &FactMining.display_study_design(%{study_design: &1, design_supported: &2})

      # Unjudged: the paper's "rct"/"cohort" may be a mouse or plant experiment.
      for design <- ~w(rct cohort case_control cross_sectional) do
        assert show.(design, nil) == nil
        assert show.(design, false) == nil
        assert show.(design, true) == design
      end

      # Non-human designs don't over-claim; only an explicit rejection hides them.
      assert show.("mechanistic_experiment", nil) == "mechanistic_experiment"
      assert show.("systematic_review", nil) == "systematic_review"
      assert show.("mechanistic_experiment", false) == nil
      assert show.(nil, nil) == nil
    end

    test "reset_design_verdicts re-queues classified human-study facts only",
         %{species: species} do
      stub_verdicts()
      trial = fact(species, "trial", %{study_design: "rct"})
      lab = fact(species, "lab", %{study_design: "mechanistic_experiment"})

      {:ok, _run} = Relevance.enqueue_classification()
      Oban.drain_queue(queue: :ai_agents, with_recursion: true)
      assert Relevance.pending_count() == 0

      assert Relevance.reset_design_verdicts() == 1
      assert Relevance.pending_ids() == [trial.id]

      # The old verdict stays until the next run overwrites it.
      assert Repo.get!(SpeciesMinedFact, trial.id).design_supported == true
      assert Repo.get!(SpeciesMinedFact, lab.id).relevance_classified_at
    end

    test "a skipped fact is stamped, keeps NULL verdicts, and the run still ends",
         %{species: species} do
      Application.put_env(:mehungry, :fact_relevance_classifier_stub, fn _ -> {:ok, %{}} end)
      f = fact(species, "skip")

      {:ok, _run} = Relevance.enqueue_classification()
      Oban.drain_queue(queue: :ai_agents, with_recursion: true)

      f = Repo.get!(SpeciesMinedFact, f.id)
      assert f.relevance_classified_at
      assert is_nil(f.diet_relevant)
      assert Relevance.pending_count() == 0
    end

    test "a failed batch marks the run failed", %{species: species} do
      Application.put_env(:mehungry, :fact_relevance_classifier_stub, fn _ -> {:error, :boom} end)
      fact(species, "f")

      {:ok, run} = Relevance.enqueue_classification()
      Oban.drain_queue(queue: :ai_agents)

      assert Relevance.get_run(run.id).status == "failed"
    end

    test "refuses a second run and an empty one", %{species: species} do
      assert {:error, :nothing_pending} = Relevance.enqueue_classification()
      fact(species, "f")
      assert {:ok, _} = Relevance.enqueue_classification()
      assert {:error, :already_running} = Relevance.enqueue_classification()
    end
  end

  describe "after a mine" do
    test "mining a species enqueues a species-scoped relevance pass", %{species: species} do
      Application.put_env(:mehungry, :fact_miner_stub_sheet, %{
        "query" => "q",
        "scope_kind" => "entity",
        "counts" => %{},
        "trace" => [],
        "facts" => [
          %{
            "label" => "verified",
            "certainty" => "high",
            "fact" => %{"fact_id" => "m1", "text" => "Mined fact.", "study_design" => "cohort"}
          }
        ]
      })

      on_exit(fn -> Application.delete_env(:mehungry, :fact_miner_stub_sheet) end)

      {:ok, _} = FactMining.mine_species(species)
      assert_enqueued(worker: FactRelevanceWorker, args: %{"species_id" => species.id})
    end
  end
end
