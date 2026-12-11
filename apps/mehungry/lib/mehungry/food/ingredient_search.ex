defmodule Mehungry.Food.IngredientSearch do
  # Trigger the fuzzy fallback when prefix results fall below this count.
  @prefix_sufficient 10
  # Upper bound on total results returned.
  @max_results 20
  # Minimum pg_trgm word_similarity score to include a fuzzy result.
  @fuzzy_threshold 0.3

  @moduledoc """
  Ranked ingredient search backed by the local USDA database.

  ## Search strategy

  ### Primary: prefix match on `search_name`

  `search_name` is the lowercased, punctuation-stripped version of the USDA
  ingredient name stored on each row (e.g. "Salt, table" → "salt table").
  Prefix matching on this column is fast (btree-friendly) and handles the
  USDA "Primary, qualifier" naming convention well: a user typing "salt"
  will hit every ingredient whose primary word is "salt".

  Multi-word queries (e.g. "olive oil") additionally match rows where all
  words appear in any order, so both "Olive oil, salad or cooking" and
  "Oil, olive" are found.

  ### Ranking (within prefix results)

  1. **Exact match** — `search_name` equals the full normalized query.
  2. **Word similarity** (pg_trgm `word_similarity`) — scores how closely
     the query matches the single best-matching word in the ingredient name.
     This naturally promotes "Salt, table" for the query "salt" because the
     word "Salt" is a perfect match.
  3. **Short name first** — "Salt, table" (10 chars) beats
     "Salt substitute, principal ingredient…" (50+ chars).  Shorter USDA
     names are generally the canonical, least-qualified forms.
  4. **USDA food class preference** — Foundation > SR Legacy > Survey (FNDDS)
     > Experimental > other.  Foundation data is the most complete and
     analytically verified.
  5. **Alphabetical tiebreak** — stable ordering for equal-scored rows.

  ### Fuzzy fallback (pg_trgm `word_similarity`)

  When fewer than #{@prefix_sufficient} prefix results are found, the search
  supplements with trigram-similarity matches on the `name` column (which
  has a GIN trigram index).  This handles typos and partial words (e.g.
  "olivve" → "Olive oil").  The fallback threshold is #{@fuzzy_threshold}.
  """

  import Ecto.Query
  alias Mehungry.Repo
  alias Mehungry.Food.Ingredient
  alias Mehungry.Food.IngredientScope
  alias Mehungry.Food.IngredientTranslation

  # ═════════════════════════════════════════════════════════════════════════
  # Public API
  # ═════════════════════════════════════════════════════════════════════════

  @doc """
  Searches ingredients and returns up to #{@max_results} results ranked by
  relevance.

  Accepts an optional `classes` list to restrict results to specific USDA
  food classes (e.g. `["Foundation", "SR Legacy"]`).

  `owner_id` scopes visibility: global rows (`user_id IS NULL`) are always
  returned, plus the caller's own private ingredients when their id is passed.
  With `owner_id = nil` only global rows are visible, so private ingredients
  never leak to callers that don't pass a viewer.
  """
  def search(search_term, classes \\ [], owner_id \\ nil) do
    normalized = Ingredient.normalize_string(search_term)

    if normalized == "" do
      []
    else
      # Resolved once and shared by both queries so the second-layer category
      # lookups (8 category reads) don't run twice when the fuzzy fallback fires.
      secondary_ids = IngredientScope.second_layer_category_ids()

      prefix_results =
        run_prefix_query(normalized, search_term, classes, owner_id, secondary_ids)

      if length(prefix_results) >= @prefix_sufficient do
        prefix_results
      else
        needed = @max_results - length(prefix_results)
        exclude_ids = Enum.map(prefix_results, & &1.id)

        fuzzy_results =
          run_fuzzy_query(normalized, exclude_ids, needed, classes, owner_id, secondary_ids)

        prefix_results ++ fuzzy_results
      end
    end
  end

  @doc "Returns only `%{id: id, name: name}` maps — lightweight version for select dropdowns."
  def search_for_select(search_term, classes \\ [], owner_id \\ nil) do
    search(search_term, classes, owner_id)
    |> Enum.map(fn i -> %{id: i.id, name: i.name} end)
  end

  # Partial/processed forms to drop when the query didn't ask for them, so e.g.
  # "eggs" resolves to "Eggs, whole, raw" rather than "egg white, dried".
  @partial_indicators ~w(yolk white albumen powder dried dehydrated freeze extract concentrate)

  @doc """
  Searches, then applies the name-relevance ranking + filtering used to turn a
  plain ingredient name into one confident DB match (the AI recipe agent and the
  Spoonacular importer share this). In order it:

    1. `search/3` — ranked prefix + fuzzy fallback.
    2. `rerank_by_name/2` — floats candidates whose first word matches the query.
    3. `filter_by_name_relevance/2` — drops incidental secondary-ingredient hits.
    4. `reject_partial_variants/2` — drops yolk/white/powder/… unless asked for.

  Returns the filtered, reranked list of `%Ingredient{}` (possibly empty). Use
  `best_match/3` when you only want the single top result.
  """
  def search_relevant(search_term, classes \\ [], owner_id \\ nil) do
    search(search_term, classes, owner_id)
    |> rerank_by_name(search_term)
    |> filter_by_name_relevance(search_term)
    |> reject_partial_variants(search_term)
  end

  @doc """
  The single best relevance-filtered match for `search_term`, or `nil` when
  nothing clears the relevance bar. See `search_relevant/3`.
  """
  def best_match(search_term, classes \\ [], owner_id \\ nil) do
    search_relevant(search_term, classes, owner_id) |> List.first()
  end

  # Floats to top any candidate whose first word closely matches the search term,
  # preventing e.g. "Fish herring eggs" outranking "Eggs, whole, raw". Any word
  # typed counts ("dried oregano" → "Spices, oregano, dried"); the first one
  # breaks ties.
  @doc false
  def rerank_by_name(results, search_term) do
    words = search_words(search_term)
    query_first = List.first(words, "")

    Enum.sort_by(results, fn ing ->
      heads = head_words(ing.name)
      {-closest(words, heads), -closest([query_first], heads)}
    end)
  end

  # Requires at least one search word to closely match the candidate's first word,
  # filtering incidental secondary-ingredient matches.
  @doc false
  def filter_by_name_relevance(ingredients, search_term, threshold \\ 0.6) do
    words = search_words(search_term)

    Enum.filter(ingredients, fn ing ->
      closest(words, head_words(ing.name)) >= threshold
    end)
  end

  defp closest(words, heads) do
    for(w <- words, h <- heads, do: String.jaro_distance(w, h)) |> Enum.max(fn -> 0.0 end)
  end

  defp search_words(term),
    do: term |> String.downcase() |> String.split(~r/[\s,]+/) |> Enum.reject(&(&1 == ""))

  # The words that name the food: the first, and after a category word the
  # next one too. USDA files herbs, spices and cheeses as "Spices, oregano,
  # dried" / "Spices, bay leaf" / "Cheese, feta": with the first word alone,
  # "oregano" was filtered out, "dried oregano" matched "Longans, dried" and
  # "feta" matched "Feijoa" (6-B). "cheese" still finds every cheese.
  @category_prefixes ~w(spices spice cheese)

  @doc false
  def head_words(name) do
    case search_words(name) do
      [prefix, word | _] when prefix in @category_prefixes -> [prefix, word]
      [word | _] -> [word]
      [] -> [""]
    end
  end

  # Drops partial/processed forms (yolk, white, powder…) when the search term
  # doesn't ask for them, so e.g. "eggs" resolves to "Eggs, whole, raw".
  @doc false
  def reject_partial_variants(ingredients, search_term) do
    search_lower = String.downcase(search_term)

    Enum.reject(ingredients, fn ing ->
      ing_lower = String.downcase(ing.name)

      # Dried is a spice's normal form ("Spices, oregano, dried"), not a partial one.
      not String.starts_with?(ing_lower, "spices,") and
        Enum.any?(@partial_indicators, fn indicator ->
          String.contains?(ing_lower, indicator) and not String.contains?(search_lower, indicator)
        end)
    end)
  end

  @doc """
  Searches ingredient names via their translations for the given language code.
  Returns `%{id: ingredient_id, name: translated_name}` maps so the result is
  drop-in compatible with `search/1` for use in select dropdowns.
  """
  def search_in_language(search_term, language_name, owner_id \\ nil)
      when is_binary(search_term) do
    normalized = String.trim(search_term)

    base =
      from t in IngredientTranslation.live(),
        join: i in Ingredient,
        on: i.id == t.ingredient_id,
        where: t.language_name == ^language_name,
        # Keep Branded ingredients out of user-facing translated search too, for
        # consistency with search/2 (translation indexes themselves stay full).
        where: fragment("? IS DISTINCT FROM 'Branded'", i.food_class),
        order_by: [
          # 1. Accent-insensitive exact match
          desc:
            fragment(
              "CASE WHEN lower(unaccent(?)) = lower(unaccent(?)) THEN 1 ELSE 0 END",
              t.name,
              ^normalized
            ),
          # 2. The name starts with the first word searched — the food itself,
          #    not a dish that holds it ("αυγό" → the egg before "Πάστα … με
          #    αυγό", 7-C).
          desc:
            fragment(
              "CASE WHEN replace(lower(unaccent(?)), 'ς', 'σ') LIKE ? THEN 1 ELSE 0 END",
              t.name,
              ^(first_word_stem(normalized) <> "%")
            ),
          # 3. Accent-insensitive trigram word similarity
          desc: fragment("word_similarity(unaccent(?), unaccent(?))", ^normalized, t.name),
          # 3. Shorter translated names first
          asc: fragment("LENGTH(?)", t.name),
          # 4. USDA food class hierarchy: Foundation > SR Legacy > Survey > Experimental > other
          asc:
            fragment(
              """
              CASE ?
                WHEN 'Foundation'     THEN 1
                WHEN 'SR Legacy'      THEN 2
                WHEN 'Survey (FNDDS)' THEN 3
                WHEN 'Experimental'   THEN 4
                ELSE 5
              END
              """,
              i.food_class
            ),
          # 5. Stable tiebreak
          asc: t.name
        ],
        limit: @max_results,
        select: %{id: t.ingredient_id, name: t.name}

    # Every word searched, in any order, accent- and final-ς-insensitive: the
    # whole phrase used to have to appear as typed, so "αράπικα φιστίκια"
    # missed "Φιστίκια, αράπικα" (7-C).
    base =
      normalized
      |> greek_search_words()
      |> Enum.reduce(base, fn word, query ->
        # At the start of a word, so a word inside another never matches.
        from [t, _i] in query,
          where:
            fragment(
              "replace(lower(unaccent(?)), 'ς', 'σ') ~ ?",
              t.name,
              ^("(^|[^[:alnum:]])" <> Regex.escape(word))
            )
      end)

    # Visibility + second-layer category hiding. Both mirror `IngredientScope`,
    # inlined here because the ingredient is the *second* binding (`[_t, i]`) so
    # the scope helpers (which assume the first binding) don't apply. A viewer's
    # own private ingredient is never hidden by the category filter.
    secondary_ids = IngredientScope.second_layer_category_ids()

    base =
      case owner_id do
        nil ->
          from([_t, i] in base,
            where: is_nil(i.user_id),
            where: i.category_id not in ^secondary_ids
          )

        id ->
          from([_t, i] in base,
            where: is_nil(i.user_id) or i.user_id == ^id,
            where: i.category_id not in ^secondary_ids or i.user_id == ^id
          )
      end

    Repo.all(base)
  end

  @doc """
  Ingredient search for a picker that must work whichever language the person
  types in, independent of the language the app is shown in.

  The **script of the term** picks the index: a term with Greek letters searches
  the Greek translations (`search_in_language/3`), anything else searches the
  English base names (`search/3`). The results are then named in
  `display_locale`, so a Greek-UI user who types "tomato" gets the tomato rows
  under their Greek names, and an English-UI user who types "ντομάτα" gets them
  under their English names. A hit with no verified translation keeps its
  English name.

  Items keep the shape of the underlying search (anything with `.id`/`.name`).
  """
  def search_any_language(search_term, display_locale, owner_id \\ nil)
      when is_binary(search_term) do
    if Mehungry.Languages.Detection.greek?(search_term) do
      # 7-C: the everyday Greek word first (`GreekKitchenNames`), then the Greek
      # translations, the person's own foods, and — when none of those finds
      # anything — the English catalogue words the Greek word maps to.
      curated = curated_hits(search_term, display_locale)

      translated =
        search_term
        |> search_in_language("el", owner_id)
        |> name_in(display_locale, "el")

      found = unique_by_id(curated ++ translated)
      found = found ++ own_base_name_hits(search_term, owner_id, found)

      found =
        if found == [],
          do: english_fallback(search_term, display_locale, owner_id),
          else: found

      found
      |> formula_last(search_term)
      |> Enum.take(@max_results)
      |> presentable(display_locale)
    else
      search_term
      |> search([], owner_id)
      |> name_in(display_locale, "en")
      |> formula_last(search_term)
      |> presentable(display_locale)
    end
  end

  # 10-E: names start with a capital ("βρώμη" beside "Γιαούρτι στραγγιστό 2%"),
  # and foods that share a name say what tells them apart — raw rice at 370
  # kcal and cooked at 130 both read "ρύζι λευκό μακρύκοκκο".
  @doc false
  def presentable(items, locale) do
    items =
      items
      |> without_energy_less()
      |> Enum.map(&Map.update!(&1, :name, fn n -> capitalize_first(n) end))

    dup_names =
      items
      |> Enum.frequencies_by(&String.downcase(&1.name || ""))
      |> Enum.filter(fn {_n, c} -> c > 1 end)
      |> Enum.map(&elem(&1, 0))
      |> MapSet.new()

    if MapSet.size(dup_names) == 0 do
      items
    else
      english = english_names(Enum.map(items, & &1.id))

      items
      |> Enum.map(fn item ->
        if MapSet.member?(dup_names, String.downcase(item.name || "")) do
          case qualifier(english[item.id], locale) do
            nil -> item
            q -> %{item | name: "#{item.name} (#{q})"}
          end
        else
          item
        end
      end)
      # What still reads the same is offered once — the best-ranked (three
      # raw oranges were three identical lines).
      |> Enum.uniq_by(&String.downcase(&1.name || ""))
    end
  end

  # A food USDA publishes with no energy figure (some Foundation records: the
  # oils, butters, dry beans…) can't be planned with — it would count 0 kcal —
  # so it isn't offered (10-E). Checked against the USDA API: 42 of 43 such
  # foods have no energy at USDA either.
  defp without_energy_less([]), do: []

  defp without_energy_less(items) do
    ids = Enum.map(items, & &1.id)

    # USDA records only (an `fdc_id`): a person's own or an admin-made food
    # with no nutrient rows is theirs to fill in, and stays.
    usda =
      from(i in Ingredient, where: i.id in ^ids and not is_nil(i.fdc_id), select: i.id)
      |> Repo.all()
      |> MapSet.new()

    with_energy =
      from(inu in Mehungry.Food.IngredientNutrient,
        join: n in assoc(inu, :nutrient),
        where: inu.ingredient_id in ^ids and like(n.name, "Energy%") and inu.amount >= 0.0,
        distinct: true,
        select: inu.ingredient_id
      )
      |> Repo.all()
      |> MapSet.new()

    energy_less = MapSet.difference(usda, with_energy)

    Enum.reject(items, &MapSet.member?(energy_less, &1.id))
  end

  defp capitalize_first(name) when is_binary(name) do
    case String.next_grapheme(name) do
      {first, rest} -> String.upcase(first) <> rest
      nil -> name
    end
  end

  defp capitalize_first(name), do: name

  defp english_names(ids) do
    from(i in Ingredient, where: i.id in ^ids, select: {i.id, i.name})
    |> Repo.all()
    |> Map.new()
  end

  @qualifiers [
    {~r/\braw\b/i, "ωμό", "raw"},
    {~r/\b(cooked|boiled|steamed|baked|roasted|grilled|fried)\b/i, "μαγειρεμένο", "cooked"},
    {~r/\b(dried|dehydrated)\b/i, "αποξηραμένο", "dried"},
    {~r/\bcanned\b/i, "κονσέρβα", "canned"},
    {~r/\bfrozen\b/i, "κατεψυγμένο", "frozen"},
    {~r/\bjuice\b/i, "χυμός", "juice"},
    {~r/\bpeeled\b/i, "χωρίς φλούδα", "peeled"},
    {~r/\bwith skin\b/i, "με φλούδα", "with skin"}
  ]

  # The first USDA word that tells duplicates apart, in the display language.
  defp qualifier(nil, _locale), do: nil

  defp qualifier(english, locale) do
    case Enum.find(@qualifiers, fn {re, _el, _en} -> Regex.match?(re, english) end) do
      {_re, el, en} -> if locale == "el", do: el, else: en
      nil -> nil
    end
  end

  # Infant formula goes after everything else unless the search asks for it:
  # "γάλα 1,5%" listed five formulas before any milk (9-C).
  @formula_words ~w(βρεφ infant formula enfamil similac)

  @doc false
  def formula_last(items, search_term) do
    term = String.downcase(search_term)

    if Enum.any?(@formula_words, &String.contains?(term, &1)) do
      items
    else
      formula_ids = infant_formula_ids(Enum.map(items, & &1.id))
      {formula, rest} = Enum.split_with(items, &MapSet.member?(formula_ids, &1.id))
      rest ++ formula
    end
  end

  defp infant_formula_ids([]), do: MapSet.new()

  defp infant_formula_ids(ids) do
    from(i in Ingredient,
      where: i.id in ^ids and ilike(i.name, "infant formula%"),
      select: i.id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  # The curated kitchen word's foods, named by the curated Greek label in a
  # Greek UI (the name the nutritionist knows, kept on every surface — 9-C),
  # else the catalogue name.
  defp curated_hits(search_term, display_locale) do
    for %{id: id, name: name, label: label} <- Mehungry.Food.GreekKitchenNames.lookup(search_term) do
      %{id: id, name: if(display_locale == "el", do: label, else: name)}
    end
  end

  # A Greek word with no Greek match: search the English catalogue words it
  # maps to through the translations (`GreekFoodNames`, drafts included).
  defp english_fallback(search_term, display_locale, owner_id) do
    search_term
    |> greek_search_words()
    |> Mehungry.Food.GreekFoodNames.english_words()
    |> Enum.flat_map(&search(&1, [], owner_id))
    |> unique_by_id()
    |> name_in(display_locale, "en")
  end

  defp unique_by_id(results), do: Enum.uniq_by(results, & &1.id)

  # The words of a Greek search, lower-case, without accents, ς as σ.
  defp greek_search_words(term) do
    term
    |> Mehungry.Food.GreekKitchenNames.normalize()
    |> String.split(~r/[^\p{L}\d]+/u, trim: true)
  end

  defp first_word_stem(term) do
    case greek_search_words(term) do
      [word | _] -> word
      [] -> ""
    end
  end

  # A person's own ingredient named in Greek has no translation row — its Greek
  # name *is* the base name — so a Greek term also checks the base-name search,
  # keeping only that person's private rows.
  defp own_base_name_hits(_search_term, nil, _already), do: []

  defp own_base_name_hits(search_term, owner_id, already) do
    seen = MapSet.new(already, & &1.id)

    search_term
    |> search([], owner_id)
    |> Enum.filter(&(&1.user_id == owner_id and not MapSet.member?(seen, &1.id)))
  end

  # Results are already named in the language they were found in.
  defp name_in(results, display_locale, found_locale) when display_locale == found_locale,
    do: results

  defp name_in([], _display_locale, _found_locale), do: []

  # English hits shown to a Greek-UI user: overlay the verified Greek names.
  defp name_in(results, "el", _found_locale) do
    ids = Enum.map(results, & &1.id)

    names =
      from(t in IngredientTranslation.live(),
        where: t.ingredient_id in ^ids and t.language_name == "el",
        select: {t.ingredient_id, t.name}
      )
      |> Repo.all()
      |> Map.new()

    Enum.map(results, fn item ->
      case Map.get(names, item.id) do
        nil -> item
        name -> Map.put(item, :name, name)
      end
    end)
  end

  # Greek hits shown to anyone else: back to the ingredient's base (English) name.
  defp name_in(results, _display_locale, "el") do
    ids = Enum.map(results, & &1.id)

    names =
      from(i in Ingredient, where: i.id in ^ids, select: {i.id, i.name})
      |> Repo.all()
      |> Map.new()

    Enum.map(results, fn item -> Map.put(item, :name, Map.get(names, item.id, item.name)) end)
  end

  defp name_in(results, _display_locale, _found_locale), do: results

  # ═════════════════════════════════════════════════════════════════════════
  # Query builders
  # ═════════════════════════════════════════════════════════════════════════

  # Prefix search on the normalized search_name column with full ranking.
  # For multi-word terms the WHERE is broadened to include all-words-any-order
  # matches in addition to the strict phrase prefix.
  defp run_prefix_query(normalized, original_term, classes, owner_id, secondary_ids) do
    search_words = String.split(normalized, " ")
    term_variant = plural_variant(original_term)

    where_clause = build_where(normalized, search_words)

    from(i in Ingredient,
      where: not is_nil(i.search_name),
      # Exclude USDA "Branded" rows from user search. The IS DISTINCT FROM form
      # matches the partial-index predicate (ingredients_*_active_idx) so the
      # planner can use those smaller indexes; NULL food_class rows are kept.
      where: fragment("? IS DISTINCT FROM 'Branded'", i.food_class),
      where: ^where_clause,
      order_by: [
        # 1. Exact normalized match
        desc: fragment("CASE WHEN ? = ? THEN 1 ELSE 0 END", i.search_name, ^normalized),
        # 2. pg_trgm word similarity, plural-insensitive — scores the query AND
        # its singular/plural variant, taking the better. Regular word_similarity
        # anchors to whole words, so "onion" scores only 0.83 against the word
        # "onions"; without this, every processed "Onion <x>" product (word
        # "onion" = 1.0) outranks the raw "Onions, raw". See plural_variant/1.
        desc:
          fragment(
            "GREATEST(word_similarity(?, ?), word_similarity(?, ?))",
            ^original_term,
            i.name,
            ^term_variant,
            i.name
          ),
        # 3. Shorter names are less qualified and therefore more canonical
        asc: fragment("LENGTH(?)", i.search_name),
        # 4. USDA data quality preference
        asc:
          fragment(
            """
            CASE ?
              WHEN 'Foundation'     THEN 1
              WHEN 'SR Legacy'      THEN 2
              WHEN 'Survey (FNDDS)' THEN 3
              WHEN 'Experimental'   THEN 4
              ELSE 5
            END
            """,
            i.food_class
          ),
        # 5. Stable alphabetical tiebreak
        asc: i.search_name
      ],
      limit: @max_results
    )
    |> IngredientScope.exclude_secondary_categories(secondary_ids, owner_id)
    |> IngredientScope.filter_by_owner(owner_id)
    |> IngredientScope.maybe_filter_by_classes(classes)
    |> Repo.all()
  end

  # Naive singular/plural toggle of a search term, used to make the trigram
  # word-similarity ranking plural-insensitive: USDA names the canonical whole
  # food in the plural ("Onions, raw", "Eggs, whole, raw") while users often
  # type the singular, so we score both forms and keep the better. Handles the
  # dominant trailing-s case only; irregular plurals (tomato→tomatoes) are left
  # to the canonical-form boost planned as the next step.
  defp plural_variant(term) do
    t = term |> to_string() |> String.trim() |> String.downcase()

    cond do
      String.length(t) <= 1 -> t
      String.ends_with?(t, "s") -> String.trim_trailing(t, "s")
      true -> t <> "s"
    end
  end

  # Single-word: plain prefix match.
  defp build_where(normalized, [_single_word]) do
    dynamic([i], ilike(i.search_name, ^"#{normalized}%"))
  end

  # Multi-word: phrase prefix OR all individual words present (any order).
  # The phrase prefix catches "olive oil sal..." while the all-words branch
  # catches "oil, olive" when the user types "olive oil".
  defp build_where(normalized, words) do
    phrase_prefix = dynamic([i], ilike(i.search_name, ^"#{normalized}%"))

    all_words =
      Enum.reduce(words, dynamic(true), fn word, acc ->
        dynamic([i], ^acc and ilike(i.search_name, ^"%#{word}%"))
      end)

    dynamic([i], ^phrase_prefix or ^all_words)
  end

  # Trigram word-similarity fallback.
  # Uses the GIN trigram index on `name` (created by ingredient_gin_trgm migration)
  # to efficiently find approximate matches when the prefix search comes up short.
  defp run_fuzzy_query(normalized, exclude_ids, limit, classes, owner_id, secondary_ids) do
    term_variant = plural_variant(normalized)

    base =
      from i in Ingredient,
        where: not is_nil(i.search_name),
        # Exclude Branded rows; matches the partial GIN trgm index predicate.
        where: fragment("? IS DISTINCT FROM 'Branded'", i.food_class),
        where:
          fragment(
            "word_similarity(?, ?) > ?",
            ^normalized,
            i.name,
            ^@fuzzy_threshold
          ),
        order_by: [
          # Plural-insensitive ranking, mirroring run_prefix_query (see
          # plural_variant/1). The WHERE threshold stays on the raw term so this
          # only reorders the matched set, never changes which rows match.
          desc:
            fragment(
              "GREATEST(word_similarity(?, ?), word_similarity(?, ?))",
              ^normalized,
              i.name,
              ^term_variant,
              i.name
            ),
          asc: fragment("LENGTH(?)", i.search_name),
          asc:
            fragment(
              """
              CASE ?
                WHEN 'Foundation'     THEN 1
                WHEN 'SR Legacy'      THEN 2
                WHEN 'Survey (FNDDS)' THEN 3
                WHEN 'Experimental'   THEN 4
                ELSE 5
              END
              """,
              i.food_class
            )
        ],
        limit: ^limit

    # Exclude IDs already returned by the prefix search.
    base =
      if exclude_ids == [] do
        base
      else
        from i in base, where: i.id not in ^exclude_ids
      end

    base
    |> IngredientScope.exclude_secondary_categories(secondary_ids, owner_id)
    |> IngredientScope.filter_by_owner(owner_id)
    |> IngredientScope.maybe_filter_by_classes(classes)
    |> Repo.all()
  end
end
