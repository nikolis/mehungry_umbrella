defmodule Mehungry.ObanWorkers.ReferenceDishWorker do
  @moduledoc """
  Makes the recipe for one dish of the reference list (worklist 6-B,
  `Mehungry.Food.ReferenceDishes`): reads the dish's reference page, has
  `RecipeAgent` (import mode) write our own version of it — with the group's
  adaptation, if any — and saves it **private**, waiting for an admin's review.

  A low-FODMAP dish that still holds a food the phase excludes is retried with
  the offending foods named (up to 3 runs); what remains is stored as the
  row's `check_issues` and shown on the review page.

  One attempt per job (`max_attempts: 1`): each run is paid AI work, so a
  failure is shown on the page and restarted by hand.
  """
  use Oban.Worker,
    queue: :ai_agents,
    max_attempts: 1,
    unique: [period: 600, fields: [:args], keys: [:dish_key]]

  require Logger

  alias Mehungry.AI.Agents.RecipeAgent
  alias Mehungry.AI.RecipeUrlImport
  alias Mehungry.Food.ReferenceDishes

  @runs 3

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"dish_key" => key, "owner_id" => owner_id}}) do
    dish = ReferenceDishes.get_dish(key)

    result =
      with %{} <- dish || {:error, :unknown_dish},
           {:ok, source} <- fetch(dish["url"]),
           source = Map.put(source, :adaptation, ReferenceDishes.adaptation(dish["group"])),
           {:ok, attrs, issues} <- write(dish, source, @runs),
           {:ok, recipe} <- save(attrs, dish, owner_id) do
        ReferenceDishes.mark_generated(key, recipe.id, source, issues)
      end

    case result do
      {:ok, _row} ->
        :ok

      {:error, reason} ->
        Logger.warning("[ReferenceDishWorker] #{key}: #{inspect(reason)}")
        ReferenceDishes.mark_failed(key, reason)
        {:error, reason}
    end
  end

  # The page's schema.org recipe; a page without one can't be checked against.
  defp fetch(url) do
    case RecipeUrlImport.fetch_and_extract(url) do
      {:ok, %{mode: :structured, ingredients: [_ | _]} = source} -> {:ok, source}
      {:ok, _raw} -> {:error, "The reference page has no structured recipe"}
      error -> error
    end
  end

  defp write(dish, source, runs_left) do
    # `:reference_dish_writer` lets tests stand in for the paid AI run.
    writer = Application.get_env(:mehungry, :reference_dish_writer, &RecipeAgent.run/2)

    case writer.(source[:title] || dish["name"], import_source: source) do
      {:ok, attrs, _unmatched} ->
        issues =
          ReferenceDishes.check_issues(dish["group"], attrs["title"], ingredient_ids(attrs))

        if issues != [] and runs_left > 1 do
          Logger.info("[ReferenceDishWorker] #{dish["key"]}: retrying, found #{inspect(issues)}")

          source =
            Map.update!(source, :adaptation, fn text ->
              text <>
                "\nThe last attempt still used: #{Enum.join(issues, "; ")}. " <>
                "Leave these out or use an allowed swap.\n"
            end)

          write(dish, source, runs_left - 1)
        else
          {:ok, attrs, issues}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp ingredient_ids(attrs) do
    for ri <- attrs["recipe_ingredients"] || [],
        id = ri["ingredient_id"] || ri[:ingredient_id],
        is_integer(id),
        do: id
  end

  defp save(attrs, dish, owner_id) do
    attrs
    |> Map.merge(%{
      "user_id" => owner_id,
      "private" => true,
      "source" => ReferenceDishes.recipe_source(),
      "original_url" => dish["url"],
      "cousine" => "Greek",
      "language_name" => "En"
    })
    |> Mehungry.Food.create_recipe()
  end
end
