defmodule Mehungry.Food.Allergens do
  @moduledoc """
  The 14 allergens EU Regulation 1169/2011 (Annex II) requires to be declared,
  plus the intolerances a person can mark, each with EN/EL labels and the words
  the AI meal planner uses to keep them out of a plan.

  The planner matches these terms as **substrings** of recipe titles and
  ingredient names (`MealPlanCore` curated `avoid_terms`), which is deliberately
  strict: "egg" also drops "eggplant", "nuts" also drops "doughnuts" and USDA's
  "Nuts, mixed nuts". A wrongly dropped dish costs variety; a
  missed allergen costs safety. Every term is also given without Greek accents,
  so "πίτα" catches "σπανακόπιτα".

  Only `lactose` and `gluten_coeliac` intolerances are enforced as hard rules.
  `fructose`, `histamine` and `other` are told to the planner and the nutritionist
  but not filtered: their food lists are too individual to guess.

  A food that is logged or named as one item hides what it is made of, so the
  common compound foods carry their allergens by name (worklist 6-A): hummus →
  sesame; pesto → tree nuts, milk; baklava → tree nuts, gluten; tzatziki → milk;
  Worcestershire → fish; soy sauce → soy, gluten; satay → peanuts; nougat →
  tree nuts; granola / muesli → tree nuts, gluten; beer → gluten; spanakopita,
  tiropita, moussaka, pastitsio → gluten, milk, eggs.

  "Φιστίκια" alone counts as both peanuts and tree nuts (in everyday Greek it is
  either), but "αράπικα φιστίκια" and "φιστικοβούτυρο" are peanuts only and
  "φιστίκια Αιγίνης" pistachios only (`@only_one`).

  The planner still cannot see every ingredient of every dish, so the person and
  their nutritionist should always check a plan.
  """

  @allergens [
    {"gluten", "Gluten", "Γλουτένη",
     ~w(wheat flour bread pasta spaghetti noodle barley rye couscous bulgur semolina seitan pita
        filo phyllo cracker biscuit cake croissant pie trahana rusk orzo soy_sauce beer granola
        muesli baklava spanakopita tiropita moussaka pastitsio
        σιτάρ σιταρ αλεύρ αλευρ ψωμ μακαρόν μακαρον ζυμαρικ κριθάρ κριθαρ σίκαλ σικαλ πλιγούρ
        πλιγουρ σιμιγδάλ σιμιγδαλ πίτα φύλλο τραχαν παξιμάδ παξιμαδ κουσκούς χυλοπίτ μπισκότ κέικ
        μπίρα μπύρα μούσλι μπακλαβ μουσακ παστίτσ)},
    {"crustaceans", "Crustaceans", "Οστρακοειδή",
     ~w(shrimp prawn crab lobster crayfish langoustine γαρίδ καβούρ αστακ καραβίδ)},
    {"eggs", "Eggs", "Αυγά",
     ~w(egg mayonnaise meringue omelet frittata spanakopita tiropita moussaka pastitsio
        αυγ αβγ μαγιονέζ ομελέτ μαρέγκ σπανακόπιτ τυρόπιτ μουσακ παστίτσ)},
    {"fish", "Fish", "Ψάρια",
     ~w(fish salmon cod tuna sardine anchov mackerel trout bream sea_bass taramas worcestershire
        ψάρ σολομ μπακαλιάρ τόνο σαρδέλ γαύρ σκουμπρ πέστροφ τσιπούρ λαβράκ ταραμ)},
    # In everyday Greek "φιστίκια" are often peanuts (and "φιστίκια Αιγίνης"
    # pistachios), so the word counts for both — a wrongly dropped dish costs
    # variety, a missed one safety.
    {"peanuts", "Peanuts", "Αράπικα φιστίκια",
     ~w(peanut groundnut satay αράπικ φυστικοβούτυρ φιστικοβούτυρ φιστίκ φυστίκ)},
    {"soy", "Soy", "Σόγια", ~w(soy soya tofu edamame tempeh miso σόγι τόφου)},
    {"milk", "Milk", "Γάλα",
     ~w(milk cheese butter cream yogurt yoghurt feta mozzarella parmesan ricotta mascarpone
        halloumi ghee whey casein kefir bechamel béchamel tzatziki pesto spanakopita tiropita
        moussaka pastitsio
        γάλα γαλακ τυρ φέτα βούτυρ κρέμα γιαούρτ μυζήθρ γραβιέρ κασέρ ανθότυρ μανούρ μπεσαμέλ
        τζατζίκ σπανακόπιτ μουσακ παστίτσ)},
    {"nuts", "Tree nuts", "Ξηροί καρποί",
     ~w(almond walnut hazelnut cashew pistachio pecan macadamia praline marzipan
        brazil nuts pine_nut pignoli nutella gianduja pesto nut_butter baklava nougat granola
        muesli
        αμύγδαλ καρύδ φουντούκ κάσιου φιστίκ φυστίκ πραλίν κουκουνάρ μπακλαβ μαντολάτ μούσλι)},
    {"celery", "Celery", "Σέλινο", ~w(celery celeriac σέλιν)},
    {"mustard", "Mustard", "Μουστάρδα", ~w(mustard μουστάρδ)},
    {"sesame", "Sesame", "Σουσάμι",
     ~w(sesame tahini halva hummus houmous σουσάμ ταχίν χαλβά χούμους)},
    {"sulphites", "Sulphites", "Θειώδη", ~w(wine sulphite sulfite κρασ θειώδ)},
    {"lupin", "Lupin", "Λούπινο", ~w(lupin λούπιν)},
    {"molluscs", "Molluscs", "Μαλάκια",
     ~w(octopus squid calamari mussel clam oyster scallop cuttlefish snail
        χταπόδ καλαμάρ μύδι στρείδ σουπιά σαλιγκάρ χτένι)}
  ]

  @intolerances [
    {"lactose", "Lactose", "Λακτόζη",
     ~w(milk cream ice_cream ricotta cottage mascarpone condensed evaporated lactose bechamel
        γάλα κρέμα παγωτ μυζήθρ ανθότυρ ρικότα μπεσαμέλ)},
    {"gluten_coeliac", "Gluten / coeliac", "Γλουτένη / κοιλιοκάκη", :gluten},
    {"fructose", "Fructose", "Φρουκτόζη", []},
    {"histamine", "Histamine", "Ισταμίνη", []},
    {"other", "Other", "Άλλη", []}
  ]

  @doc "Allergen codes, in display order."
  def codes, do: Enum.map(@allergens, &elem(&1, 0))

  @doc "Intolerance codes, in display order."
  def intolerance_codes, do: Enum.map(@intolerances, &elem(&1, 0))

  @doc "`[%{code, label}]` for the allergens, labelled in `locale`."
  def options(locale \\ "en"), do: Enum.map(@allergens, &option(&1, locale))

  @doc "`[%{code, label}]` for the intolerances, labelled in `locale`."
  def intolerance_options(locale \\ "en"), do: Enum.map(@intolerances, &option(&1, locale))

  defp option({code, en, el, _terms}, locale),
    do: %{code: code, label: if(locale == "el", do: el, else: en)}

  @doc "The label of an allergen or intolerance code in `locale` (the code itself when unknown)."
  def label(code, locale \\ "en") do
    case Enum.find(@allergens ++ @intolerances, &(elem(&1, 0) == code)) do
      {_code, en, el, _terms} -> if locale == "el", do: el, else: en
      nil -> code
    end
  end

  @doc """
  The terms the planner keeps out of a plan for these allergen and intolerance
  codes: downcased, with accent-free Greek variants, de-duplicated.
  """
  def guard_terms(allergens, intolerances \\ []) do
    allergen_terms = Enum.flat_map(List.wrap(allergens), &allergen_terms/1)
    intolerance_terms = Enum.flat_map(List.wrap(intolerances), &intolerance_terms/1)

    (allergen_terms ++ intolerance_terms)
    |> Enum.flat_map(&[&1, strip_accents(&1)])
    |> Enum.map(&String.downcase/1)
    |> Enum.uniq()
  end

  @doc "True when this intolerance is enforced as a hard rule (has guard terms)."
  def enforced_intolerance?(code), do: intolerance_terms(code) != []

  defp allergen_terms(code) do
    case Enum.find(@allergens, &(elem(&1, 0) == code)) do
      {_code, _en, _el, terms} -> Enum.map(terms, &unescape/1)
      nil -> []
    end
  end

  defp intolerance_terms(code) do
    case Enum.find(@intolerances, &(elem(&1, 0) == code)) do
      {_code, _en, _el, :gluten} -> allergen_terms("gluten")
      {_code, _en, _el, terms} -> Enum.map(terms, &unescape/1)
      nil -> []
    end
  end

  # Words people use in a free-text allergy note that are not among the planner
  # terms: "shellfish", "dairy", "coeliac"… (word starts, any case).
  @aliases [
    {"nuts", :allergen, ~w(nut tree_nut ξηρ καρπ)},
    {"milk", :allergen, ~w(dairy γαλακτοκομ)},
    {"crustaceans", :allergen, ~w(shellfish seafood θαλασσιν οστρακοειδ)},
    {"molluscs", :allergen, ~w(shellfish seafood θαλασσιν μαλάκι μαλακι)},
    {"gluten", :allergen, ~w(gluten γλουτ)},
    {"gluten_coeliac", :intolerance, ~w(coeliac celiac κοιλιοκ)},
    {"lactose", :intolerance, ~w(lactose λακτόζ λακτοζ)},
    {"fructose", :intolerance, ~w(fructose φρουκτόζ φρουκτοζ)},
    {"histamine", :intolerance, ~w(histamine ισταμ)},
    {"sulphites", :allergen, ~w(sulfite sulphite sulfur)}
  ]

  # Phrases holding a shared token ("φιστίκ") that name one allergen only: the
  # phrase is taken out of the text before the *other* allergen is looked for.
  # Matched on lower-case, accent-free text.
  @only_one %{
    "nuts" => [
      ~r/αραπικ\p{L}*\s+φ[ιυ]στικ\p{L}*/u,
      ~r/φ[ιυ]στικ\p{L}*\s+αραπικ\p{L}*/u,
      ~r/φ[ιυ]στικοβουτυρ\p{L}*/u
    ],
    "peanuts" => [~r/φ[ιυ]στικ\p{L}*\s+αιγιν\p{L}*/u]
  }

  # A lactose-free food ("Milk, lactose free", "γάλα χωρίς λακτόζη") is what a
  # lactose intolerance allows (7-C): it isn't checked for lactose at all. A milk
  # allergy still catches it — it is milk.
  @lactose_free ~r/lactose[- ]free|χωρι[σς]\s+λακτοζ/u

  # The text with the phrases that name another allergen (not `code`) blanked.
  defp without_other(text, "lactose"),
    do: if(Regex.match?(@lactose_free, text), do: "", else: text)

  defp without_other(text, code),
    do: Enum.reduce(Map.get(@only_one, code, []), text, &Regex.replace(&1, &2, " "))

  @doc """
  The allergen and intolerance codes a free-text note names ("Peanut allergy
  (anaphylaxis)", "αλλεργία στο σουσάμι"), as `{allergens, intolerances}`.
  Planner terms, labels and common words ("shellfish", "dairy", "coeliac") are
  matched at word starts, ignoring case and Greek accents.
  """
  def codes_in_text(text) when is_binary(text) do
    words = normalize(text)

    allergens =
      for {code, en, el, terms} <- @allergens,
          named?(without_other(words, code), [en, el | terms] ++ alias_words(code, :allergen)),
          do: code

    intolerances =
      for {code, en, el, terms} <- @intolerances,
          code != "other",
          named?(
            words,
            [en, el | List.wrap(terms_list(terms))] ++ alias_words(code, :intolerance)
          ),
          do: code

    {allergens, intolerances}
  end

  def codes_in_text(_), do: {[], []}

  @doc """
  The allergen / intolerance codes whose planner terms appear in any of `names`
  (recipe titles, ingredient names), as `[{code, [matching name]}]` — the same
  substring test the planner's guards apply.
  """
  def codes_in_names(names, allergens, intolerances \\ []) do
    lowered = Enum.map(names, &{&1, normalize(to_string(&1))})

    for {code, terms} <-
          Enum.map(List.wrap(allergens), &{&1, guard_terms([&1])}) ++
            Enum.map(List.wrap(intolerances), &{&1, guard_terms([], [&1])}),
        terms != [],
        hits =
          for(
            {name, low} <- lowered,
            low = without_other(low, code),
            Enum.any?(terms, &String.contains?(low, &1)),
            do: name
          ),
        hits != [],
        do: {code, Enum.uniq(hits)}
  end

  # Dairy foods with little lactose — strained yogurt, kefir, hard and brined
  # cheeses — which the lactose intolerance deliberately lets through (7-B).
  @low_lactose ~w(yogurt yoghurt kefir feta parmesan parmigiano graviera gruyere kefalotyri
                  kasseri halloumi cheddar gouda emmental pecorino
                  γιαουρτ κεφιρ φετα γραβιερ κεφαλοτυρ κασερ παρμεζ χαλουμ πεκοριν)

  @doc """
  True when one of `names` is a low-lactose dairy food (strained yogurt, kefir, a
  hard or brined cheese) and none holds a lactose term: what a lactose-intolerant
  client may eat on purpose, said so it doesn't read as a missed allergen.
  """
  def low_lactose_dairy?(names) do
    lowered = Enum.map(names, &normalize(to_string(&1)))

    Enum.any?(lowered, fn low -> Enum.any?(@low_lactose, &String.contains?(low, &1)) end) and
      codes_in_names(names, [], ["lactose"]) == []
  end

  defp terms_list(terms) when is_list(terms), do: terms
  defp terms_list(_gluten), do: []

  defp alias_words(code, kind) do
    for {^code, ^kind, words} <- @aliases, word <- words, do: unescape(word)
  end

  defp named?(text, words) do
    Enum.any?(words, fn word ->
      word = normalize(word)
      word != "" and Regex.match?(~r/(?<![\p{L}])#{Regex.escape(word)}/u, text)
    end)
  end

  defp normalize(string), do: string |> String.downcase() |> strip_accents()

  # `~w` cannot hold a space, so a two-word term is written with "_" ("sea_bass").
  defp unescape(term), do: String.replace(term, "_", " ")

  @doc "The string with combining accents removed (\"πίτα\" → \"πιτα\")."
  def strip_accents(string) do
    string
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.normalize(:nfc)
  end
end
