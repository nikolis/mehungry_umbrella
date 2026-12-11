defmodule MehungryWeb.AllergenMarks do
  @moduledoc """
  The one way a meal item shows the client's allergies (worklist 7-B): ⚠ and
  the allergen names in the `status-crit` colour, on every view of a meal — the
  Plan grid (calendar meals and draft chips), the client file's week glance,
  the draft's day list and the printed plan. A low-lactose dairy food that a
  lactose-intolerant client eats on purpose gets a muted "low lactose" instead,
  so it doesn't read as a missed allergen.

  Marks come from `Professionals.CalendarAllergens.marks_for/4` (calendar meals)
  and `Professionals.PlanDrafts.item_marks/2` (a pending draft).
  """
  use MehungryWeb, :html

  alias Mehungry.Food.Allergens

  attr :codes, :list, default: [], doc: "allergen / intolerance codes, or food words"
  attr :low_lactose, :boolean, default: false
  attr :class, :any, default: nil
  attr :viewer, :atom, default: :nutritionist, doc: ":client words it for the client (8-D)"

  attr :item_name, :string,
    default: nil,
    doc: "the marked item's own name: a food word it already reads is not repeated (9-D)"

  @doc "⚠ + allergen names, or the low-lactose note; nothing when neither."
  def allergen_mark(assigns) do
    assigns =
      assigns
      |> assign(:labels, labels(assigns.codes))
      |> assign(:shown, shown_labels(assigns.codes, assigns.item_name))

    ~H"""
    <span
      :if={@codes != []}
      class={["allergen-mark font-semibold text-status-crit", @class]}
      title={
        # An allergy, or a food the nutritionist said to always avoid (8-G).
        if @viewer == :client,
          do:
            gettext("Contains something you're allergic to or must avoid: %{allergens}",
              allergens: @labels
            ),
          else:
            gettext("Holds the client's allergy or a food to avoid: %{allergens}",
              allergens: @labels
            )
      }
    >
      <span aria-hidden="true">⚠</span>
      <span class="sr-only">{gettext("Allergy or food to avoid:")} {@labels}</span>
      <span aria-hidden="true">{@shown}</span>
    </span>
    <span
      :if={@codes == [] and @low_lactose}
      class={["low-lactose-mark text-parchment-dim", @class]}
      title={
        gettext(
          "Strained yogurt, kefir and hard or brined cheeses have little lactose, so a lactose intolerance allows them."
        )
      }
    >
      {gettext("low lactose")}
    </span>
    """
  end

  @doc """
  The allergy card's lines in `locale` — each recorded allergen / intolerance
  with what the nutritionist's note says about it, then the rest of the note
  (`ClientAllergies.print_lines/2`). The one source for every place that lists
  the client's allergies in words: the intake, the record and plan printouts.
  """
  def card_lines(nil, _locale), do: []

  def card_lines(allergies, locale) do
    lines =
      Mehungry.Professionals.ClientAllergies.print_lines(allergies, fn
        :allergen, code ->
          Allergens.label(code, locale)

        :intolerance, code ->
          gettext("%{name} intolerance", name: Allergens.label(code, locale))
      end)

    # The nutritionist's hard "avoid" foods print with them (8-G).
    case Mehungry.Professionals.ClientAllergies.avoid_lines(allergies) do
      [] -> lines
      foods -> lines ++ [gettext("Avoid: %{foods}", foods: Enum.join(foods, ", "))]
    end
  end

  @doc """
  The labels to show beside an item called `item_name`: a food word the name
  already says is left out ("μπανάνα ⚠", not "μπανάνα ⚠ μπανάνα" — 9-D).
  """
  def shown_labels(codes, nil), do: labels(codes)

  def shown_labels(codes, item_name) do
    name = fold(item_name)
    locale = Gettext.get_locale(MehungryWeb.Gettext)

    codes
    |> Enum.uniq()
    |> Enum.map(&Allergens.label(&1, locale))
    |> Enum.reject(&String.contains?(name, fold(&1)))
    |> Enum.join(", ")
  end

  defp fold(text),
    do: text |> to_string() |> String.downcase() |> Allergens.strip_accents() |> String.trim()

  @doc "The codes' labels in the current locale, comma-joined."
  def labels(codes) do
    locale = Gettext.get_locale(MehungryWeb.Gettext)
    codes |> Enum.uniq() |> Enum.map_join(", ", &Allergens.label(&1, locale))
  end
end
