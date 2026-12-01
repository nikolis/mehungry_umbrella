defmodule Mehungry.AI.FactRelevanceClassifier do
  @moduledoc """
  Single-shot AI judgement of mined species facts for the public food pages
  (`Mehungry.FactMining.Relevance`): is each fact relevant to someone deciding
  what to eat, and does the source paper's study design honestly describe it?

  One JSON prompt via `AI.Client.request/1`, fence-strip + `Jason.decode`; only
  ids that were in the batch survive, and only real booleans are kept (a missing
  or malformed verdict stays `nil` = "no judgement", never a guessed `false`).
  Same shape as `Mehungry.AI.RecipeTimeEstimator`.

  Behind the `:fact_relevance_classifier` config key so tests can stub it.
  """

  @callback classify(facts :: [map()]) ::
              {:ok, %{integer() => %{relevant: boolean() | nil, design_ok: boolean() | nil}}}
              | {:error, term()}

  @behaviour __MODULE__

  require Logger

  @default_model "claude-haiku-4-5-20251001"

  @doc "The configured classifier module (the real one unless a test swaps it)."
  def impl, do: Application.get_env(:mehungry, :fact_relevance_classifier, __MODULE__)

  @impl true
  def classify([]), do: {:ok, %{}}

  def classify(facts) when is_list(facts) do
    ids = MapSet.new(facts, & &1.id)
    user = "Classify these facts. JSON input:\n" <> Jason.encode!(facts)

    case call_api(system_prompt(), user) do
      {:ok, text} -> parse(text, ids)
      error -> error
    end
  end

  @doc false
  def system_prompt do
    """
    You review short facts mined from PubMed abstracts before they are shown on a
    public food page of a nutrition app. Readers are people watching their diet for
    health reasons, and their nutritionists. Each input has an id, the food the page
    is about, the fact text, and the study design of the paper it came from.

    For each fact decide two things:

    1. "relevant": true only if the fact tells a reader something about this food
       as eaten by people: its nutrients or bioactive compounds, how processing or
       cooking changes them, effects on human health or disease risk (including
       well-grounded lab or animal findings about a health effect of the food or
       its compounds), digestion and bioavailability, allergy, or food safety of
       the edible part (contaminants, toxins, residues people could ingest).
       false for: plant or animal genetics, breeding, sex systems, taxonomy,
       ecology, cultivation and agronomy; the plant's own growth, development,
       hormones, gene expression or tissue culture; pests and diseases of the
       plant or animal itself; veterinary findings; environmental chemistry not
       tied to eating the food; non-food uses; bare chemical definitions or
       methods statements; and facts about a different food (another species,
       or another variety named instead of this one, e.g. kale or broccoli on a
       collards page) unless the fact says it applies to this food too.
       Growth biology of the edible part is still plant biology: "corm expansion
       is driven by cell enlargement", "ethylene and jasmonic acid levels rose in
       the tubers", "transcriptome analysis of the fruit during ripening" are
       false; "the corms contain 20% starch" or "sonication changes the starch's
       water-holding capacity" (composition, processing) are true.

    2. "design_ok": true if the given study design honestly describes the
       evidence behind this specific claim; false if it would mislead. A human
       study design ("rct", "cohort", "case_control", "cross_sectional") is
       misleading when the claim is a background or introductory statement (e.g.
       "Kale is a good source of fiber" in an RCT's introduction), a chemical
       definition, or comes from plant, animal, laboratory or field work rather
       than a study of people. Judge the claim, not the paper: a trial paper can
       also report an animal or cell experiment, and that sentence is not trial
       evidence. With a human study design, these are all false:
       - "The murine model reflected the reactivity of patients sensitized to
         the allergen" (a mouse experiment inside a human trial paper);
       - "The highest seed peroxidase activity among chickpea genotypes was
         found in cultivar X" (enzyme or composition measurements on plant
         material, cultivars or genotypes; a set of plants is not a cohort);
       - "Celery seed extract contains 3-n-butylphthalide as its active
         ingredient" (what the food or extract contains, stated as background);
       - "IgE binding was investigated by ImmunoCAP analysis" (a methods
         statement with no result in people).
       True needs the claim itself to be a finding in people that this kind of
       study produced, e.g. "Five of six patients reacted to cooked celery in the
       double-blind challenge". "mechanistic_experiment" is fine for lab or
       animal work. Use true when the design is missing or "unknown".

    Return ONLY a valid JSON object mapping each id (as a string) to
    {"relevant": true|false, "design_ok": true|false}. No markdown, no
    explanation. Example:
    {"101": {"relevant": true, "design_ok": false}, "102": {"relevant": false, "design_ok": false}}
    """
  end

  @doc false
  def parse(text, ids) do
    cleaned =
      text
      |> String.trim()
      |> String.replace(~r/```json\s*/i, "")
      |> String.replace(~r/```\s*/, "")
      |> String.trim()

    case Jason.decode(cleaned) do
      {:ok, map} when is_map(map) ->
        {:ok, map |> Enum.flat_map(&to_entry(&1, ids)) |> Map.new()}

      _ ->
        Logger.warning("FactRelevanceClassifier: failed to parse response: #{inspect(text)}")
        {:error, "Could not parse fact relevance response"}
    end
  end

  defp to_entry({id_string, %{} = verdict}, ids) do
    with {id, ""} <- Integer.parse(to_string(id_string)),
         true <- MapSet.member?(ids, id) do
      [{id, %{relevant: bool(verdict["relevant"]), design_ok: bool(verdict["design_ok"])}}]
    else
      _ -> []
    end
  end

  defp to_entry(_, _), do: []

  defp bool(value) when is_boolean(value), do: value
  defp bool(_), do: nil

  defp call_api(system, user) do
    case Mehungry.AI.Client.request(%{
           model: Application.get_env(:mehungry, :fact_relevance_model, @default_model),
           system: system,
           messages: [%{role: "user", content: user}],
           max_tokens: 4096
         }) do
      {:ok, response} -> {:ok, Mehungry.AI.Client.text_from(response)}
      error -> error
    end
  end
end
