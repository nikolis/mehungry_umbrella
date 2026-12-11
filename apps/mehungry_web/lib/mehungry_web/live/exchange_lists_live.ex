defmodule MehungryWeb.ExchangeListsLive do
  @moduledoc """
  The exchange lists (worklist Phase 4). Nutritionists read them at
  `/nutritionist/exchange-lists` (`:show`); admins curate them at
  `/professional/exchange-foods` (`:manage`): load the starter list, add an
  ingredient to a group (its portion is computed from its USDA nutrients),
  set household measures, remove. See `Mehungry.Food.Exchanges`.

  A nutritionist can change a food's portion for their own practice (5-G) —
  their lists and printouts use it — and reset it to the standard one. Admins
  see foods whose name repeats another in the group flagged; nutritionists see
  each name once.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Food.Exchanges
  alias MehungryWeb.ExchangeLabels

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Exchange lists"))
     |> assign(:results, [])
     |> assign(:term, "")
     |> assign(:add_group, "starch")
     |> load()}
  end

  defp load(socket) do
    if manage?(socket) do
      foods = Exchanges.foods_by_group()

      socket
      |> assign(:foods, foods)
      |> assign(
        :duplicates,
        foods
        |> Map.values()
        |> Enum.map(&Exchanges.duplicate_ids/1)
        |> Enum.reduce(MapSet.new(), &MapSet.union/2)
      )
    else
      socket
      # Removed foods stay listed, greyed, to restore (8-G).
      |> assign(
        :foods,
        Exchanges.foods_by_group(socket.assigns.current_user.id, include_hidden: true)
      )
      |> assign(:duplicates, MapSet.new())
    end
  end

  defp manage?(socket), do: socket.assigns.live_action == :manage

  @impl true
  def handle_event("seed", _params, socket) do
    if manage?(socket) do
      {added, missing} = Exchanges.seed_starter()

      message =
        "Added #{added} food(s)." <>
          if(missing == [], do: "", else: " Not found: " <> Enum.join(missing, "; "))

      {:noreply, socket |> load() |> put_flash(:info, message)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("search", %{"term" => term, "group" => group}, socket) do
    {:noreply,
     socket
     |> assign(:term, term)
     |> assign(:add_group, group)
     # Nutritionists add to their own lists too (8-G).
     |> assign(:results, Exchanges.search_ingredients(term))}
  end

  def handle_event("add", %{"id" => id}, socket) do
    added =
      if manage?(socket),
        do: Exchanges.add_food(String.to_integer(id), socket.assigns.add_group),
        else:
          Exchanges.add_practice_food(
            socket.assigns.current_user.id,
            String.to_integer(id),
            socket.assigns.add_group
          )

    case added do
      {:ok, _} ->
        {:noreply, socket |> load() |> assign(:results, []) |> assign(:term, "")}

      {:error, :no_nutrients} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("That ingredient has no nutrient data for this group.")
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Already in this group."))}
    end
  end

  # A practice takes a standard food off its lists, or brings it back (8-G).
  def handle_event("hide_food", %{"food_id" => id, "hidden" => hidden}, socket) do
    with false <- manage?(socket), {food_id, ""} <- Integer.parse(id) do
      Exchanges.set_practice_hidden(socket.assigns.current_user.id, food_id, hidden == "true")
      {:noreply, load(socket)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("measure", %{"food_id" => id} = params, socket) do
    with true <- manage?(socket),
         food when not is_nil(food) <- Mehungry.Repo.get(Mehungry.Food.ExchangeFood, id) do
      Exchanges.update_food(food, Map.take(params, ~w(name_en name_el measure_en measure_el)))
      {:noreply, load(socket)}
    else
      _ -> {:noreply, socket}
    end
  end

  # A practice's own portion (5-G): the nutritionist's lists and printouts use it.
  def handle_event("practice_portion", %{"food_id" => id} = params, socket) do
    with false <- manage?(socket),
         {food_id, ""} <- Integer.parse(id),
         {:ok, _} <-
           Exchanges.set_practice_portion(
             socket.assigns.current_user.id,
             food_id,
             Map.take(params, ~w(portion_g measure_en measure_el))
           ) do
      {:noreply, socket |> load() |> put_flash(:info, gettext("Saved for your practice."))}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Enter a portion in grams."))}
    end
  end

  def handle_event("reset_portion", %{"food_id" => id}, socket) do
    with false <- manage?(socket), {food_id, ""} <- Integer.parse(id) do
      Exchanges.reset_practice_portion(socket.assigns.current_user.id, food_id)
      {:noreply, socket |> load() |> put_flash(:info, gettext("Back to the standard portion."))}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("remove", %{"id" => id}, socket) do
    if manage?(socket),
      do: Exchanges.delete_food(id),
      else: Exchanges.delete_practice_food(socket.assigns.current_user.id, id)

    {:noreply, load(socket)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl">
      <.page_header
        title={gettext("Exchange lists")}
        subtitle={
          gettext(
            "One exchange of a group has about the same carbohydrate, protein and fat whichever food it is. Each food's portion is worked out from its own nutrient data."
          )
        }
      />

      <div class="mb-6 rounded-xl border border-line bg-ink-panel p-4 space-y-3">
        <p :if={@live_action == :show} class="text-sm text-parchment">
          {gettext(
            "Add a food to your own lists, or take one off them below. Only your lists and printouts change; each food's portion is worked out from its nutrient data."
          )}
        </p>
        <div :if={@live_action == :manage} class="flex flex-wrap items-center gap-3">
          <button
            type="button"
            phx-click="seed"
            class="rounded-lg border border-line px-3 py-1.5 text-sm text-parchment hover:bg-ink-panel2"
          >
            Load starter list
          </button>
          <span class="text-xs text-parchment-dim">Adds the standard foods that exist in the catalogue; skips ones already added.</span>
        </div>
        <form
          id="exchange-add"
          phx-change="search"
          phx-submit="search"
          class="flex flex-wrap items-end gap-2"
        >
          <label class="text-sm text-parchment">
            {gettext("Group")}
            <select name="group" class="ml-1 rounded-lg border px-2 py-1.5 text-sm">
              <option :for={g <- Exchanges.groups()} value={g.key} selected={g.key == @add_group}>
                {ExchangeLabels.group_label(g.key)}
              </option>
            </select>
          </label>
          <input
            type="search"
            name="term"
            value={@term}
            placeholder={gettext("Search ingredients…")}
            phx-debounce="300"
            class="flex-1 min-w-[12rem] rounded-lg border px-3 py-1.5 text-sm"
          />
        </form>
        <ul
          :if={@results != []}
          id="exchange-results"
          class="divide-y divide-line rounded-lg border border-line"
        >
          <li :for={r <- @results} class="flex items-center justify-between gap-3 px-3 py-2 text-sm">
            <span class="text-parchment">{r.name}</span>
            <button
              type="button"
              phx-click="add"
              phx-value-id={r.id}
              class="text-paprika hover:underline"
            >
              {gettext("Add")}
            </button>
          </li>
        </ul>
      </div>

      <section
        :for={g <- Exchanges.groups()}
        id={"exchange-group-#{g.key}"}
        class="mb-6 rounded-xl border border-line bg-ink-panel p-4"
      >
        <div class="mb-2 flex flex-wrap items-baseline justify-between gap-2">
          <h2 class="text-base font-semibold text-parchment">{ExchangeLabels.group_label(g.key)}</h2>
          <p class="text-xs text-parchment-dim tabular-nums">
            {gettext("One exchange: %{kcal} kcal · C %{c} g · P %{p} g · F %{f} g",
              kcal: g.kcal,
              c: g.carbs,
              p: g.protein,
              f: g.fat
            )}
          </p>
        </div>
        <p :if={Map.get(@foods, g.key, []) == []} class="text-sm text-parchment-dim">
          {gettext("No foods yet.")}
        </p>
        <table :if={Map.get(@foods, g.key, []) != []} class="w-full text-sm">
          <thead class="text-left text-xs text-parchment-dim">
            <tr>
              <th scope="col" class="py-1 pr-3 font-medium">{gettext("Food")}</th>
              <th scope="col" class="py-1 pr-3 font-medium">{gettext("One exchange")}</th>
              <th :if={@live_action == :manage} scope="col" class="py-1 font-medium">
                Name and measure (en / el)
              </th>
              <th :if={@live_action == :manage} scope="col"><span class="sr-only">Remove</span></th>
            </tr>
          </thead>
          <tbody class="divide-y divide-line">
            <tr
              :for={f <- Map.get(@foods, g.key, [])}
              id={"exchange-food-#{f.id}"}
              class={Map.get(f, :hidden) && "opacity-50"}
            >
              <td class="py-1.5 pr-3 text-parchment">
                {ExchangeLabels.food_name(f)}
                <span
                  :if={@live_action == :show and f.professional_id}
                  class="ml-1 rounded bg-basil/15 px-1.5 text-xs text-basil-soft"
                >
                  {gettext("yours")}
                </span>
                <span
                  :if={Map.get(f, :hidden)}
                  class="ml-1 rounded bg-ink-panel2 px-1.5 text-xs text-parchment-dim"
                >
                  {gettext("removed from your lists")}
                </span>
                <span
                  :if={@live_action == :manage}
                  class="block text-xs text-parchment-dim"
                >
                  {f.ingredient.name}
                </span>
                <span
                  :if={MapSet.member?(@duplicates, f.id)}
                  class="block text-xs text-status-warn"
                >
                  Same name as a food above — shown once to nutritionists; remove one.
                </span>
              </td>
              <td class="py-1.5 pr-3 tabular-nums text-parchment">
                {portion_text(f)}
                <span :if={f.standard} class="block text-xs text-parchment-dim">
                  {gettext("Your practice · standard %{portion}", portion: portion_text(f.standard))}
                </span>
                <div
                  :if={@live_action == :show and Map.get(f, :hidden)}
                  class="mt-1"
                >
                  <button
                    type="button"
                    phx-click="hide_food"
                    phx-value-food_id={f.id}
                    phx-value-hidden="false"
                    class="text-xs text-paprika hover:underline"
                  >
                    {gettext("Restore")}
                  </button>
                </div>
                <div
                  :if={@live_action == :show and !Map.get(f, :hidden)}
                  class="mt-1 flex flex-wrap items-center gap-3"
                >
                  <button
                    :if={is_nil(f.professional_id)}
                    type="button"
                    id={"hide-food-#{f.id}"}
                    phx-click="hide_food"
                    phx-value-food_id={f.id}
                    phx-value-hidden="true"
                    class="text-xs text-parchment-dim underline underline-offset-2 hover:text-status-crit"
                  >
                    {gettext("Remove from my lists")}
                  </button>
                  <button
                    :if={f.professional_id}
                    type="button"
                    phx-click="remove"
                    phx-value-id={f.id}
                    data-confirm={gettext("Delete this food from your lists?")}
                    class="text-xs text-parchment-dim underline underline-offset-2 hover:text-status-crit"
                  >
                    {gettext("Delete")}
                  </button>
                  <details class="group">
                    <summary class="cursor-pointer list-none text-xs text-paprika hover:underline [&::-webkit-details-marker]:hidden">
                      {gettext("Change")}
                    </summary>
                    <form
                      id={"practice-portion-#{f.id}"}
                      phx-submit="practice_portion"
                      class="mt-1 flex flex-wrap items-end gap-1"
                    >
                      <input type="hidden" name="food_id" value={f.id} />
                      <label class="text-xs text-parchment-dim">
                        g
                        <input
                          type="number"
                          name="portion_g"
                          value={trunc(f.portion_g)}
                          min="1"
                          max="1000"
                          step="1"
                          class="block w-20 rounded border px-2 py-1 text-xs"
                        />
                      </label>
                      <label class="text-xs text-parchment-dim">
                        {gettext("Measure")}
                        <input
                          name={measure_field()}
                          value={ExchangeLabels.measure(f)}
                          placeholder={gettext("e.g. 1 slice")}
                          class="block w-28 rounded border px-2 py-1 text-xs"
                        />
                      </label>
                      <button
                        type="submit"
                        class="rounded border border-line px-2 py-1 text-xs text-parchment hover:bg-ink-panel2"
                      >
                        {gettext("Save")}
                      </button>
                    </form>
                  </details>
                  <button
                    :if={f.standard}
                    type="button"
                    phx-click="reset_portion"
                    phx-value-food_id={f.id}
                    class="text-xs text-parchment-dim underline underline-offset-2 hover:text-parchment"
                  >
                    {gettext("Reset to standard")}
                  </button>
                </div>
              </td>
              <td :if={@live_action == :manage} class="py-1.5">
                <form phx-change="measure" class="grid grid-cols-2 gap-1">
                  <input type="hidden" name="food_id" value={f.id} />
                  <input
                    name="name_en"
                    value={f.name_en}
                    phx-debounce="600"
                    placeholder="Name (en)"
                    class="w-full rounded border px-2 py-1 text-xs"
                  />
                  <input
                    name="name_el"
                    value={f.name_el}
                    phx-debounce="600"
                    placeholder="Όνομα (el)"
                    class="w-full rounded border px-2 py-1 text-xs"
                  />
                  <input
                    name="measure_en"
                    value={f.measure_en}
                    phx-debounce="600"
                    class="w-28 rounded border px-2 py-1 text-xs"
                  />
                  <input
                    name="measure_el"
                    value={f.measure_el}
                    phx-debounce="600"
                    class="w-28 rounded border px-2 py-1 text-xs"
                  />
                </form>
              </td>
              <td :if={@live_action == :manage} class="py-1.5 text-right">
                <button
                  type="button"
                  phx-click="remove"
                  phx-value-id={f.id}
                  aria-label={"Remove #{ExchangeLabels.food_name(f)}"}
                  class="p-1 text-parchment-dim hover:text-status-crit"
                >
                  <.icon name="hero-x-mark" class="w-4 h-4" />
                </button>
              </td>
            </tr>
          </tbody>
        </table>
        <div
          :if={g.key == "milk" and household_lines(Map.get(@foods, "milk", [])) != []}
          id="exchange-household-note"
          class="mt-2 text-xs text-parchment-dim"
        >
          <p>{ExchangeLabels.household_intro()}</p>
          <ul class="mt-0.5 list-disc pl-4">
            <li :for={line <- household_lines(Map.get(@foods, "milk", []))}>{line}</li>
          </ul>
        </div>
      </section>
    </div>
    """
  end

  # The milk group's household portions and what they hold (7-C).
  defp household_lines(foods) do
    foods
    |> Enum.filter(&Exchanges.household_portion?(&1.ingredient && &1.ingredient.name, &1.group))
    |> Enum.map(&{ExchangeLabels.food_name(&1), &1.ingredient_id, &1.portion_g})
    |> ExchangeLabels.household_lines()
  end

  # The measure a nutritionist edits is the one in the page's language.
  defp measure_field,
    do: if(Gettext.get_locale(MehungryWeb.Gettext) == "el", do: "measure_el", else: "measure_en")

  defp portion_text(f) do
    grams = "#{MehungryWeb.NumFmt.num(trunc(f.portion_g))} g"

    case ExchangeLabels.measure(f) do
      m when is_binary(m) and m != "" -> "#{m} (#{grams})"
      _ -> grams
    end
  end
end
