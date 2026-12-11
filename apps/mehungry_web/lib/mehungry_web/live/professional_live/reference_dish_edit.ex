defmodule MehungryWeb.ProfessionalLive.ReferenceDishEdit do
  @moduledoc """
  Admin editor for one reference dish (`Mehungry.Food.ReferenceDishes`,
  `/professional/reference-dishes/:key/edit`): our recipe in the shared
  `MehungryWeb.RecipeFormComponent` (ingredients, units, amounts, steps — all
  editable) beside the reference recipe's own ingredient lines and the
  ingredient warnings (`Mehungry.Food.ReferenceDishWarnings`), the same
  side-by-side layout as the third-party import reviews (UniTools, Gutenberg,
  MyPlate).

  Save updates the existing recipe in place (`Food.update_recipe/2`): it keeps
  its owner, visibility, source and reference link, which the form doesn't
  submit. Nutrition is recalculated in the background, so the kcal check
  catches up a few seconds after a save.
  """
  use MehungryWeb, :live_view

  require Logger

  alias Mehungry.Food
  alias Mehungry.Food.{MacroAdapter, Recipe, RecipeIngredient, ReferenceDishes}
  alias MehungryWeb.ProfessionalLive.ReferenceDishes, as: CatalogueLive

  @impl true
  def mount(%{"key" => key}, _session, socket) do
    case {ReferenceDishes.get_dish(key), ReferenceDishes.get_row_with_recipe(key)} do
      {%{} = dish, %{recipe: %Recipe{}} = row} ->
        {:ok,
         socket
         |> assign(:page_title, "Edit #{dish["name"]}")
         # The admin live_session has no RestoreLocale; search ingredients in English.
         |> assign(:current_language, "en")
         |> assign(:image_upload, nil)
         |> assign(:dish, dish)
         |> allow_upload(:image,
           accept: :any,
           max_entries: 1,
           max_file_size: 9_000_000,
           auto_upload: false,
           external: &presign_upload/2
         )
         |> load(row)}

      _ ->
        {:ok,
         socket
         |> put_flash(:error, "That dish has no recipe to edit yet.")
         |> push_navigate(to: ~p"/professional/reference-dishes")}
    end
  end

  # The saved row: the warnings panel reads it, the form starts from its recipe.
  defp load(socket, row) do
    recipe = Food.get_recipe!(row.recipe_id) |> put_unit_selections()

    socket
    |> assign(:row, row)
    |> assign(:warnings, ReferenceDishes.warnings(row))
    |> assign(:macros, MacroAdapter.per_serving_macros(row.recipe))
    |> init(recipe)
  end

  # ── form events (RecipeFormComponent bubbles these to its parent) ─────────

  @impl true
  def handle_event("validate", %{"recipe" => recipe_params}, socket) do
    changeset =
      socket.assigns.recipe
      |> Food.validation_changeset(
        Map.put(recipe_params, "user_id", socket.assigns.recipe.user_id)
      )
      |> struct!(action: :validate)

    {:noreply, assign(socket, :f, to_form(changeset))}
  end

  def handle_event("save", %{"ingredient" => recipe_params}, socket),
    do: handle_action(socket, recipe_params)

  def handle_event("save", %{"recipe" => recipe_params}, socket),
    do: handle_action(socket, recipe_params)

  def handle_event("delete-image", _, socket) do
    recipe = Map.put(socket.assigns.recipe, :image_url, nil)
    {:noreply, init(socket, recipe)}
  end

  def handle_event("cancel-upload", %{"ref" => ref}, socket),
    do: {:noreply, cancel_upload(socket, :image, ref)}

  # "Clear form" goes back to the saved recipe (discards unsaved edits).
  def handle_event("clear-form", _, socket),
    do: {:noreply, load(socket, ReferenceDishes.get_row_with_recipe(socket.assigns.dish["key"]))}

  def handle_event("other", _, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:select_id, id, component_id}, socket) do
    send_update(MehungryWeb.IngredientComponent, id: component_id, new_ingredient_id: id)
    {:noreply, socket}
  end

  # Add/remove of ingredient and step rows come through the "save" submit with
  # an `_action`; anything else is a real save.
  defp handle_action(socket, params) do
    case params["_action"] do
      "add_ingredient" -> rebuild_form(socket, add_row(params, "recipe_ingredients"))
      "remove_ingredient:" <> i -> rebuild_form(socket, drop_row(params, "recipe_ingredients", i))
      "add_step" -> rebuild_form(socket, add_row(params, "steps"))
      "remove_step:" <> i -> rebuild_form(socket, drop_row(params, "steps", i))
      _ -> save_recipe(socket, params)
    end
  end

  defp save_recipe(socket, params) do
    image =
      consume_uploaded_entries(socket, :image, fn %{public_url: url}, _entry -> {:ok, url} end)
      |> List.first()

    params =
      params
      |> then(&if(image, do: Map.put(&1, "image_url", image), else: &1))
      # The edit keeps the recipe's owner (the bot account), not the admin.
      |> Map.put("user_id", socket.assigns.recipe.user_id)
      |> filter_empty_steps()
      |> Map.drop(~w(recipe_ingredients_sort recipe_ingredients_drop steps_sort steps_drop))

    case Food.update_recipe(socket.assigns.recipe, params) do
      {:ok, %Recipe{} = recipe} ->
        Logger.info(
          "[reference_dish_edit] saved dish=#{socket.assigns.dish["key"]} recipe_id=#{recipe.id}"
        )

        row = ReferenceDishes.get_row_with_recipe(socket.assigns.dish["key"])

        {:noreply,
         socket
         |> load(row)
         |> put_flash(
           :info,
           "Saved. Nutrition is recalculated in the background; reload in a few seconds for the new kcal."
         )}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:f, to_form(%{changeset | action: :update}))
         |> put_flash(:error, save_error_flash(changeset))}
    end
  end

  # ── form helpers (as in the import reviews and the recipe editor) ─────────

  defp init(socket, recipe) do
    changeset = recipe |> Recipe.changeset(%{}) |> struct!(action: :validate)

    socket
    |> assign(:recipe, recipe)
    |> assign(:f, to_form(changeset))
  end

  defp rebuild_form(socket, params) do
    changeset =
      socket.assigns.recipe
      |> Food.validation_changeset(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :f, to_form(changeset))}
  end

  defp add_row(params, field), do: Map.update(params, "#{field}_sort", ["new"], &(&1 ++ ["new"]))

  defp drop_row(params, field, index),
    do: Map.update(params, "#{field}_drop", [index], &(&1 ++ [index]))

  defp filter_empty_steps(params) do
    steps =
      params
      |> Map.get("steps", %{})
      |> Enum.reject(fn {_k, v} -> v["description"] in [nil, ""] end)
      |> Map.new()

    Map.put(params, "steps", steps)
  end

  # The unit dropdown shows each line's saved unit or portion.
  defp put_unit_selections(%Recipe{recipe_ingredients: ris} = recipe) when is_list(ris) do
    %Recipe{
      recipe
      | recipe_ingredients:
          Enum.map(ris, &Map.put(&1, :unit_selection, RecipeIngredient.unit_selection_value(&1)))
    }
  end

  defp save_error_flash(changeset) do
    case MehungryWeb.RecipeFormComponent.save_error_messages(changeset) do
      [] -> "Couldn't save the recipe — please review the form and try again."
      msgs -> "Couldn't save: " <> Enum.join(msgs, " · ")
    end
  end

  defp presign_upload(entry, %{assigns: %{uploads: uploads}} = socket) do
    meta =
      MehungryWeb.Uploads.meta(
        entry,
        MehungryWeb.Uploads.recipe_image_key(entry),
        uploads.image.max_file_size
      )

    {:ok, meta, socket}
  end

  # ── view ──────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-ink text-parchment">
      <div class="container mx-auto px-4 py-4 space-y-4">
        <div class="flex items-center justify-between gap-3 flex-wrap">
          <div>
            <h1 class="text-2xl font-semibold text-parchment">{@dish["name"]}</h1>
            <p class="text-sm text-parchment-dim mt-1">
              Fix the ingredients, units and amounts against the reference, then Save.
              <span class="text-parchment">{status_text(@row.status)}</span>
            </p>
          </div>
          <.link
            navigate={~p"/professional/reference-dishes"}
            class="px-3 py-2 rounded-full text-sm text-parchment-dim hover:text-parchment border border-ink-panel2"
          >
            ← Greek dish catalogue
          </.link>
        </div>

        <div class="grid grid-cols-1 lg:grid-cols-5 gap-6 items-start">
          <div class="order-2 lg:order-1 lg:col-span-3">
            <p class="text-xs font-semibold uppercase tracking-wider text-parchment-dim mb-2">
              Our recipe (editable)
            </p>
            <.live_component
              module={MehungryWeb.RecipeFormComponent}
              uploads={@uploads}
              id="recipe-form"
              recipe={@recipe}
              f={@f}
              search_language={@current_language}
              current_user_id={@current_user.id}
              spoonacular_unmatched={[]}
              stacked={true}
            />
          </div>

          <aside class="order-1 lg:order-2 lg:col-span-2 lg:sticky lg:top-4 space-y-4">
            <section
              id="reference-panel"
              class="bg-ink-panel border border-ink-panel2 rounded-xl p-4 space-y-2"
            >
              <h2 class="text-xs uppercase tracking-wide text-parchment-dim">Reference</h2>
              <div class="text-sm text-parchment font-medium">{@row.source_title}</div>
              <a
                href={@dish["url"]}
                target="_blank"
                rel="noopener"
                class="text-xs text-paprika-soft hover:underline break-all"
              >
                {@dish["url"]}
              </a>
              <ul class="text-sm text-parchment space-y-1 list-disc pl-4">
                <li :for={line <- @row.source_ingredients}>{line}</li>
              </ul>
            </section>

            <section
              id="saved-panel"
              class="bg-ink-panel border border-ink-panel2 rounded-xl p-4 space-y-2"
            >
              <h2 class="text-xs uppercase tracking-wide text-parchment-dim">
                Saved now · {@row.recipe.servings} servings
                <span :if={@macros[:kcal] && @macros.kcal > 0}>
                  · {round(@macros.kcal)} kcal per serving
                </span>
              </h2>
              <ul :if={@warnings.recipe != []} class="text-xs text-rose-300 space-y-0.5">
                <li :for={msg <- @warnings.recipe}>⚠ {msg}</li>
              </ul>
              <ul class="text-sm text-parchment space-y-1">
                <li
                  :for={ri <- @row.recipe.recipe_ingredients}
                  id={"saved-line-#{ri.id}"}
                  class={[
                    "px-2 py-1 rounded-md border",
                    if(@warnings.lines[ri.id],
                      do: "border-rose-500/40 bg-rose-500/10",
                      else: "border-transparent"
                    )
                  ]}
                >
                  {CatalogueLive.ingredient_line(ri)}
                  <span
                    :for={msg <- @warnings.lines[ri.id] || []}
                    class="block text-xs text-rose-300"
                  >
                    ⚠ {msg}
                  </span>
                </li>
              </ul>
              <p
                :if={@warnings.recipe == [] and @warnings.lines == %{}}
                class="text-xs text-basil"
              >
                No warnings.
              </p>
            </section>
          </aside>
        </div>
      </div>
    </div>
    """
  end

  defp status_text("approved"),
    do: "Approved: the recipe is public, a save changes it for everyone."

  defp status_text("pending_review"), do: "Waiting for review (private)."
  defp status_text("rejected"), do: "Rejected (private)."
  defp status_text(_), do: ""
end
