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

  A free-text entry that names no known allergen ("kiwi (severe)") is returned
  in `unchecked`, so the nutritionist is told to check the dishes themselves,
  and its food words (reaction and filler words dropped: "kiwi") in
  `unchecked_terms`: the planner keeps out dishes and ingredients whose names
  contain them, and the draft check flags them — by name only, so a food under
  another name still gets through.
  """

  alias Mehungry.Food.Allergens

  @intake_keys ~w(allergies food_intolerances)

  # Words that describe the reaction, not a food ("anaphylaxis", "carries an
  # EpiPen"). An entry made only of these is not an allergy to report; one with
  # a food left over ("kiwi (severe)") is.
  @reaction ~r/anaphyla|epi-?pen|adrenalin|severe|hives|reaction|rash|swelling|αναφυλα|σοβαρ|αντίδρασ|αντιδρασ|κνίδωσ|κνιδωσ|πρήξιμ|πρηξιμ|αδρεναλ/iu

  # Words around the food in an allergy note ("allergic to", "carries an").
  @filler ~w(allergy allergies allergic intolerance intolerant intolerances sensitive
             sensitivity mild very slight some the and with has have carries carry
             carrying uses use needs need always only also from food foods
             αλλεργια αλλεργιες αλλεργικος αλλεργικη αλλεργικο δυσανεξια δυσανεξιες
             ευαισθησια στο στα στη στην στον στις στους και απο εχει παντα μονο
             ηπια ελαφρια τροφες τροφη)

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

    # Entries naming no known allergen, with the food words left in them.
    unknown =
      for {text, {[], []}} <- found,
          words = food_words(text),
          words != [],
          uniq: true,
          do: {text, Enum.join(words, " ")}

    %{
      allergens: Enum.uniq(recorded_allergens ++ Enum.flat_map(found, fn {_, {a, _}} -> a end)),
      intolerances:
        Enum.uniq(recorded_intolerances ++ Enum.flat_map(found, fn {_, {_, i}} -> i end)),
      recorded_allergens: recorded_allergens,
      recorded_intolerances: recorded_intolerances,
      notes: notes,
      unchecked: Enum.map(unknown, &elem(&1, 0)),
      unchecked_terms: unknown |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
    }
  end

  # The words of an entry that may name a food: not the reaction, not filler.
  defp food_words(text) do
    ~r/\p{L}+/u
    |> Regex.scan(text)
    |> List.flatten()
    |> Enum.map(&String.downcase/1)
    |> Enum.reject(fn word ->
      bare = Allergens.strip_accents(word)

      String.length(word) < 3 or bare in @filler or word in @non_answers or
        Regex.match?(@reaction, word)
    end)
  end

  @doc "True when nothing is recorded or found."
  def none?(%{allergens: [], intolerances: [], unchecked: []} = allergies),
    do: Map.get(allergies, :unchecked_terms, []) == []

  def none?(_), do: false

  @doc """
  The planner's allergen terms for these allergies (`Allergens.guard_terms/2`),
  plus the food words of entries naming no known allergen.
  """
  def guard_terms(%{allergens: a, intolerances: i} = allergies) do
    words = Map.get(allergies, :unchecked_terms, [])
    Enum.uniq(Allergens.guard_terms(a, i) ++ words ++ Enum.map(words, &Allergens.strip_accents/1))
  end

  @doc """
  The allergen / intolerance codes these allergies find in `names` (a dish's
  title, its ingredients' names), plus the food words of entries naming no known
  allergen, reported as the word itself ("kiwi"). The one check behind the
  draft review and the client calendar.
  """
  def codes_in_names(names, %{allergens: a, intolerances: i} = allergies) do
    codes = names |> Allergens.codes_in_names(a, i) |> Enum.map(&elem(&1, 0))
    bare = Enum.map(names, &(&1 |> to_string() |> String.downcase() |> Allergens.strip_accents()))

    words =
      for word <- Map.get(allergies, :unchecked_terms, []),
          Enum.any?(bare, &String.contains?(&1, Allergens.strip_accents(word))),
          do: word

    codes ++ words
  end

  def codes_in_names(_names, _allergies), do: []

  @doc "True when there is something to check a dish against."
  def checkable?(%{allergens: a, intolerances: i} = allergies),
    do: a != [] or i != [] or Map.get(allergies, :unchecked_terms, []) != []

  def checkable?(_), do: false

  @doc "Labels of the enforced codes (intolerances marked as such), e.g. for the AI prompt."
  def labels(%{allergens: a, intolerances: i}, locale \\ "en") do
    Enum.map(a, &Allergens.label(&1, locale)) ++
      Enum.map(i, &"#{Allergens.label(&1, locale)} (intolerance)")
  end

  defp intake_entries(%{details: details}) when is_map(details),
    do: Enum.flat_map(@intake_keys, &text_entries(Map.get(details, &1)))

  defp intake_entries(_), do: []

  # One entry per comma / semicolon / line / "and" / slash — but not inside
  # brackets ("Peanut allergy (anaphylaxis, carries EpiPen)" is one entry), so
  # "milk and kiwi" is two and the kiwi is not hidden behind the milk.
  defp text_entries(list) when is_list(list), do: Enum.flat_map(list, &text_entries/1)

  defp text_entries(text) when is_binary(text) do
    text
    |> String.split(~r/(?:[,;\n\/&+]|\s(?:and|or|και|ή)\s)(?![^()]*\))/iu, trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(String.length(&1) < 3 or String.downcase(&1) in @non_answers))
  end

  defp text_entries(_), do: []
end
