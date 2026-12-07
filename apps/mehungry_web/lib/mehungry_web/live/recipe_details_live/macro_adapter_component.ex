defmodule MehungryWeb.MacroAdapterComponent do
  @moduledoc """
  "Adapt to my macros" panel: the person enters kcal per serving and a
  protein / carbs / fat split, sees the recipe's driver ingredients rescaled
  (original vs adapted, with the resulting macros and how close they land),
  and can save the result as a private copy. All the maths is
  `Mehungry.Food.MacroAdapter` — this component only collects the target and
  shows the result.

  Every amount in the result is editable: typing recalculates the macros at
  once (nothing else moves) and locks that row. A lock keeps a row's amount
  when the person adapts again (a pizza's dough). Saving stores exactly the
  amounts on screen.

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
    * `:portions` — the portions of the recipe a meal has the person eat (the
      client calendar's "Eat"). When set, every number in the panel is for
      what is eaten: the kcal typed, the original / target / adapted macros,
      and the ingredient amounts and grams. The core (`MacroAdapter`) works
      per serving and on whole-recipe amounts, so the panel converts at the
      boundary (`core_target/2`, `current_quantities/1`). Nil (the recipe
      page): per serving, with whole-recipe amounts.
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
            <p :if={!@portions} class="text-xs text-parchment-dim mt-1">
              {gettext(
                "Set calories per serving and how they split. The ingredients that carry the protein, carbs and fat are rescaled; the rest stay as they are."
              )}
            </p>
            <p :if={@portions} class="text-xs text-parchment-dim mt-1">
              {gettext(
                "Set the calories eaten in this meal (%{portions}) and how they split. The ingredients that carry the protein, carbs and fat are rescaled; the rest stay as they are.",
                portions: portions_text(@portions)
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
            <.target_input
              field={@form[:kcal]}
              label={(@portions && gettext("kcal eaten")) || gettext("kcal / serving")}
              step="1"
            />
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
            <button
              :if={MapSet.size(@locked) > 0}
              type="button"
              phx-click="reset_locks"
              phx-target={@myself}
              class="rounded-full border border-ink-panel2 px-3 py-1.5 text-xs text-parchment hover:bg-ink-panel2"
            >
              <.icon name="hero-lock-open" class="w-3.5 h-3.5 -mt-0.5" />
              {gettext("Unlock all")}
            </button>
          </div>
          <p :if={MapSet.size(@locked) > 0} class="text-xs text-parchment-dim">
            {gettext("Locked amounts stay as they are when you adapt again.")}
          </p>
        </.form>

        <p :if={@error} id={@id <> "-error"} class="text-sm text-amber-300">{@error}</p>

        <div :if={@result} id={@id <> "-result"} class="space-y-4">
          <.fit_badge fit={@result.fit} />

          <div class="overflow-x-auto">
            <table class="w-full text-sm">
              <thead>
                <tr class="text-left text-parchment-dim text-xs">
                  <th class="py-1 pr-2 font-normal">
                    {(@portions && eaten_label(@portions)) || gettext("Per serving")}
                  </th>
                  <th class="py-1 px-2 font-normal text-right">{gettext("Original")}</th>
                  <th class="py-1 px-2 font-normal text-right">{gettext("Target")}</th>
                  <th class="py-1 pl-2 font-normal text-right">{gettext("Adapted")}</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={{key, label, unit} <- macro_rows()} class="border-t border-ink-panel2">
                  <td class="py-1 pr-2 text-parchment">{label}</td>
                  <td class="py-1 px-2 text-right text-parchment-dim">
                    {fmt(scale_macro(@result.original[key], key, @macro_scale))}{unit}
                  </td>
                  <td class="py-1 px-2 text-right text-parchment-dim">
                    {fmt(scale_macro(target_value(@result, key), key, @macro_scale))}{unit}
                  </td>
                  <td class="py-1 pl-2 text-right font-semibold text-parchment">
                    {fmt(scale_macro(@result.adapted[key], key, @macro_scale))}{unit}
                  </td>
                </tr>
              </tbody>
            </table>
          </div>

          <div class="flex items-baseline justify-between gap-3 px-2 text-xs text-parchment-dim">
            <span :if={@portions}>{eaten_label(@portions)}</span>
            <span :if={!@portions}>
              {ngettext(
                "Whole recipe (%{count} serving)",
                "Whole recipe (%{count} servings)",
                @result.servings
              )}
            </span>
            <span :if={!@portions}>{gettext("per serving")}</span>
          </div>
          <.form
            for={%{}}
            as={:qty}
            id={@id <> "-quantities"}
            phx-change="edit_quantities"
            phx-submit="edit_quantities"
            phx-target={@myself}
          >
            <p class="px-2 pb-1 text-xs text-parchment-dim">
              {gettext(
                "Change any amount to see its effect; a changed amount is locked so it stays when you adapt again."
              )}
            </p>
            <ul class="space-y-1 text-sm" id={@id <> "-ingredients"}>
              <li
                :for={i <- @result.ingredients}
                id={"#{@id}-row-#{i.recipe_ingredient_id}"}
                class={[
                  "flex flex-wrap items-center justify-between gap-x-3 gap-y-1 rounded-lg px-2 py-1",
                  i.changed && "bg-basil/10"
                ]}
              >
                <label
                  for={"#{@id}-qty-#{i.recipe_ingredient_id}"}
                  class={["min-w-0 flex-1", (i.changed && "text-parchment") || "text-parchment-dim"]}
                >
                  {Map.get(@ingredient_display_names, i.ingredient_id) || i.name}
                </label>
                <span class="flex items-center gap-1.5 whitespace-nowrap">
                  <span :if={i.changed} class="text-xs text-parchment-dim line-through">
                    {fmt_qty(i.old_quantity * @qty_scale)}
                  </span>
                  <input
                    type="number"
                    id={"#{@id}-qty-#{i.recipe_ingredient_id}"}
                    name={"qty[#{i.recipe_ingredient_id}]"}
                    value={shown_quantity(i, @quantities, @qty_scale)}
                    min="0"
                    step="any"
                    inputmode="decimal"
                    phx-debounce="300"
                    aria-invalid={MapSet.member?(@qty_errors, i.recipe_ingredient_id) && "true"}
                    class={[
                      "w-20 rounded-md border bg-ink px-1.5 py-0.5 text-right text-sm tabular-nums",
                      (MapSet.member?(@qty_errors, i.recipe_ingredient_id) &&
                         "border-amber-400 text-amber-300") ||
                        (i.changed && "border-basil/50 font-semibold text-basil") ||
                        "border-ink-panel2 text-parchment"
                    ]}
                  />
                  <span class="text-xs text-parchment-dim">{i.unit}</span>
                  <span class="ml-1 inline-block min-w-[4rem] text-right text-xs tabular-nums text-parchment-dim">
                    <span :if={i.new_grams_per_serving}>
                      <span :if={i.changed and i.old_grams_per_serving} class="sr-only">
                        {gettext("was %{grams} g",
                          grams: scale_grams(i.old_grams_per_serving, @macro_scale)
                        )}
                      </span>
                      {gettext("%{grams} g",
                        grams: scale_grams(i.new_grams_per_serving, @macro_scale)
                      )}
                    </span>
                  </span>
                  <button
                    :if={i.adjustable or MapSet.member?(@locked, i.recipe_ingredient_id)}
                    type="button"
                    phx-click="toggle_lock"
                    phx-value-id={i.recipe_ingredient_id}
                    phx-target={@myself}
                    aria-pressed={to_string(MapSet.member?(@locked, i.recipe_ingredient_id))}
                    aria-label={
                      gettext("Keep the amount of %{name}",
                        name: Map.get(@ingredient_display_names, i.ingredient_id) || i.name
                      )
                    }
                    title={gettext("Keep this amount when adapting again")}
                    class={[
                      "rounded p-0.5",
                      (MapSet.member?(@locked, i.recipe_ingredient_id) && "text-paprika") ||
                        "text-parchment-dim hover:text-parchment"
                    ]}
                  >
                    <.icon
                      name={
                        if MapSet.member?(@locked, i.recipe_ingredient_id),
                          do: "hero-lock-closed",
                          else: "hero-lock-open"
                      }
                      class="w-4 h-4"
                    />
                  </button>
                  <span
                    :if={!(i.adjustable or MapSet.member?(@locked, i.recipe_ingredient_id))}
                    class="inline-block w-5"
                  ></span>
                </span>
              </li>
            </ul>
          </.form>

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

  # What is eaten: the result is per serving (macros) and for the whole recipe
  # (amounts); with `:portions` set, macros are × portions and amounts are
  # × portions ÷ servings (`@macro_scale`, `@qty_scale`; both 1 without it).
  defp scale_macro(nil, _key, _scale), do: nil
  defp scale_macro(v, :kcal, scale), do: round(v * scale)
  defp scale_macro(v, _key, scale), do: Float.round(v * scale * 1.0, 1)

  # The target's kcal unrounded (an eaten target ÷ portions is fractional).
  defp target_value(%{target: %{kcal: kcal}}, :kcal), do: kcal
  defp target_value(result, key), do: result.target_macros[key]

  defp scale_grams(g, scale), do: round(g * scale)

  # The amount in a row's input: what was typed since the last solve, else the
  # result's amount (whole recipe, or eaten with `:portions`).
  defp shown_quantity(i, quantities, qty_scale),
    do: Map.get(quantities, i.recipe_ingredient_id) || fmt_qty(i.new_quantity * qty_scale)

  # Eaten amounts are whole-recipe amounts × portions ÷ servings, so they are
  # rarely round: two decimals below 10 (¼ cup ÷ 4 = 0.06), one above.
  defp fmt_qty(n) when is_number(n) and n < 10 do
    n |> Float.round(2) |> trim_float()
  end

  defp fmt_qty(n) when is_number(n), do: n |> Float.round(1) |> trim_float()

  defp trim_float(n) do
    if n == Float.round(n),
      do: n |> round() |> Integer.to_string(),
      else:
        n
        |> :erlang.float_to_binary(decimals: 2)
        |> String.trim_trailing("0")
        |> String.trim_trailing(".")
  end

  defp eaten_label(portions) do
    gettext("Eaten (%{portions})", portions: portions_text(portions))
  end

  defp portions_text(portions) when portions == 1, do: gettext("1 portion")

  defp portions_text(portions),
    do: gettext("%{count} portions", count: MehungryWeb.NumFmt.num(portions))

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
      |> assign_new(:portions, fn -> nil end)
      |> assign_scales()

    socket =
      if recipe_changed? or is_nil(socket.assigns[:form]) do
        target =
          assigns.recipe
          |> MacroAdapter.suggested_target()
          |> Map.update!(:kcal, &(&1 * socket.assigns.macro_scale))

        socket
        |> assign(:open, socket.assigns.start_open)
        |> assign(:result, nil)
        |> assign(:error, nil)
        |> assign(:applied_target, nil)
        |> assign(:quantities, %{})
        |> assign(:locked, MapSet.new())
        |> assign(:qty_errors, MapSet.new())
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

  # Typing an amount: recalculate with every row held where it is (nothing
  # else moves), and lock the row being typed in.
  def handle_event("edit_quantities", %{"qty" => qty} = params, socket) do
    known = known_ids(socket)
    shown = shown_quantities(socket)

    # The form sends every row; only an amount that differs from what the row
    # shows was typed (a re-sent rounded amount must not move the row).
    typed =
      for {k, v} <- qty,
          {id, ""} <- [Integer.parse(k)],
          id in known,
          v != Map.get(shown, id),
          into: %{},
          do: {id, v}

    locked =
      case params["_target"] do
        ["qty", key] ->
          case Integer.parse(key) do
            {id, ""} -> if id in known, do: MapSet.put(socket.assigns.locked, id)
            _ -> nil
          end

        _ ->
          nil
      end || socket.assigns.locked

    socket =
      assign(socket, quantities: Map.merge(socket.assigns.quantities, typed), locked: locked)

    {values, errors} = current_quantities(socket)

    case Food.adapt_recipe(
           socket.assigns.recipe,
           core_target(socket, socket.assigns.applied_target),
           quantities: values
         ) do
      {:ok, result} -> {:noreply, assign(socket, result: result, qty_errors: errors, error: nil)}
      error -> {:noreply, assign(socket, :error, error_text(error))}
    end
  end

  def handle_event("toggle_lock", %{"id" => id}, socket) do
    with {id, ""} <- Integer.parse(to_string(id)),
         true <- id in known_ids(socket) do
      locked = socket.assigns.locked

      locked =
        if MapSet.member?(locked, id), do: MapSet.delete(locked, id), else: MapSet.put(locked, id)

      {:noreply, assign(socket, :locked, locked)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("reset_locks", _params, socket) do
    socket = assign(socket, :locked, MapSet.new())
    {:noreply, run_adapt(socket, socket.assigns.applied_target || socket.assigns.form.params)}
  end

  def handle_event("save", _params, socket) do
    %{recipe: recipe, current_user: user, save_for: save_for} = socket.assigns
    params = core_target(socket, socket.assigns.applied_target || socket.assigns.form.params)
    # Exactly the amounts on screen — never a fresh solve.
    {quantities, _errors} = current_quantities(socket)

    case {save_for, user} do
      {_, nil} ->
        {:noreply, assign(socket, :error, gettext("Log in to save your adapted copy."))}

      {{:notify, owner_id, context}, _user} ->
        case Food.save_adapted_copy(recipe.id, params, owner_id,
               meal_only: true,
               quantities: quantities
             ) do
          {:ok, copy, _adaptation} ->
            send(self(), {__MODULE__, :saved, copy, context})
            # The parent closes the modal; collapsing here first flashed the
            # empty "Adapt…" card while the modal faded out.
            {:noreply, socket}

          error ->
            {:noreply, assign(socket, :error, error_text(error))}
        end

      {:self, user} ->
        case Food.save_adapted_copy(recipe.id, params, user.id, quantities: quantities) do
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

  # Solve for the target; locked rows keep their current amount.
  defp run_adapt(socket, params) do
    {values, _errors} = current_quantities(socket)
    held = Map.take(values, MapSet.to_list(socket.assigns.locked))

    case Food.adapt_recipe(socket.assigns.recipe, core_target(socket, params), quantities: held) do
      {:ok, result} ->
        assign(socket,
          result: result,
          error: nil,
          # As typed (eaten kcal with `:portions`); converted on every core call.
          applied_target: Map.take(params, ~w(kcal protein_pct carbs_pct fat_pct)),
          # Nothing typed since this solve: the rows show the result's amounts.
          quantities: %{},
          qty_errors: MapSet.new()
        )

      error ->
        assign(socket, result: nil, error: error_text(error))
    end
  end

  defp known_ids(%{assigns: %{result: %{ingredients: ingredients}}}),
    do: Enum.map(ingredients, & &1.recipe_ingredient_id)

  defp known_ids(_socket), do: []

  # Every row's whole-recipe amount: the result's, or what was typed (an eaten
  # amount with `:portions`, so ÷ `@qty_scale`). A blank or invalid entry keeps
  # the row's last amount and is reported in `errors`.
  defp current_quantities(%{assigns: %{result: nil}}), do: {%{}, MapSet.new()}

  defp current_quantities(socket) do
    %{quantities: typed, qty_scale: qty_scale} = socket.assigns

    Enum.reduce(socket.assigns.result.ingredients, {%{}, MapSet.new()}, fn i, {values, errors} ->
      id = i.recipe_ingredient_id

      case Map.fetch(typed, id) do
        :error ->
          {Map.put(values, id, i.new_quantity), errors}

        {:ok, value} ->
          case parse_amount(value) do
            {:ok, q} -> {Map.put(values, id, q / qty_scale), errors}
            :error -> {Map.put(values, id, i.new_quantity), MapSet.put(errors, id)}
          end
      end
    end)
  end

  defp shown_quantities(%{assigns: %{result: nil}}), do: %{}

  defp shown_quantities(socket) do
    %{quantities: typed, qty_scale: qty_scale} = socket.assigns

    Map.new(
      socket.assigns.result.ingredients,
      &{&1.recipe_ingredient_id, shown_quantity(&1, typed, qty_scale)}
    )
  end

  defp assign_scales(socket) do
    servings = max(socket.assigns.recipe.servings || 1, 1)

    case socket.assigns.portions do
      p when is_number(p) and p > 0 -> assign(socket, macro_scale: p, qty_scale: p / servings)
      _ -> assign(socket, portions: nil, macro_scale: 1, qty_scale: 1)
    end
  end

  # The target the core takes (kcal per serving): with `:portions` the typed
  # kcal is for what is eaten, so ÷ portions. Left as typed when not a number
  # (the core then says it is invalid).
  defp core_target(%{assigns: %{portions: nil}}, params), do: params

  defp core_target(%{assigns: %{portions: portions}}, params) do
    case Float.parse(to_string(params["kcal"] || "")) do
      # Unrounded: 500 kcal over 3 portions must show 500 again, not 501.
      {kcal, _} -> Map.put(params, "kcal", to_string(kcal / portions))
      :error -> params
    end
  end

  defp parse_amount(nil), do: :error

  defp parse_amount(value) do
    case Float.parse(String.trim(to_string(value))) do
      {n, ""} when n >= 0 and n <= 100_000 -> {:ok, n}
      _ -> :error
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

  defp error_text({:error, :invalid_quantity}),
    do: gettext("Enter amounts between 0 and 100000.")

  defp error_text({:error, :invalid_target}),
    do: gettext("Enter calories between 50 and 5000 and a split that adds up to 100%.")

  defp error_text({:error, :no_nutrient_data}),
    do: gettext("This recipe has no nutrition data to adapt.")

  defp error_text({:error, :no_adjustable_ingredients}),
    do:
      gettext("None of this recipe's ingredients carries enough protein, carbs or fat to adapt.")

  defp error_text(_), do: gettext("Could not save the adapted recipe. Please try again.")
end
