defmodule MehungryWeb.ProfessionalLive.MaintenanceLive do
  use MehungryWeb, :live_view

  alias Mehungry.{Food, ObanWorkers.RecipeEmbeddingWorker}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:recipe_count, Food.count_recipes())
     |> assign(:job_status, nil)
     |> assign(:enqueued_count, nil)
     |> assign(:running, false)
     |> assign(:interactions_job_status, nil)
     |> assign(:interactions_enqueued_count, nil)
     |> assign(:interactions_running, false)
     |> assign(:embeddings_missing, Food.count_recipes_missing_embeddings())
     |> assign(:embeddings_job_status, nil)
     |> assign(:embeddings_enqueued_count, nil)
     |> assign(:embeddings_running, false)
     |> assign(:meal_food_count, Mehungry.History.count_ingredient_user_meals())
     |> assign(:meal_food_enqueued, nil)}
  end

  @impl true
  def handle_event("recalculate_all_nutrients", _params, socket) do
    count = Food.enqueue_nutrient_recalculation_for_all()

    {:noreply,
     socket
     |> assign(:running, true)
     |> assign(:enqueued_count, count)
     |> assign(:job_status, :enqueued)
     |> put_flash(:info, "Enqueued nutrient + badge recalculation for #{count} recipes.")}
  end

  @impl true
  def handle_event("recalculate_meal_food_nutrients", _params, socket) do
    count = Mehungry.History.start_ingredient_nutrient_backfill()

    {:noreply,
     socket
     |> assign(:meal_food_enqueued, count)
     |> put_flash(:info, "Enqueued nutrient recalculation for #{count} logged foods.")}
  end

  @impl true
  def handle_event("recalculate_all_interactions", _params, socket) do
    count = Food.enqueue_interaction_recalculation_for_all()

    {:noreply,
     socket
     |> assign(:interactions_running, true)
     |> assign(:interactions_enqueued_count, count)
     |> assign(:interactions_job_status, :enqueued)
     |> put_flash(:info, "Enqueued interaction recalculation for #{count} recipes.")}
  end

  @impl true
  def handle_event("backfill_embeddings", _params, socket) do
    count = RecipeEmbeddingWorker.enqueue_all()

    {:noreply,
     socket
     |> assign(:embeddings_running, true)
     |> assign(:embeddings_enqueued_count, count)
     |> assign(:embeddings_job_status, :enqueued)
     |> assign(:embeddings_missing, 0)
     |> put_flash(:info, "Enqueued embedding generation for #{count} recipes.")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="px-4 py-6 sm:px-6 lg:px-8 max-w-5xl mx-auto space-y-6">
      <div>
        <h1 class="text-2xl font-bold text-white">Maintenance</h1>
        <p class="text-parchment-dim text-sm mt-0.5">Admin operations and data repair tools</p>
      </div>

      <!-- Nutrient Recalculation -->
      <div class="bg-ink-panel border border-ink-panel2 rounded-2xl p-6">
        <div class="flex items-start justify-between gap-4">
          <div>
            <h2 class="text-lg font-semibold text-white">
              Recalculate Recipe Nutrients &amp; Badges
            </h2>
            <p class="text-parchment-dim text-sm mt-1 max-w-lg">
              Re-runs the nutrient calculation pipeline for every recipe in the database.
              Each recipe is enqueued as an Oban job and processed in the background.
              Use this after fixing a calculation bug (e.g. the energy deduplication fix)
              to backfill correct values for existing recipes. <strong class="text-parchment">This is
              also the backfill for the "High in X" nutrient-claim badges</strong> (feed, browse,
              recipe cards, API) — they are recomputed and coverage-gated as part of the same
              pipeline, so no separate job is needed.
            </p>
            <div class="mt-3 flex items-center gap-3 text-sm text-parchment-dim">
              <span class="inline-flex items-center gap-1.5">
                <svg
                  class="w-4 h-4 text-paprika"
                  fill="none"
                  stroke="currentColor"
                  viewBox="0 0 24 24"
                >
                  <path
                    stroke-linecap="round"
                    stroke-linejoin="round"
                    stroke-width="2"
                    d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2"
                  />
                </svg>
                <span><strong class="text-white">{@recipe_count}</strong> recipes in DB</span>
              </span>
              <%= if @enqueued_count do %>
                <span class="inline-flex items-center gap-1.5 text-emerald-400">
                  <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M5 13l4 4L19 7"
                    />
                  </svg>
                  <span><strong>{@enqueued_count}</strong> jobs enqueued</span>
                </span>
              <% end %>
            </div>
          </div>

          <button
            phx-click="recalculate_all_nutrients"
            data-confirm={"Re-run nutrient calculations for all #{@recipe_count} recipes? This will enqueue #{@recipe_count} background jobs."}
            class={[
              "flex-shrink-0 inline-flex items-center gap-2 px-5 py-2.5 rounded-xl text-sm font-semibold transition",
              if(@running,
                do: "bg-ink-panel2 text-parchment-dim cursor-not-allowed",
                else: "bg-paprika hover:bg-paprika-soft text-white"
              )
            ]}
            disabled={@running}
          >
            <svg
              class={["w-4 h-4", if(@running, do: "animate-spin")]}
              fill="none"
              stroke="currentColor"
              viewBox="0 0 24 24"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                stroke-width="2"
                d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15"
              />
            </svg>
            {if @running, do: "Jobs enqueued", else: "Recalculate all"}
          </button>
        </div>

        <%= if @job_status == :enqueued do %>
          <div class="mt-4 p-4 rounded-xl bg-emerald-500/10 border border-emerald-500/30 text-emerald-300 text-sm">
            <strong>{@enqueued_count} Oban jobs</strong>
            have been enqueued.
            Processing happens in the background — check the Oban dashboard or server logs for progress.
            Each job recalculates and saves nutrients <strong>and nutrient-claim badges</strong>
            for one recipe.
          </div>
        <% end %>
      </div>

      <!-- Ingredient Interaction Backfill -->
      <%!-- 10-E: the nutrients stored on each logged food (calendar meals, plans
           sent to clients) are computed when the food is saved; after a fix to
           the calculation (e.g. a total fat with no fatty-acid breakdown read
           as 0 g) they are recomputed here. --%>
      <div id="meal-food-nutrients" class="bg-ink-panel border border-ink-panel2 rounded-2xl p-6">
        <div class="flex items-start justify-between gap-4">
          <div>
            <h2 class="text-lg font-semibold text-white">
              Recalculate Logged-Food Nutrients
            </h2>
            <p class="text-parchment-dim text-sm mt-1 max-w-lg">
              Re-computes the nutrients stored on every food logged on a meal (the calendar,
              and plans nutritionists send). One background job per logged food. Run it after
              a fix to the nutrient calculation, together with the recipe recalculation above.
            </p>
            <p class="mt-3 text-sm text-parchment-dim">
              <strong class="text-white">{@meal_food_count}</strong>
              logged foods
              <span :if={@meal_food_enqueued} class="ml-2 text-emerald-400">
                · <strong>{@meal_food_enqueued}</strong> jobs enqueued
              </span>
            </p>
          </div>
          <button
            id="recalculate-meal-food-nutrients"
            phx-click="recalculate_meal_food_nutrients"
            data-confirm={"Re-compute nutrients for all #{@meal_food_count} logged foods? This enqueues #{@meal_food_count} background jobs."}
            disabled={@meal_food_enqueued != nil}
            class={[
              "flex-shrink-0 inline-flex items-center gap-2 px-5 py-2.5 rounded-xl text-sm font-semibold transition",
              if(@meal_food_enqueued,
                do: "bg-ink-panel2 text-parchment-dim cursor-not-allowed",
                else: "bg-paprika hover:bg-paprika-soft text-white"
              )
            ]}
          >
            Recalculate
          </button>
        </div>
      </div>

      <div class="bg-ink-panel border border-ink-panel2 rounded-2xl p-6">
        <div class="flex items-start justify-between gap-4">
          <div>
            <h2 class="text-lg font-semibold text-white">Backfill Ingredient Interactions</h2>
            <p class="text-parchment-dim text-sm mt-1 max-w-lg">
              Re-computes stored nutrient interaction badges for every recipe.
              Interactions are derived from the recipe's existing nutrient data — no ingredient
              DB queries are needed. Use this after updating interaction rules or after running
              a nutrient recalculation to propagate fresh results.
            </p>
            <div class="mt-3 flex items-center gap-3 text-sm text-parchment-dim">
              <span class="inline-flex items-center gap-1.5">
                <svg
                  class="w-4 h-4 text-paprika"
                  fill="none"
                  stroke="currentColor"
                  viewBox="0 0 24 24"
                >
                  <path
                    stroke-linecap="round"
                    stroke-linejoin="round"
                    stroke-width="2"
                    d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2"
                  />
                </svg>
                <span><strong class="text-white">{@recipe_count}</strong> recipes in DB</span>
              </span>
              <%= if @interactions_enqueued_count do %>
                <span class="inline-flex items-center gap-1.5 text-emerald-400">
                  <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M5 13l4 4L19 7"
                    />
                  </svg>
                  <span><strong>{@interactions_enqueued_count}</strong> jobs enqueued</span>
                </span>
              <% end %>
            </div>
          </div>

          <button
            phx-click="recalculate_all_interactions"
            data-confirm={"Backfill ingredient interactions for all #{@recipe_count} recipes? This will enqueue #{@recipe_count} background jobs."}
            class={[
              "flex-shrink-0 inline-flex items-center gap-2 px-5 py-2.5 rounded-xl text-sm font-semibold transition",
              if(@interactions_running,
                do: "bg-ink-panel2 text-parchment-dim cursor-not-allowed",
                else: "bg-paprika hover:bg-paprika-soft text-white"
              )
            ]}
            disabled={@interactions_running}
          >
            <svg
              class={["w-4 h-4", if(@interactions_running, do: "animate-spin")]}
              fill="none"
              stroke="currentColor"
              viewBox="0 0 24 24"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                stroke-width="2"
                d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15"
              />
            </svg>
            {if @interactions_running, do: "Jobs enqueued", else: "Backfill all"}
          </button>
        </div>

        <%= if @interactions_job_status == :enqueued do %>
          <div class="mt-4 p-4 rounded-xl bg-emerald-500/10 border border-emerald-500/30 text-emerald-300 text-sm">
            <strong>{@interactions_enqueued_count} Oban jobs</strong> have been enqueued.
            Processing happens in the background — check server logs for progress.
            Each job recomputes interactions from the recipe's stored nutrient data and saves the result.
          </div>
        <% end %>
      </div>

      <!-- Recipe Embedding Backfill -->
      <div class="bg-ink-panel border border-ink-panel2 rounded-2xl p-6">
        <div class="flex items-start justify-between gap-4">
          <div>
            <h2 class="text-lg font-semibold text-white">Backfill Recipe Embeddings</h2>
            <p class="text-parchment-dim text-sm mt-1 max-w-lg">
              Generates semantic vector embeddings for all recipes that don't have one yet.
              Embeddings power the AI agents' semantic recipe search — required for
              nutritionist and user meal plan generation to work well.
              Each recipe is processed as a background Oban job via OpenAI.
            </p>
            <div class="mt-3 flex items-center gap-3 text-sm text-parchment-dim">
              <span class="inline-flex items-center gap-1.5">
                <svg
                  class="w-4 h-4 text-paprika"
                  fill="none"
                  stroke="currentColor"
                  viewBox="0 0 24 24"
                >
                  <path
                    stroke-linecap="round"
                    stroke-linejoin="round"
                    stroke-width="2"
                    d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2"
                  />
                </svg>
                <span><strong class="text-white">{@recipe_count}</strong> recipes total</span>
              </span>
              <span class={[
                "inline-flex items-center gap-1.5",
                if(@embeddings_missing > 0, do: "text-amber-400", else: "text-emerald-400")
              ]}>
                <%= if @embeddings_missing > 0 do %>
                  <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M12 9v2m0 4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z"
                    />
                  </svg>
                  <span><strong>{@embeddings_missing}</strong> missing embeddings</span>
                <% else %>
                  <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M5 13l4 4L19 7"
                    />
                  </svg>
                  <span>All recipes embedded</span>
                <% end %>
              </span>
              <%= if @embeddings_enqueued_count do %>
                <span class="inline-flex items-center gap-1.5 text-emerald-400">
                  <svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M5 13l4 4L19 7"
                    />
                  </svg>
                  <span><strong>{@embeddings_enqueued_count}</strong> jobs enqueued</span>
                </span>
              <% end %>
            </div>
          </div>

          <button
            phx-click="backfill_embeddings"
            data-confirm={"Generate embeddings for #{@embeddings_missing} recipes? Each recipe will call the OpenAI API as a background job."}
            class={[
              "flex-shrink-0 inline-flex items-center gap-2 px-5 py-2.5 rounded-xl text-sm font-semibold transition",
              if(@embeddings_running || @embeddings_missing == 0,
                do: "bg-ink-panel2 text-parchment-dim cursor-not-allowed",
                else: "bg-paprika hover:bg-paprika-soft text-white"
              )
            ]}
            disabled={@embeddings_running || @embeddings_missing == 0}
          >
            <svg
              class={["w-4 h-4", if(@embeddings_running, do: "animate-spin")]}
              fill="none"
              stroke="currentColor"
              viewBox="0 0 24 24"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                stroke-width="2"
                d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15"
              />
            </svg>
            <%= cond do %>
              <% @embeddings_running -> %>
                Jobs enqueued
              <% @embeddings_missing == 0 -> %>
                Up to date
              <% true -> %>
                Backfill {@embeddings_missing} recipes
            <% end %>
          </button>
        </div>

        <%= if @embeddings_job_status == :enqueued do %>
          <div class="mt-4 p-4 rounded-xl bg-emerald-500/10 border border-emerald-500/30 text-emerald-300 text-sm">
            <strong>{@embeddings_enqueued_count} Oban jobs</strong>
            have been enqueued in the <code>:default</code>
            queue.
            Each job calls the OpenAI embeddings API and stores the result in the database.
            Check server logs for progress — new recipes will automatically get embeddings going forward.
          </div>
        <% end %>
      </div>
    </div>
    """
  end
end
