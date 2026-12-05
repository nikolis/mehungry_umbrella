defmodule MehungryWeb.ProfessionalLive.PreferenceFoods do
  @moduledoc """
  Admin curation of the foods people mark as love / willing to try / never in
  "Foods you enjoy" (`Mehungry.Food.PreferenceFoods`), one tab per food group
  (`?group=`): add, edit (EN/EL label, emoji, match terms, ingredient id),
  reorder and switch on/off. Match terms decide what a person's "never" removes
  from AI plans. See docs/features/food_preferences.md.
  """

  use MehungryWeb, :live_view

  alias Mehungry.Food.{PreferenceFood, PreferenceFoods}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, "Preference foods")}
  end

  @impl true
  def handle_params(params, _url, socket) do
    group = if params["group"] in PreferenceFoods.groups(), do: params["group"], else: "proteins"

    {:noreply,
     socket
     |> assign(:group, group)
     |> assign(:editing, nil)
     |> assign(:form, nil)
     |> load()}
  end

  defp load(socket) do
    socket
    |> assign(:foods, PreferenceFoods.list_group(socket.assigns.group))
    |> assign(:counts, PreferenceFoods.group_counts())
    |> assign(:level_counts, PreferenceFoods.level_counts())
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto max-w-6xl space-y-5 p-4">
      <div class="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h1 class="text-2xl font-semibold text-parchment">Preference foods</h1>
          <p class="text-sm text-parchment-dim">
            The foods people mark as love / willing to try / never at onboarding. Match terms
            (word starts, English and Greek, comma-separated) decide what "never" removes from AI plans.
          </p>
        </div>
        <button
          id="add-preference-food"
          phx-click="new"
          class="min-h-[40px] rounded-lg bg-paprika px-4 text-sm font-bold text-ink"
        >
          + Add food
        </button>
      </div>

      <nav id="preference-group-tabs" class="flex flex-wrap gap-2">
        <.link
          :for={group <- PreferenceFoods.groups()}
          id={"tab-#{group}"}
          patch={~p"/professional/preference-foods?group=#{group}"}
          class={[
            "rounded-full border px-4 py-1.5 text-sm font-semibold",
            if(@group == group,
              do: "border-paprika bg-paprika text-ink",
              else: "border-ink-panel2 text-parchment-dim hover:text-parchment"
            )
          ]}
        >
          {PreferenceFoods.group_label(group)} · {Map.get(@counts, group, 0)}
        </.link>
      </nav>

      <.form
        :if={@form}
        for={@form}
        id="preference-food-form"
        phx-submit="save"
        class="grid gap-3 rounded-lg border border-ink-panel2 bg-ink-panel p-4 sm:grid-cols-2"
      >
        <.input field={@form[:label_en]} label="English" />
        <.input field={@form[:label_el]} label="Greek" />
        <.input field={@form[:emoji]} label="Emoji (blank = ingredient icon)" />
        <.input field={@form[:ingredient_id]} type="number" label="Ingredient id (optional)" />
        <.input
          field={@form[:match_terms]}
          label="Match terms (comma-separated)"
          value={Enum.join(List.wrap(@form[:match_terms].value), ", ")}
        />
        <.input
          field={@form[:group]}
          type="select"
          label="Group"
          options={Enum.map(PreferenceFoods.groups(), &{PreferenceFoods.group_label(&1), &1})}
        />
        <div class="flex items-center gap-2 sm:col-span-2">
          <button
            type="submit"
            class="min-h-[40px] rounded-lg bg-paprika px-4 text-sm font-bold text-ink"
          >
            Save
          </button>
          <button
            type="button"
            phx-click="cancel"
            class="min-h-[40px] rounded-lg border border-ink-panel2 px-4 text-sm text-parchment"
          >
            Cancel
          </button>
        </div>
      </.form>

      <div class="overflow-x-auto rounded-lg border border-ink-panel2 bg-ink-panel">
        <table class="w-full text-sm" id="preference-foods-table">
          <thead class="bg-ink-panel2 text-left text-xs uppercase tracking-wide text-parchment-dim">
            <tr>
              <th class="px-3 py-2">#</th>
              <th class="px-3 py-2">Icon</th>
              <th class="px-3 py-2">English</th>
              <th class="px-3 py-2">Greek</th>
              <th class="px-3 py-2">Match terms</th>
              <th class="px-3 py-2 text-right">♥ / ? / ✕</th>
              <th class="px-3 py-2">Active</th>
              <th class="px-3 py-2"></th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={food <- @foods}
              id={"preference-food-#{food.id}"}
              class={["border-t border-ink-panel2", if(!food.active, do: "opacity-50")]}
            >
              <td class="px-3 py-2 text-parchment-dim">{food.position}</td>
              <td class="px-3 py-2 text-xl">{food.emoji}</td>
              <td class="px-3 py-2 text-parchment">{food.label_en}</td>
              <td class="px-3 py-2 text-parchment">{food.label_el}</td>
              <td class="px-3 py-2 font-mono text-xs text-parchment-dim">
                {Enum.join(food.match_terms, ", ")}
              </td>
              <td class="px-3 py-2 text-right text-basil">{level_counts(@level_counts, food.id)}</td>
              <td class="px-3 py-2">
                <button
                  phx-click="toggle_active"
                  phx-value-id={food.id}
                  class="text-sm text-parchment"
                  aria-label={if food.active, do: "Deactivate", else: "Activate"}
                >
                  {if food.active, do: "✓ on", else: "off"}
                </button>
              </td>
              <td class="whitespace-nowrap px-3 py-2">
                <button
                  phx-click="edit"
                  phx-value-id={food.id}
                  class="rounded border border-ink-panel2 px-2 py-1 text-parchment"
                >
                  Edit
                </button>
                <button
                  phx-click="move"
                  phx-value-id={food.id}
                  phx-value-dir="up"
                  aria-label="Move up"
                  class="rounded border border-ink-panel2 px-2 py-1 text-parchment"
                >
                  ↑
                </button>
                <button
                  phx-click="move"
                  phx-value-id={food.id}
                  phx-value-dir="down"
                  aria-label="Move down"
                  class="rounded border border-ink-panel2 px-2 py-1 text-parchment"
                >
                  ↓
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <p class="text-xs text-parchment-dim">
        Switching a food off hides it from new choices; people who already marked it keep their
        answer, and their "never" still protects them.
      </p>
    </div>
    """
  end

  defp level_counts(counts, id) do
    c = Map.get(counts, id, %{})
    "#{Map.get(c, :love, 0)} / #{Map.get(c, :try, 0)} / #{Map.get(c, :never, 0)}"
  end

  @impl true
  def handle_event("new", _params, socket) do
    food = %PreferenceFood{group: socket.assigns.group}
    {:noreply, assign(socket, editing: food, form: to_form(PreferenceFoods.change(food)))}
  end

  def handle_event("edit", %{"id" => id}, socket) do
    food = PreferenceFoods.get!(id)
    {:noreply, assign(socket, editing: food, form: to_form(PreferenceFoods.change(food)))}
  end

  def handle_event("cancel", _params, socket),
    do: {:noreply, assign(socket, editing: nil, form: nil)}

  def handle_event("save", %{"preference_food" => params}, socket) do
    result =
      case socket.assigns.editing do
        %PreferenceFood{id: nil} -> PreferenceFoods.create(params)
        food -> PreferenceFoods.update(food, params)
      end

    case result do
      {:ok, _food} ->
        {:noreply,
         socket |> assign(editing: nil, form: nil) |> load() |> put_flash(:info, "Saved.")}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  def handle_event("toggle_active", %{"id" => id}, socket) do
    food = PreferenceFoods.get!(id)
    {:ok, _} = PreferenceFoods.update(food, %{active: !food.active})
    {:noreply, load(socket)}
  end

  def handle_event("move", %{"id" => id, "dir" => dir}, socket) do
    direction = if dir == "up", do: :up, else: :down
    {:ok, _} = id |> PreferenceFoods.get!() |> PreferenceFoods.move(direction)
    {:noreply, load(socket)}
  end
end
