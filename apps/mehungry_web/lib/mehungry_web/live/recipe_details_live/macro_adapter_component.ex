defmodule MehungryWeb.MacroAdapterComponent do
  @moduledoc """
  "Adapt to my macros" panel: the person enters kcal per serving and a
  protein / carbs / fat split, sees the recipe's driver ingredients rescaled
  (original vs adapted, with the resulting macros and how close they land),
  and can save the result as a private copy. All the maths is
  `Mehungry.Food.MacroAdapter` — this component only collects the target and
  shows the result.

  Assigns:
    * `:recipe` — the recipe (with `:servings` and `:nutrients`)
    * `:current_user` — nil for a visitor (preview works, saving asks to log in)
    * `:ingredient_display_names` — optional `ingredient_id => name` map
    * `:save_for` — `:self` (default: the copy is the viewer's, and the page
      navigates to it) or `{:notify, owner_id, context}`: the copy is owned
      by `owner_id` and the parent LiveView gets
      `{MehungryWeb.MacroAdapterComponent, :saved, copy, context}` (the
      nutritionist screens, which then repoint the client's meal). That copy
      is `meal_only`: it lives on the meal, not in the client's recipe lists
    * `:start_open` — render the form open (default false)
    * `:my_target` / `:my_target_label` — optional `%{kcal: n}` shortcut and its
      button label (default: the viewer's own daily target ÷ 3 meals)
    * `:closable` — show the panel's own close button (default true; false
      when the panel sits in a dialog that has its own)
    * `:title` — the panel heading (default "Adapt to my macros"; the
      nutritionist screens say whose macros it is)
  """
  use MehungryWeb, :live_component

  alias Mehungry.Food
  alias Mehungry.Food.MacroAdapter

  # ── Render ────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} class="mt-4">
      <button
        :if={!@open}
        type="button"
        phx-click="open"
        phx-target={@myself}
        class="inline-flex items-center gap-1.5 rounded-full border border-basil/50 px-3 py-1.5 text-xs font-semibold text-basil hover:bg-basil/10 transition-colors"
      >
        <.icon name="hero-adjustments-horizontal" class="w-4 h-4" />
        {@title || gettext("Adapt to my macros")}
      </button>

      <div :if={@open} class="rounded-xl border border-ink-panel2 bg-ink-panel2/40 p-4 space-y-4">
        <div class="flex items-start justify-between gap-3">
          <div>
            <p class="font-mono text-[0.7rem] tracking-[0.14em] uppercase text-basil">
              {@title || gettext("Adapt to my macros")}
            </p>
            <p class="text-xs text-parchment-dim mt-1">
              {gettext(
                "Set calories per serving and how they split. The ingredients that carry the protein, carbs and fat are rescaled; the rest stay as they are."
              )}
            </p>
          </div>
          <button
            :if={@closable}
            type="button"
            phx-click="close"
            phx-target={@myself}
            aria-label={gettext("Close")}
            class="text-parchment-dim hover:text-parchment"
          >
            <.icon name="hero-x-mark" class="w-5 h-5" />
          </button>
        </div>

        <.form
          for={@form}
          id={@id <> "-form"}
          phx-submit="adapt"
          phx-change="change"
          phx-target={@myself}
          class="space-y-3"
        >
          <div class="grid grid-cols-2 sm:grid-cols-4 gap-3">
            <.target_input field={@form[:kcal]} label={gettext("kcal / serving")} step="1" />
            <.target_input field={@form[:protein_pct]} label={gettext("Protein %")} step="1" />
            <.target_input field={@form[:carbs_pct]} label={gettext("Carbs %")} step="1" />
            <.target_input field={@form[:fat_pct]} label={gettext("Fat %")} step="1" />
          </div>
          <p class={["text-xs", (@split_sum == 100 && "text-parchment-dim") || "text-amber-300"]}>
            {gettext("Split total: %{sum}%", sum: @split_sum)}
            <span :if={@split_sum != 100}>· {gettext("it must add up to 100%")}</span>
          </p>
          <div class="flex flex-wrap items-center gap-2">
            <button
              type="submit"
              class="rounded-full bg-paprika px-4 py-1.5 text-sm font-semibold text-white hover:bg-paprika/90"
            >
              {gettext("Adapt")}
            </button>
            <button
              :if={@my_target}
              type="button"
              phx-click="use_my_target"
              phx-target={@myself}
              class="rounded-full border border-ink-panel2 px-3 py-1.5 text-xs text-parchment hover:bg-ink-panel2"
            >
              {@my_target_label || gettext("Use my targets (%{kcal} kcal)", kcal: @my_target.kcal)}
            </button>
          </div>
        </.form>

        <p :if={@error} id={@id <> "-error"} class="text-sm text-amber-300">{@error}</p>

        <div :if={@result} id={@id <> "-result"} class="space-y-4">
          <.fit_badge fit={@result.fit} />

          <div class="overflow-x-auto">
            <table class="w-full text-sm">
              <thead>
                <tr class="text-left text-parchment-dim text-xs">
                  <th class="py-1 pr-2 font-normal">{gettext("Per serving")}</th>
                  <th class="py-1 px-2 font-normal text-right">{gettext("Original")}</th>
                  <th class="py-1 px-2 font-normal text-right">{gettext("Target")}</th>
                  <th class="py-1 pl-2 font-normal text-right">{gettext("Adapted")}</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={{key, label, unit} <- macro_rows()} class="border-t border-ink-panel2">
                  <td class="py-1 pr-2 text-parchment">{label}</td>
                  <td class="py-1 px-2 text-right text-parchment-dim">
                    {fmt(@result.original[key])}{unit}
                  </td>
                  <td class="py-1 px-2 text-right text-parchment-dim">
                    {fmt(@result.target_macros[key])}{unit}
                  </td>
                  <td class="py-1 pl-2 text-right font-semibold text-parchment">
                    {fmt(@result.adapted[key])}{unit}
                  </td>
                </tr>
              </tbody>
            </table>
          </div>

          <div class="flex items-baseline justify-between gap-3 px-2 text-xs text-parchment-dim">
            <span>
              {ngettext(
                "Whole recipe (%{count} serving)",
                "Whole recipe (%{count} servings)",
                @result.servings
              )}
            </span>
            <span>{gettext("per serving")}</span>
          </div>
          <ul class="space-y-1 text-sm" id={@id <> "-ingredients"}>
            <li
              :for={i <- @result.ingredients}
              class={[
                "flex items-baseline justify-between gap-3 rounded-lg px-2 py-1",
                i.changed && "bg-basil/10"
              ]}
            >
              <span class={[(i.changed && "text-parchment") || "text-parchment-dim"]}>
                {Map.get(@ingredient_display_names, i.ingredient_id) || i.name}
              </span>
              <span class="whitespace-nowrap">
                <span :if={i.changed} class="text-parchment-dim line-through mr-1">
                  {fmt(i.old_quantity)} {i.unit}
                </span>
                <span class={[(i.changed && "font-semibold text-basil") || "text-parchment-dim"]}>
                  {fmt(i.new_quantity)} {i.unit}
                </span>
                <span
                  :if={i.new_grams_per_serving}
                  class="ml-2 inline-block min-w-[4.5rem] text-right tabular-nums text-parchment-dim"
                >
                  <span :if={i.changed and i.old_grams_per_serving} class="sr-only">
                    {gettext("was %{grams} g", grams: i.old_grams_per_serving)}
                  </span>
                  {gettext("%{grams} g", grams: i.new_grams_per_serving)}
                </span>
              </span>
            </li>
          </ul>

          <ul :if={@result.notes != []} class="text-xs text-parchment-dim space-y-1">
            <li :for={note <- @result.notes}>{note_text(note)}</li>
          </ul>

          <div class="flex flex-wrap items-center gap-2">
            <button
              type="button"
              phx-click="save"
              phx-target={@myself}
              phx-disable-with={gettext("Saving…")}
              class="rounded-full bg-basil px-4 py-1.5 text-sm font-semibold text-ink hover:bg-basil/90"
            >
              {save_label(@save_for)}
            </button>
            <span class="text-xs text-parchment-dim">
              {gettext("The original recipe is not changed.")}
            </span>
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :step, :string, default: "1"

  defp target_input(assigns) do
    ~H"""
    <label class="block">
      <span class="block text-xs text-parchment-dim mb-1">{@label}</span>
      <input
        type="number"
        name={@field.name}
        id={@field.id}
        value={@field.value}
        min="0"
        step={@step}
        inputmode="numeric"
        class="w-full rounded-lg border border-ink-panel2 bg-ink px-2 py-1.5 text-parchment text-sm"
      />
    </label>
    """
  end

  attr :fit, :atom, required: true

  defp fit_badge(assigns) do
    ~H"""
    <p class={[
      "inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-semibold",
      @fit == :exact && "bg-basil/15 text-basil",
      @fit == :close && "bg-amber-500/15 text-amber-300",
      @fit == :partial && "bg-paprika/15 text-paprika"
    ]}>
      {fit_text(@fit)}
    </p>
    """
  end

  defp macro_rows do
    [
      {:kcal, gettext("Calories"), " kcal"},
      {:protein_g, gettext("Protein"), " g"},
      {:carbs_g, gettext("Carbs"), " g"},
      {:fat_g, gettext("Fat"), " g"}
    ]
  end

  defp fit_text(:exact), do: gettext("On target (within 5%)")
  defp fit_text(:close), do: gettext("Close to target (within 15%)")

  defp fit_text(:partial),
    do: gettext("As close as this recipe gets — its ingredients can't reach this split")

  defp note_text(:bounded_by_limits),
    do: gettext("Some ingredients hit the limit of how far they can change (¼× to 3×).")

  defp note_text(:low_nutrient_coverage),
    do: gettext("Some ingredients have no nutrition data, so the numbers are approximate.")

  defp note_text(_), do: nil

  defp save_label({:notify, _owner, _context}), do: gettext("Use for this meal")
  defp save_label(_), do: gettext("Save as my copy")

  defp fmt(nil), do: "–"
  defp fmt(n) when is_integer(n), do: Integer.to_string(n)

  defp fmt(n) when is_float(n) do
    if n == Float.round(n),
      do: n |> round() |> Integer.to_string(),
      else:
        :erlang.float_to_binary(n, decimals: 1)
        |> String.trim_trailing("0")
        |> String.trim_trailing(".")
  end

  # ── Update ────────────────────────────────────────────────────────────────

  @impl true
  def update(assigns, socket) do
    recipe_changed? =
      match?(%{id: _}, socket.assigns[:recipe]) and socket.assigns.recipe.id != assigns.recipe.id

    socket =
      socket
      |> assign(assigns)
      |> assign_new(:ingredient_display_names, fn -> %{} end)
      |> assign_new(:save_for, fn -> :self end)
      |> assign_new(:start_open, fn -> false end)
      |> assign_new(:my_target_label, fn -> nil end)
      |> assign_new(:title, fn -> nil end)
      |> assign_new(:closable, fn -> true end)
      |> assign_new(:my_target, fn -> my_target(assigns[:current_user]) end)

    socket =
      if recipe_changed? or is_nil(socket.assigns[:form]) do
        target = MacroAdapter.suggested_target(assigns.recipe)

        socket
        |> assign(:open, socket.assigns.start_open)
        |> assign(:result, nil)
        |> assign(:error, nil)
        |> assign_target(stringify(target))
      else
        socket
      end

    {:ok, socket}
  end

  @impl true
  def handle_event("open", _params, socket), do: {:noreply, assign(socket, :open, true)}
  def handle_event("close", _params, socket), do: {:noreply, assign(socket, :open, false)}

  def handle_event("change", %{"target" => params}, socket) do
    {:noreply, assign_target(socket, params)}
  end

  def handle_event("use_my_target", _params, socket) do
    params = Map.merge(socket.assigns.form.params, stringify(socket.assigns.my_target))
    {:noreply, socket |> assign_target(params) |> run_adapt(params)}
  end

  def handle_event("adapt", %{"target" => params}, socket) do
    {:noreply, socket |> assign_target(params) |> run_adapt(params)}
  end

  def handle_event("save", _params, socket) do
    %{recipe: recipe, current_user: user, save_for: save_for} = socket.assigns
    params = socket.assigns.form.params

    case {save_for, user} do
      {_, nil} ->
        {:noreply, assign(socket, :error, gettext("Log in to save your adapted copy."))}

      {{:notify, owner_id, context}, _user} ->
        case Food.save_adapted_copy(recipe.id, params, owner_id, meal_only: true) do
          {:ok, copy, _adaptation} ->
            send(self(), {__MODULE__, :saved, copy, context})
            # The parent closes the modal; collapsing here first flashed the
            # empty "Adapt…" card while the modal faded out.
            {:noreply, socket}

          error ->
            {:noreply, assign(socket, :error, error_text(error))}
        end

      {:self, user} ->
        case Food.save_adapted_copy(recipe.id, params, user.id) do
          {:ok, copy, _adaptation} ->
            {:noreply,
             socket
             |> put_flash(:info, gettext("Saved “%{title}” to your recipes.", title: copy.title))
             |> push_navigate(to: "/profile/show_recipe/#{copy.id}")}

          error ->
            {:noreply, assign(socket, :error, error_text(error))}
        end
    end
  end

  defp run_adapt(socket, params) do
    case Food.adapt_recipe(socket.assigns.recipe, params) do
      {:ok, result} -> assign(socket, result: result, error: nil)
      error -> assign(socket, result: nil, error: error_text(error))
    end
  end

  defp assign_target(socket, params) do
    params = Map.take(params, ~w(kcal protein_pct carbs_pct fat_pct))

    sum =
      ~w(protein_pct carbs_pct fat_pct)
      |> Enum.map(fn k ->
        case Float.parse(to_string(params[k] || "")) do
          {n, _} -> n
          :error -> 0
        end
      end)
      |> Enum.sum()
      |> round()

    socket
    |> assign(:form, to_form(params, as: :target))
    |> assign(:split_sum, sum)
  end

  defp stringify(target),
    do: Map.new(target, fn {k, v} -> {to_string(k), to_string(round(v))} end)

  # The viewer's own per-meal energy: their daily target over three main meals,
  # keeping the split they have entered.
  defp my_target(nil), do: nil

  defp my_target(user) do
    case Mehungry.Accounts.get_user_profile_by_user_id(user.id) do
      %{daily_calorie_target: daily} when is_integer(daily) and daily > 0 ->
        %{kcal: MacroAdapter.meal_kcal(daily, nil)}

      _ ->
        nil
    end
  end

  defp error_text({:error, :invalid_target}),
    do: gettext("Enter calories between 50 and 5000 and a split that adds up to 100%.")

  defp error_text({:error, :no_nutrient_data}),
    do: gettext("This recipe has no nutrition data to adapt.")

  defp error_text({:error, :no_adjustable_ingredients}),
    do:
      gettext("None of this recipe's ingredients carries enough protein, carbs or fat to adapt.")

  defp error_text(_), do: gettext("Could not save the adapted recipe. Please try again.")
end
