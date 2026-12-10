defmodule MehungryWeb.QuestionnaireHints do
  @moduledoc """
  A plain-language line under a questionnaire question the client answers (8-C).
  The seeded prompts are the nutritionist's labels ("Milestone events",
  "Γεγονότα-σταθμοί"); the hint says what is being asked. Keyed by the
  question's `source_key` (`DietaryHistory.Fields`), and only shown while the
  prompt is still the seeded one: a nutritionist who rewords a question has
  said it their own way.
  """
  use Gettext, backend: MehungryWeb.Gettext

  alias Mehungry.Professionals.DietaryHistory.Fields

  @seeded Map.new(Fields.detail_labels())

  @doc "The hint for `question`, or nil."
  def for_question(%{source_key: key, prompt_en: prompt}) when is_binary(key) do
    if Map.get(@seeded, key) == prompt, do: hint(key)
  end

  def for_question(_question), do: nil

  @doc "The hint for a `DietaryHistory.Fields` key, or nil."
  def hint("allergies"),
    do: gettext("Food allergies and what happens (e.g. hives, swelling, an EpiPen).")

  def hint("food_intolerances"), do: gettext("Foods that upset you, e.g. lactose or gluten.")
  def hint("food_aversions"), do: gettext("Foods you dislike or won't eat.")

  def hint("weight_fluctuations"),
    do: gettext("How your weight has changed over the years: highs, lows and when.")

  def hint("milestone_events"),
    do:
      gettext(
        "Life events that changed how you eat or your weight: a move, a pregnancy, a new job, a loss."
      )

  def hint("past_attempts"),
    do: gettext("Diets or programmes you've tried before, and how they went.")

  def hint("family_weight_history"),
    do: gettext("Whether your parents or siblings have a high or low weight.")

  def hint("hereditary_conditions"),
    do:
      gettext(
        "Conditions that run in your family, e.g. diabetes, high cholesterol, heart disease."
      )

  def hint("gi_function"),
    do: gettext("How your digestion is: bloating, constipation, diarrhoea, reflux.")

  def hint("blood_biochem"),
    do: gettext("Recent blood test results, if you have them (glucose, cholesterol, iron…).")

  def hint("thyroid_tests"),
    do: gettext("Thyroid results (TSH, T3, T4), or a thyroid condition you've been told about.")

  def hint("gynecological_history"),
    do: gettext("If it applies to you: your cycle, pregnancies, PCOS, menopause.")

  def hint("fluids"), do: gettext("How much water and other drinks you have in a day.")

  def hint("special_eating_habits"),
    do:
      gettext(
        "Anything particular about how you eat: fasting, vegetarian, eating late, skipping meals."
      )

  def hint("unconscious_eating"),
    do: gettext("Eating without noticing: in front of the TV, while working, picking at food.")

  def hint("emotional_overeating"),
    do: gettext("Do you eat more when stressed, sad, bored or tired?")

  def hint("overconsumption"),
    do: gettext("Foods or moments when you find it hard to stop eating.")

  def hint(_key), do: nil
end
