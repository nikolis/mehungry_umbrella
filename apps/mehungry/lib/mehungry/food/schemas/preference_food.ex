defmodule Mehungry.Food.PreferenceFood do
  @moduledoc """
  A food people can mark in "Foods you enjoy" (onboarding step 4, the profile's
  Food preferences panel): love, willing to try, or never. Admin-curated on
  `/professional/preference-foods`.

  `match_terms` are lowercase word-start stems (EN + EL) that a person's "never"
  removes from AI meal plans (`MealPlanCore` `avoid_word_terms`). `emoji` is shown
  on the chip; when blank the linked ingredient's icon is used.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @groups ~w(proteins starches vegetables fruit dairy fats_spreads sweets_snacks drinks)

  schema "preference_foods" do
    field :group, :string
    field :label_en, :string
    field :label_el, :string
    field :emoji, :string
    field :match_terms, {:array, :string}, default: []
    field :position, :integer, default: 0
    field :active, :boolean, default: true

    belongs_to :ingredient, Mehungry.Food.Ingredient

    timestamps()
  end

  @doc "The food groups, in display order."
  def groups, do: @groups

  def changeset(food, attrs) do
    food
    |> cast(split_terms_param(attrs), [
      :group,
      :label_en,
      :label_el,
      :emoji,
      :ingredient_id,
      :match_terms,
      :position,
      :active
    ])
    |> update_change(:match_terms, &clean_terms/1)
    |> validate_required([:group, :label_en, :label_el])
    |> validate_inclusion(:group, @groups)
    |> validate_length(:label_en, max: 80)
    |> validate_length(:label_el, max: 80)
    |> foreign_key_constraint(:ingredient_id)
  end

  # The admin form sends match terms as one comma-separated string.
  defp split_terms_param(%{"match_terms" => terms} = attrs) when is_binary(terms),
    do: Map.put(attrs, "match_terms", clean_terms(terms))

  defp split_terms_param(%{match_terms: terms} = attrs) when is_binary(terms),
    do: Map.put(attrs, :match_terms, clean_terms(terms))

  defp split_terms_param(attrs), do: attrs

  @doc "Lowercased, trimmed, non-blank, de-duplicated terms (a string is split on commas)."
  def clean_terms(terms) when is_binary(terms), do: terms |> String.split(",") |> clean_terms()

  def clean_terms(terms) when is_list(terms) do
    terms
    |> Enum.map(&(&1 |> to_string() |> String.trim() |> String.downcase()))
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  def clean_terms(_), do: []

  @doc "The label in `locale` (`\"el\"` → Greek, anything else → English)."
  def label(%__MODULE__{label_el: el}, "el") when is_binary(el) and el != "", do: el
  def label(%__MODULE__{label_en: en}, _locale), do: en
end
