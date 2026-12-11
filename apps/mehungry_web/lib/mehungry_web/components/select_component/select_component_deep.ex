defmodule MehungryWeb.SelectComponentDeep do
  use MehungryWeb, :live_component
  import Ecto.Changeset, only: [get_field: 2, change: 2]

  @impl true
  def render(assigns) do
    ~H"""
    <div
      class="h-full relative"
      id={"select-component-#{@unique_id}"}
      data-component-id={@unique_id}
    >
      <!-- Hidden input for form value -->
      <input
        type="hidden"
        name={@form.name <> "[#{@input_variable}]"}
        id={@form.name <> "_#{@input_variable}"}
        value={@selected_id}
      />

      <!-- Trigger: a real button (keyboard + screen readers); clear sits beside it -->
      <div class="w-full h-full">
        <%= if @selected_item do %>
          <div class="bg-ink-panel2 border border-line rounded-lg text-parchment min-h-10 flex justify-between items-center h-full transition-colors hover:border-paprika">
            <button
              type="button"
              phx-click="open_modal"
              phx-target={@myself}
              aria-label={gettext("%{name} — choose another", name: @selected_item.label)}
              class="flex-1 min-w-0 h-full px-4 py-2 text-left font-semibold text-sm truncate flex items-center gap-1"
            >
              <span :if={@selected_item[:icon]} aria-hidden="true">{@selected_item[:icon]}</span>
              <.display_label label={@selected_item.label} />
            </button>
            <button
              type="button"
              phx-click="clear_selection"
              phx-target={@myself}
              aria-label={gettext("Clear")}
              class="px-3 py-2 text-parchment-dim hover:text-red-400 shrink-0 transition-colors"
            >
              <.icon name="hero-x-mark" class="h-4 w-4" />
            </button>
          </div>
        <% else %>
          <button
            type="button"
            phx-click="open_modal"
            phx-target={@myself}
            class="w-full h-full min-h-10 bg-ink-panel2 border border-line rounded-lg px-4 py-2 text-left text-parchment-dim text-sm flex items-center transition-colors hover:border-paprika"
          >
            {@placeholder || gettext("Select an option…")}
          </button>
        <% end %>
      </div>

      <!-- Modal/Dropdown -->
      <div
        id={"select-modal-#{@unique_id}"}
        class={"fixed inset-0 bg-ink/80 flex items-center justify-center z-50 p-4 #{if @modal_open, do: "", else: "hidden"}"}
      >
        <div class="bg-ink-panel rounded-2xl ring-1 ring-ink-panel2 shadow-2xl shadow-black/50 max-w-lg w-full overflow-hidden">
          <div class="flex justify-between items-center p-4 border-b border-ink-panel2">
            <h3 class="text-lg font-display font-medium text-parchment overflow-hidden">
              {@modal_title || gettext("Select an option")}
            </h3>
            <button
              type="button"
              phx-click="close_modal"
              phx-target={@myself}
              aria-label={gettext("Close")}
              class="rounded-lg p-1.5 text-parchment-dim hover:text-parchment hover:bg-ink-panel2 transition-colors"
            >
              <.icon name="hero-x-mark" class="h-5 w-5" />
            </button>
          </div>
          <div class="p-6">
            <!-- Search Input -->
            <input
              type="text"
              id={"search-input-#{@unique_id}"}
              name="search_term"
              value={@search_term}
              placeholder={gettext("Search…")}
              aria-label={@modal_title || gettext("Search")}
              data-focus={JS.focus()}
              phx-change="search"
              phx-target={@myself}
              phx-debounce="300"
              autocomplete="off"
              class="w-full px-4 py-2 bg-ink border border-ink-panel2 rounded-lg text-parchment placeholder-parchment-dim focus:outline-none focus:border-paprika focus:ring-1 focus:ring-paprika transition-colors"
            />
          </div>
          <!-- Results List -->
          <div class="max-h-64 overflow-y-auto">
            <%= if @loading do %>
              <div class="text-center py-4 text-parchment-dim">{gettext("Loading…")}</div>
            <% else %>
              <%= if Enum.empty?(@items) do %>
                <div class="text-center py-4 text-parchment-dim/70">
                  <%= if String.trim(@search_term || "") == "" do %>
                    {gettext("Type a food name to search.")}
                  <% else %>
                    {gettext("Nothing matches “%{term}”.", term: @search_term)}
                  <% end %>
                </div>
              <% else %>
                <ul class="space-y-1 px-4 pb-4">
                  <%= for item <- @items do %>
                    <li>
                      <%!-- A real button: results were plain list items that
                           only a mouse could pick. --%>
                      <button
                        type="button"
                        phx-click="select_item"
                        phx-value-id={item.id}
                        phx-value-parent_id={@parent_id}
                        phx-target={@myself}
                        class="w-full text-left cursor-pointer hover:bg-ink-panel2 focus-visible:bg-ink-panel2 focus-visible:outline-none p-2 rounded-lg transition-colors flex items-center gap-2"
                      >
                        <span :if={item[:icon]} class="text-base shrink-0" aria-hidden="true">
                          {item[:icon]}
                        </span>
                        <span class="min-w-0">
                          <.display_label label={item.label} />
                          <span
                            :if={item[:detail]}
                            class="block text-xs text-parchment-dim [font-variant-numeric:tabular-nums]"
                          >
                            {item[:detail]}
                          </span>
                        </span>
                      </button>
                    </li>
                  <% end %>
                </ul>
              <% end %>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  def display_label(assigns) do
    ~H"""
    <span class="block">
      <%= if String.contains?(@label, ",") do %>
        <% [first | rest] = String.split(@label, ",") %>
        <span class="font-semibold text-parchment">{first}</span>
        <span class="text-xs text-parchment-dim">{Enum.join(rest, ",")}</span>
      <% else %>
        <span class="font-semibold text-parchment">{@label}</span>
      <% end %>
    </span>
    """
  end

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> assign(:loading, false)
     |> assign(:items, [])
     |> assign(:search_term, "")
     |> assign(:modal_open, false)
     |> assign(:selected_id, nil)}
  end

  @impl true
  def update(assigns, socket) do
    # One id for the component's whole life (10-F). A new one on every
    # update replaced the search box on each re-render, so text typed with a
    # phone keyboard (IME input, no keydown) was lost and focus went to <body>.
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:unique_id, fn -> "#{assigns.id}_#{System.unique_integer([:positive])}" end)

    # Get the current value from the form
    input_key = String.to_atom(assigns.input_variable)
    current_id = get_field(assigns.form.source, input_key)

    # Load selected item if exists
    selected_item =
      if current_id do
        case assigns.get_by_id_func.(current_id) do
          nil ->
            nil

          item ->
            %{
              label: assigns.label_function.(item),
              id: item.id,
              icon: selected_icon(assigns, item)
            }
        end
      else
        nil
      end

    {:ok,
     socket
     |> assign(:selected_item, selected_item)
     |> assign(:selected_id, current_id)}
  end

  @impl true
  def handle_event("open_modal", _, socket) do
    items = load_items(socket, "")

    # Put the cursor in the search box: the modal is shown by this re-render,
    # so focus it through the page's `js-exec` listener once it is visible.
    {:noreply,
     socket
     |> assign(:modal_open, true)
     |> assign(:items, items)
     |> assign(:search_term, "")
     |> push_event("js-exec", %{
       to: "#search-input-#{socket.assigns.unique_id}",
       attr: "data-focus"
     })}
  end

  def handle_event("close_modal", _, socket) do
    {:noreply, assign(socket, :modal_open, false)}
  end

  # Searched on every change of the box (10-F): `input` events, which phone
  # keyboards send while composing — `keyup` they often don't. The term comes
  # as the input's own value, or with the surrounding form's params.
  def handle_event("search", %{"search_term" => search_term}, socket),
    do: handle_event("search", %{"value" => search_term}, socket)

  def handle_event("search", %{"value" => search_term}, socket) do
    items = load_items(socket, search_term)

    {:noreply,
     socket
     |> assign(:items, items)
     |> assign(:search_term, search_term)}
  end

  def handle_event("select_item", %{"id" => id_str}, socket) do
    {id, _} = Integer.parse(id_str)

    selected_item = Enum.find(socket.assigns.items, fn item -> item.id == id end)

    form = socket.assigns.form
    input_key = String.to_atom(socket.assigns.input_variable)

    changeset = form.source
    changeset = change(changeset, %{input_key => id})

    form = %{form | source: changeset, params: Map.put(form.params, input_key, id)}

    if(!is_nil(Map.get(socket.assigns, :select_function))) do
      socket.assigns.select_function.(id)
    end

    # send(self(), {:selected_id, id})
    {:noreply,
     socket
     |> assign(:selected_item, selected_item)
     |> assign(:selected_id, id)
     |> assign(:form, form)
     |> assign(:modal_open, false)
     |> assign(:items, [])
     |> assign(:search_term, "")}
  end

  def handle_event("clear_selection", _, socket) do
    form = socket.assigns.form
    input_key = String.to_atom(socket.assigns.input_variable)

    changeset = form.source
    changeset = change(changeset, %{input_key => nil})

    form = %{form | source: changeset, params: Map.put(form.params, input_key, nil)}

    {:noreply,
     socket
     |> assign(:selected_item, nil)
     |> assign(:selected_id, nil)
     |> assign(:form, form)}
  end

  defp load_items(socket, search_term) do
    items = socket.assigns.item_function.(search_term)
    icons = icon_map(socket.assigns, items)
    details = detail_map(socket.assigns, items)

    Enum.map(items, fn item ->
      %{
        label: socket.assigns.label_function.(item),
        id: item.id,
        icon: Map.get(icons, item.id),
        detail: Map.get(details, item.id)
      }
    end)
  end

  # Optional per-item second line (e.g. kcal + macros per 100 g): a
  # `detail_function` closure `items -> %{id => text}`, batched per result set.
  defp detail_map(assigns, items) do
    case Map.get(assigns, :detail_function) do
      fun when is_function(fun, 1) -> fun.(items)
      _ -> %{}
    end
  end

  # Optional per-item emoji. Callers that want icons pass an `icon_function`
  # closure `items -> %{id => emoji}` (see `MehungryWeb.IngredientSearchFns`);
  # other pickers (e.g. the unit select) pass none and render no icon.
  defp icon_map(assigns, items) do
    case Map.get(assigns, :icon_function) do
      fun when is_function(fun, 1) -> fun.(items)
      _ -> %{}
    end
  end

  defp selected_icon(assigns, item) do
    case Map.get(assigns, :icon_function) do
      fun when is_function(fun, 1) -> Map.get(fun.([item]), item.id)
      _ -> nil
    end
  end
end
