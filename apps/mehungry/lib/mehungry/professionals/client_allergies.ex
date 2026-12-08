defmodule Mehungry.Professionals.ClientAllergies do
  @moduledoc """
  The allergies and intolerances a nutritionist's AI drafts for a client must
  keep out (worklist 5-B), from the nutritionist's **own** record — so they
  apply with or without the client's health-data consent (the nutritionist is
  the controller of their own file; consent covers the client's self-reported
  answers, which `ClientMealContext` adds on top):

    * the codes ticked on the client file (`ProfessionalClient.allergens` /
      `intolerances`, the EU-14 list of `Food.Allergens`);
    * the codes named in free text — the file's `allergy_notes` and the intake's
      `allergies` / `food_intolerances` (e.g. "Peanut allergy (anaphylaxis)" →
      peanuts), via `Food.Allergens.codes_in_text/1`.

  A free-text entry that names no known allergen can't be checked against a
  recipe's ingredients; it is returned in `unchecked` so the nutritionist is
  told to check the dishes themselves (the planner still screens dish names for
  its words).
  """

  alias Mehungry.Food.Allergens

  @intake_keys ~w(allergies food_intolerances)

  # Entries that describe the reaction, not a food ("anaphylaxis", "carries an
  # EpiPen") — not reported as unchecked allergies.
  @reaction ~r/anaphyla|epi-?pen|adrenalin|severe|hives|reaction|rash|swelling|αναφυλα|σοβαρ|αντίδρασ|αντιδρασ|κνίδωσ|κνιδωσ|πρήξιμ|πρηξιμ|αδρεναλ/iu

  # What a free-text box holds when the answer is "nothing".
  @non_answers ~w(no none nil nothing n/a na nope - όχι οχι κανένα κανενα καμία καμια τίποτα τιποτα)

  @doc """
  `%{allergens, intolerances, recorded_allergens, recorded_intolerances, notes,
  unchecked}` for a client file and its current intake (either may be nil).
  `allergens` / `intolerances` are what is enforced (ticked ∪ found in text).
  """
  def for_file(record, intake) do
    recorded_allergens = (record && record.allergens) || []
    recorded_intolerances = (record && record.intolerances) || []
    notes = record && record.allergy_notes

    entries = text_entries(notes) ++ intake_entries(intake)
    found = Enum.map(entries, &{&1, Allergens.codes_in_text(&1)})

    %{
      allergens: Enum.uniq(recorded_allergens ++ Enum.flat_map(found, fn {_, {a, _}} -> a end)),
      intolerances:
        Enum.uniq(recorded_intolerances ++ Enum.flat_map(found, fn {_, {_, i}} -> i end)),
      recorded_allergens: recorded_allergens,
      recorded_intolerances: recorded_intolerances,
      notes: notes,
      unchecked:
        for({text, {[], []}} <- found, not Regex.match?(@reaction, text), uniq: true, do: text)
    }
  end

  @doc "True when nothing is recorded or found."
  def none?(%{allergens: [], intolerances: [], unchecked: []}), do: true
  def none?(_), do: false

  @doc "The planner's allergen terms for these allergies (`Allergens.guard_terms/2`)."
  def guard_terms(%{allergens: a, intolerances: i}), do: Allergens.guard_terms(a, i)

  @doc "Labels of the enforced codes (intolerances marked as such), e.g. for the AI prompt."
  def labels(%{allergens: a, intolerances: i}, locale \\ "en") do
    Enum.map(a, &Allergens.label(&1, locale)) ++
      Enum.map(i, &"#{Allergens.label(&1, locale)} (intolerance)")
  end

  defp intake_entries(%{details: details}) when is_map(details),
    do: Enum.flat_map(@intake_keys, &text_entries(Map.get(details, &1)))

  defp intake_entries(_), do: []

  # One entry per comma / semicolon / line — but a comma inside brackets stays
  # ("Peanut allergy (anaphylaxis, carries EpiPen)" is one entry).
  defp text_entries(list) when is_list(list), do: Enum.flat_map(list, &text_entries/1)

  defp text_entries(text) when is_binary(text) do
    text
    |> String.split(~r/[,;\n](?![^()]*\))/u, trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(String.length(&1) < 3 or String.downcase(&1) in @non_answers))
  end

  defp text_entries(_), do: []
end
