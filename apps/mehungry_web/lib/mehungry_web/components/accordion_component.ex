defmodule MehungryWeb.AccordionComponent do
  use Phoenix.Component

  alias Mehungry.Food.SpeciesNutritionSummary

  # ============================================================================
  # get_value Helpers - Safely access both atom and string keys
  # ============================================================================

  defp get_value(map, key) when is_tuple(map) and tuple_size(map) == 2 do
    {_, inner_map} = map
    get_value(inner_map, key)
  end

  defp get_value(map, key) when is_map(map) do
    get_value_specific(map, key) || get_value_specific(map, Atom.to_string(key))
  end

  defp get_value(_, _), do: nil

  defp get_value_specific(map, key) when is_atom(key) do
    map[key] || map[to_string(key)]
  end

  defp get_value_specific(map, key) when is_binary(key) do
    map[key] || map[String.to_atom(key)]
  end

  defp get_value_specific(_, _), do: nil

  # ============================================================================
  # Component Attributes
  # ============================================================================

  attr :items, :list, required: true
  attr :level, :integer, default: 1
  attr :accordion_id, :string, required: true

  def accordion(assigns) do
    ~H"""
    <div class="w-full overflow-hidden">
      <%= for {item, index} <- Enum.with_index(@items) do %>
        <.accordion_item item={item} level={@level} index={index} accordion_id={@accordion_id} />
      <% end %>
    </div>
    """
  end

  attr :item, :map, required: true
  attr :level, :integer, required: true
  attr :index, :integer, required: true
  attr :accordion_id, :string, required: true

  defp accordion_item(assigns) do
    # Use get_value to safely access both atom and string keys
    children_list =
      case get_value(assigns.item, :children) do
        children when is_list(children) -> children
        _ -> []
      end

    has_children = length(children_list) > 0

    # Create a unique ID for this accordion item
    item_id =
      "#{get_value(assigns, :accordion_id)}-l#{get_value(assigns, :level)}-i#{get_value(assigns, :index)}"

    # Safely extract values using get_value
    # Formatted here, not interpolated raw: a bare float renders through
    # Float.to_string ("5.4e3"), and USDA unit names are long ("milligram").
    amount =
      case get_value(assigns.item, :amount) do
        a when is_number(a) -> format_amount(a)
        _ -> "0"
      end

    unit =
      case get_value(assigns.item, :measurement_unit) do
        u when is_binary(u) -> SpeciesNutritionSummary.normalize_unit(u)
        _ -> ""
      end

    name =
      case get_value(assigns.item, :name) do
        n when is_binary(n) -> n
        n when is_atom(n) -> Atom.to_string(n)
        _ -> "Unknown"
      end

    # Determine indentation based on level (Tailwind classes) - using percentage for better containment
    indent_class =
      case assigns.level do
        1 -> "pl-4 pr-4"
        2 -> "pl-8 pr-4"
        3 -> "pl-12 pr-4"
        4 -> "pl-16 pr-4"
        _ -> "pl-4 pr-4"
      end

    # Background color based on level
    bg_class =
      case assigns.level do
        1 -> "bg-ink-panel"
        2 -> "bg-ink-panel2"
        3 -> "bg-ink-panel"
        _ -> "bg-ink-panel"
      end

    # Left border for nested items
    border_class =
      if assigns.level > 1 do
        "border-l-2 border-ink-panel2 ml-4"
      else
        ""
      end

    assigns =
      assign(assigns,
        has_children: has_children,
        item_id: item_id,
        amount: amount,
        unit: unit,
        name: name,
        children_list: children_list,
        indent_class: indent_class,
        bg_class: bg_class,
        border_class: border_class
      )

    ~H"""
    <div class={["border-b border-ink-panel2 w-full overflow-hidden", @border_class]}>
      <%= if @has_children do %>
        <!-- Hidden checkbox for the accordion hack -->
        <input type="checkbox" id={@item_id} class="hidden peer" />

        <!-- Clickable label that toggles the checkbox -->
        <label
          for={@item_id}
          class={[
            "flex justify-between items-center w-full py-3 cursor-pointer transition-colors",
            @indent_class,
            @bg_class,
            "hover:bg-shade/20"
          ]}
        >
          <div class="flex-1 text-left min-w-0">
            <div class={[
              "text-parchment truncate",
              @level == 1 && "font-semibold text-base",
              @level == 2 && "font-medium text-sm",
              @level >= 3 && "font-normal text-sm"
            ]}>
              {@name}
            </div>
            <div class="text-xs font-bold text-basil [font-variant-numeric:tabular-nums] mt-0.5">
              {@amount} {@unit}
            </div>
          </div>
          <svg
            class={[
              "w-5 h-5 text-parchment-dim transition-transform duration-200 flex-shrink-0 ml-2",
              "peer-checked:rotate-180"
            ]}
            fill="none"
            stroke="currentColor"
            viewBox="0 0 24 24"
          >
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7" />
          </svg>
        </label>

        <!-- Content that expands/collapses based on checkbox state -->
        <div class="hidden peer-checked:block bg-ink-panel   w-full overflow-hidden">
          <div class="py-1 w-full overflow-hidden">
            <.accordion items={@children_list} level={@level + 1} accordion_id={@item_id} />
          </div>
        </div>
      <% else %>
        <!-- No children - just display the item -->
        <div class={[
          "flex justify-between items-center w-full py-3",
          @indent_class,
          @bg_class
        ]}>
          <div class="flex-1 text-left min-w-0">
            <div class={[
              "text-parchment truncate",
              @level == 1 && "font-semibold text-base",
              @level == 2 && "font-medium text-sm",
              @level >= 3 && "font-normal text-sm"
            ]}>
              {@name}
            </div>
            <div class="text-xs font-bold text-basil [font-variant-numeric:tabular-nums] mt-0.5">
              {@amount} {@unit}
            </div>
          </div>
        </div>
      <% end %>
    </div>
    """
  end

  # One decimal at ≥ 1, three below (via SpeciesNutritionSummary.format_amount/1,
  # the food page's own formatter), and a plain "0" for a zero amount.
  @doc false
  def format_amount(a) when a == 0, do: "0"
  def format_amount(a) when is_integer(a), do: Integer.to_string(a)
  def format_amount(a) when is_float(a), do: SpeciesNutritionSummary.format_amount(a)
end
