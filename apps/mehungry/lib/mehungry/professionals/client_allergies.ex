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
  another name still gets through. Greek food words are also looked up as
  English catalogue words (`Food.GreekFoodNames`: "ακτινίδιο" → "kiwifruit").

  **One record, with suggestions (worklist 6-A).** What the nutritionist ticked
  is the record. Everything inferred — an allergen found in their own note or
  the intake's free text, the client's own answers (with consent), a food named
  only in the intake — is a **suggestion** with its source, shown on the file as
  "Suggested — confirm". Confirming ticks it (or, for a food with no allergen
  code, copies it into the note); dismissing stops it being suggested and
  enforced. Pending suggestions are still enforced — a missed allergen costs
  safety — but only the record and the nutritionist's own note are printed.
  The client's own answers can be dismissed too (after a confirm), under a key
  that holds what the client said (`dismiss_key/1`): when the client changes
  the answer, the suggestion comes back. A dismissal can be undone
  (`dismissed`, `Professionals.restore_allergy_suggestion/2`).
  """

  alias Mehungry.Food.{Allergens, GreekFoodNames}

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
  The allergies on a client file, from the `record`, its current `intake` and
  (with consent) the client's own answers `own` (`%{allergens, intolerances}`
  from their food preferences, plus `answers` — their answers to the
  nutritionist's allergy / intolerance questions — and `intolerance_note`, read
  as free text; or nil):

    * `allergens` / `intolerances` — what is enforced: the record plus every
      suggestion not dismissed;
    * `recorded_allergens` / `recorded_intolerances` / `notes` — the record;
    * `suggestions` — `[%{key, kind, code, text, sources}]`, `kind` `:allergen`,
      `:intolerance` or `:entry` (a food with no allergen code), `sources` among
      `:notes`, `:intake`, `:client`;
    * `unchecked` / `unchecked_terms` — entries naming no known allergen, and
      their food words (with English catalogue words for Greek ones), checked by
      name.
  """
  def for_file(record, intake, own \\ nil) do
    recorded_allergens = (record && record.allergens) || []
    recorded_intolerances = (record && record.intolerances) || []
    notes = record && record.allergy_notes
    dismissed = (record && Map.get(record, :allergy_dismissed)) || []

    entries =
      Enum.map(text_entries(notes), &{&1, :notes}) ++
        Enum.map(intake_entries(intake), &{&1, :intake}) ++
        Enum.map(own_entries(own), &{&1, :client})

    found =
      Enum.map(entries, fn {text, source} -> {text, source, Allergens.codes_in_text(text)} end)

    code_suggestions =
      (for({text, source, {a, _}} <- found, code <- a, do: {:allergen, code, source, text}) ++
         for({text, source, {_, i}} <- found, code <- i, do: {:intolerance, code, source, text}) ++
         for(code <- own_codes(own, :allergens), do: {:allergen, code, :client, nil}) ++
         for(code <- own_codes(own, :intolerances), do: {:intolerance, code, :client, nil}))
      |> Enum.reject(fn {kind, code, _, _} ->
        code in if(kind == :allergen, do: recorded_allergens, else: recorded_intolerances)
      end)
      |> Enum.group_by(fn {kind, code, _, _} -> {kind, code} end)
      |> Enum.map(fn {{kind, code}, hits} ->
        %{
          key: "#{kind}:#{code}",
          kind: kind,
          code: code,
          text:
            hits
            |> Enum.map(&elem(&1, 3))
            |> Enum.reject(&is_nil/1)
            |> Enum.uniq()
            |> Enum.join(" · ")
            |> blank_nil(),
          sources: hits |> Enum.map(&elem(&1, 2)) |> Enum.uniq()
        }
      end)
      # A dismissal of the client's own answer holds what they said, so a
      # changed answer is suggested again.
      |> Enum.reject(&dismissed?(&1, dismissed))
      |> Enum.sort_by(&{&1.kind != :allergen, &1.code})

    # Entries naming no known allergen, with the food words left in them.
    unknown =
      for {text, source, {[], []}} <- found,
          words = food_words(text),
          words != [],
          source == :notes or entry_key(text) not in dismissed,
          uniq: true,
          do: {text, source, words}

    # A food named only in the intake or by the client is a suggestion; one in
    # the note is the record.
    entry_suggestions =
      for {text, source, _words} <- unknown,
          source in [:intake, :client],
          !(notes && String.contains?(String.downcase(notes), String.downcase(text))),
          uniq: true,
          do: %{key: entry_key(text), kind: :entry, code: nil, text: text, sources: [source]}

    words = unknown |> Enum.flat_map(&elem(&1, 2)) |> Enum.uniq()

    %{
      allergens:
        Enum.uniq(
          recorded_allergens ++ for(%{kind: :allergen, code: c} <- code_suggestions, do: c)
        ),
      intolerances:
        Enum.uniq(
          recorded_intolerances ++ for(%{kind: :intolerance, code: c} <- code_suggestions, do: c)
        ),
      recorded_allergens: recorded_allergens,
      recorded_intolerances: recorded_intolerances,
      notes: notes,
      suggestions: code_suggestions ++ entry_suggestions,
      dismissed: dismissed_list(dismissed),
      unchecked: unknown |> Enum.map(&elem(&1, 0)) |> Enum.uniq(),
      unchecked_terms: Enum.uniq(words ++ GreekFoodNames.english_words(words))
    }
  end

  @doc """
  What dismissing a suggestion stores: its key, or — when the client's own
  answers name it — its key with what they said ("allergen:nuts|Φυστίκια"), so
  the suggestion returns when the answer changes. A food entry's key already
  is its text.
  """
  def dismiss_key(%{kind: :entry, key: key}), do: key

  def dismiss_key(%{key: key, sources: sources} = s) do
    if :client in sources, do: key <> "|" <> (s.text || ""), else: key
  end

  defp dismissed?(s, dismissed) do
    stored = dismiss_key(s)
    stored in dismissed or (s.key in dismissed and :client not in s.sources)
  end

  # The allergy suggestions the nutritionist dismissed, to restore one:
  # `[%{stored, kind, code, text}]` (pregnancy answers are kept elsewhere).
  defp dismissed_list(dismissed) do
    for stored <- dismissed,
        [key | rest] = String.split(stored, "|", parts: 2),
        [kind, value] <- [String.split(key, ":", parts: 2)],
        kind in ~w(allergen intolerance entry) do
      text = List.first(rest)

      case kind do
        "entry" ->
          %{stored: stored, kind: :entry, code: nil, text: value}

        _ ->
          %{
            stored: stored,
            kind: String.to_existing_atom(kind),
            code: value,
            text: blank_nil(text || "")
          }
      end
    end
  end

  @doc "The key a free-text entry is dismissed under."
  def entry_key(text), do: "entry:" <> (text |> String.downcase() |> String.trim())

  # What the client wrote themselves (8-C): their answers to the nutritionist's
  # allergy / intolerance questions and their own intolerance note.
  defp own_entries(nil), do: []

  defp own_entries(own),
    do: text_entries(List.wrap(Map.get(own, :answers)) ++ [Map.get(own, :intolerance_note)])

  defp own_codes(nil, _key), do: []
  defp own_codes(own, key), do: Map.get(own, key) || []

  defp blank_nil(""), do: nil
  defp blank_nil(text), do: text

  @doc """
  The lines a printed plan shows (6-A): each recorded allergen and intolerance,
  with the note entry that names it ("Peanuts — anaphylaxis, carries an
  EpiPen"), then the rest of the nutritionist's note in their own words.
  Suggestions are not printed until confirmed.
  """
  def print_lines(%{recorded_allergens: a, recorded_intolerances: i, notes: notes}, labeler) do
    entries = text_entries(notes)

    {lines, used} =
      Enum.map_reduce(
        Enum.map(a, &{:allergen, &1}) ++ Enum.map(i, &{:intolerance, &1}),
        [],
        fn {kind, code}, used ->
          named =
            Enum.filter(entries, fn entry ->
              {ea, ei} = Allergens.codes_in_text(entry)
              code in if(kind == :allergen, do: ea, else: ei)
            end)

          detail =
            named |> Enum.map(&severity_text/1) |> Enum.reject(&(&1 == "")) |> Enum.join("; ")

          label = labeler.(kind, code)
          {if(detail == "", do: label, else: label <> " — " <> detail), used ++ named}
        end
      )

    lines ++ Enum.reject(entries, &(&1 in used))
  end

  def print_lines(_allergies, _labeler), do: []

  @doc "Whether an allergy entry names a reaction (\"anaphylaxis 2019\", \"carries an EpiPen\")."
  def reaction?(text) when is_binary(text), do: Regex.match?(@reaction, text)
  def reaction?(_), do: false

  @doc """
  The reaction recorded for allergen `code` in the nutritionist's note
  ("anaphylaxis 2019"), or nil (9-D: said before a food holding it is added).
  """
  def reaction_for(%{notes: notes}, code) do
    notes
    |> text_entries()
    |> Enum.filter(fn entry ->
      {a, i} = Allergens.codes_in_text(entry)
      code in a or code in i
    end)
    |> Enum.map(&severity_text/1)
    |> Enum.filter(&reaction?/1)
    |> case do
      [] -> nil
      found -> Enum.join(found, "; ")
    end
  end

  def reaction_for(_allergies, _code), do: nil

  @doc "The hard \"avoid\" foods to print with the allergies (8-G)."
  def avoid_lines(allergies), do: Map.get(allergies || %{}, :avoid_foods, [])

  # What an entry says beyond naming the allergen: the reaction / severity, or
  # the entry itself when it names more than that.
  defp severity_text(entry) do
    case Regex.run(~r/\(([^)]*)\)/u, entry) do
      [_, inside] -> String.trim(inside)
      _ -> if food_words(entry) == [] or Regex.match?(@reaction, entry), do: entry, else: ""
    end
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

  @doc """
  The client file's **hard** "avoid" foods (8-G, `ClientFoodNotes.avoid_foods/2`)
  added to `allergies`: their terms are enforced like a food named in the
  allergy note (`unchecked_terms` — marks, the AI's guard, the draft review, the
  exchange printout), a match is reported by the food's label
  (`unchecked_labels`), and `avoid_foods` lists the labels for the printed card.
  """
  def with_avoid_foods(allergies, foods) when is_map(allergies) do
    hard = Enum.filter(foods, &(&1.strength == "hard"))

    labels = for f <- hard, t <- f.terms, into: %{}, do: {t, f.label}

    allergies
    |> Map.update(:unchecked_terms, Map.keys(labels), &Enum.uniq(&1 ++ Map.keys(labels)))
    |> Map.update(:unchecked_labels, labels, &Map.merge(&1, labels))
    |> Map.put(:avoid_foods, Enum.map(hard, & &1.label))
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

    labels = Map.get(allergies, :unchecked_labels, %{})

    words =
      for word <- Map.get(allergies, :unchecked_terms, []),
          Enum.any?(bare, &String.contains?(&1, Allergens.strip_accents(word))),
          do: Map.get(labels, word, word)

    Enum.uniq(codes ++ words)
  end

  def codes_in_names(_names, _allergies), do: []

  @doc """
  What every view of a meal marks on one item (7-B): `codes` — the allergies
  `codes_in_names/2` finds — and `low_lactose`, true when the client is lactose
  intolerant (not milk-allergic) and the item is a low-lactose dairy food that
  passes on purpose (`Allergens.low_lactose_dairy?/1`).
  """
  def item_mark(names, allergies) do
    codes = codes_in_names(names, allergies)
    %{codes: codes, low_lactose: codes == [] and low_lactose?(names, allergies)}
  end

  defp low_lactose?(names, %{allergens: a, intolerances: i}),
    do: "lactose" in i and "milk" not in a and Allergens.low_lactose_dairy?(names)

  defp low_lactose?(_names, _allergies), do: false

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

  # One entry per comma / semicolon / full stop / line / "and" / slash — but not inside
  # brackets ("Peanut allergy (anaphylaxis, carries EpiPen)" is one entry), so
  # "milk and kiwi" is two and the kiwi is not hidden behind the milk.
  defp text_entries(list) when is_list(list), do: Enum.flat_map(list, &text_entries/1)

  defp text_entries(text) when is_binary(text) do
    text
    |> String.split(~r/(?:[,;\n\/&+]|\.(?=\s|$)|\s(?:and|or|και|ή)\s)(?![^()]*\))/iu,
      trim: true
    )
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(String.length(&1) < 3 or String.downcase(&1) in @non_answers))
  end

  defp text_entries(_), do: []
end
