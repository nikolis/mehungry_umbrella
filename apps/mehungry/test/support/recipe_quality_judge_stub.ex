defmodule Mehungry.AI.RecipeQualityJudgeStub do
  @moduledoc """
  Test stand-in for `Mehungry.AI.RecipeQualityJudge` (wired via the
  `:recipe_quality_judge` config key in `config/test.exs`) — no API calls. Tests set
  `Application.put_env(:mehungry, :recipe_quality_judge_stub, fn recipes -> ... end)`
  (so they must be `async: false`). With no function set every recipe passes.
  """

  @behaviour Mehungry.AI.RecipeQualityJudge

  @impl true
  def judge(recipes) do
    case Application.get_env(:mehungry, :recipe_quality_judge_stub) do
      nil -> {:ok, %{}}
      fun -> fun.(recipes)
    end
  end
end
