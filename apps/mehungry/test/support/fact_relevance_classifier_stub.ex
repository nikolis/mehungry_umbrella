defmodule Mehungry.AI.FactRelevanceClassifierStub do
  @moduledoc """
  Test stand-in for `Mehungry.AI.FactRelevanceClassifier` (wired via the
  `:fact_relevance_classifier` config key in `config/test.exs`) — no API calls.
  Tests set `Application.put_env(:mehungry, :fact_relevance_classifier_stub,
  fn facts -> ... end)` (so they must be `async: false`).
  """

  @behaviour Mehungry.AI.FactRelevanceClassifier

  @impl true
  def classify(facts) do
    case Application.get_env(:mehungry, :fact_relevance_classifier_stub) do
      nil -> {:ok, %{}}
      fun -> fun.(facts)
    end
  end
end
