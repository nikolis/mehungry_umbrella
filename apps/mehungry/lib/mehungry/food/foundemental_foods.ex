defmodule Mehungry.Food.FoundementalFoods do
  @moduledoc """
  Curation layer mapping USDA-backed ingredients onto a registry of
  fundamental food species (`FoundementalFoodSpecies`) via `FoundementalFood`
  join rows. Backs the admin USDA Schema view: an ingredient assigned to a
  species drops out of the "to classify" lists and reappears grouped under its
  species.
  """

  import Ecto.Query, warn: false

  alias Mehungry.Repo

  alias Mehungry.Food.{
    FoundementalFood,
    FoundementalFoodSpecies,
    FoundementalFoodSpeciesTranslation,
    Ingredient,
    SpeciesIcons,
    SpeciesSearch
  }

  # ── Species ────────────────────────────────────────────────────────────────

  @doc "All species ordered by name (then variety). Admin scope — includes private."
  def list_species do
    Repo.all(from s in FoundementalFoodSpecies, order_by: [asc: s.name, asc: s.variety])
  end

  @doc """
  Public scope — only species not marked `private`, `:translations` preloaded
  (the mobile API localizes each row's name). The mobile API's species list
  reads this (the admin USDA Schema view reads `list_species/0`, which includes
  private rows so they stay curatable).
  """
  def list_public_species do
    Repo.all(
      from s in FoundementalFoodSpecies,
        where: s.private == false,
        order_by: [asc: s.name, asc: s.variety],
        preload: :translations
    )
  end

  # Composable "public browse" scope: drop species an admin has marked private.
  # Applied to every consumer-facing read (feed, search, filter, directory) so a
  # private species is invisible outside the admin curation view.
  defp public_only(query), do: from(s in query, where: s.private == false)

  @doc """
  All **public** species with `:translations` preloaded, name-ordered — the
  lightweight feed for the crawlable `/foods` A–Z directory (every food linked so
  link equity reaches the ~140 detail pages the paginated feed never renders on
  first paint). Private species are excluded so they aren't linked or crawlable.
  """
  def list_species_for_directory do
    Repo.all(
      from(s in FoundementalFoodSpecies,
        where: s.private == false,
        order_by: [asc: s.name],
        preload: :translations
      )
    )
  end

  @doc """
  Search species by a free-text term matching `name`, `scientific_name`, or
  `alternative_name` (case-insensitive substring), capped at `limit` (default 20).
  Backs the article-reference species picker. A blank term returns `[]`.
  """
  def search_species(term, limit \\ 20)
  def search_species(term, _limit) when term in [nil, ""], do: []

  def search_species(term, limit) do
    Repo.all(search_species_query(term, limit))
  end

  @doc """
  Public variant of `search_species/2` — excludes species marked `private`.
  Backs the mobile API's species search (the admin article-reference picker uses
  `search_species/2`, which still sees private rows).
  """
  def search_public_species(term, limit \\ 20)
  def search_public_species(term, _limit) when term in [nil, ""], do: []

  def search_public_species(term, limit) do
    public_only(search_species_query(term, limit))
    |> Repo.all()
    |> Repo.preload(:translations)
  end

  @doc """
  `search_public_species/1` for a reader in `language`: species whose **translated**
  name matches come first (the same `SpeciesSearch.search_in_language/2` match the
  web `/foods` search uses, so "μελιτζάνα" finds Eggplant), followed by the
  English-name / scientific-name matches. De-duplicated, `:translations` preloaded.
  English (or no language) is plain `search_public_species/1`.
  """
  def search_public_species_in_language(term, language) when language in [nil, "en"],
    do: search_public_species(term)

  def search_public_species_in_language(term, _language) when term in [nil, ""], do: []

  def search_public_species_in_language(term, language) do
    ids = term |> SpeciesSearch.search_in_language(language) |> Enum.map(& &1.id)
    by_id = species_by_ids(ids)

    translated =
      ids
      |> Enum.uniq()
      |> Enum.flat_map(&List.wrap(Map.get(by_id, &1)))
      |> Repo.preload(:translations)

    Enum.uniq_by(translated ++ search_public_species(term), & &1.id)
  end

  defp search_species_query(term, limit) do
    like = "%#{String.trim(term)}%"

    from s in FoundementalFoodSpecies,
      where:
        ilike(s.name, ^like) or ilike(s.scientific_name, ^like) or
          ilike(s.alternative_name, ^like),
      order_by: [asc: s.name, asc: s.variety],
      limit: ^limit
  end

  @doc """
  Fetch a **public** species by its URL slug (hyphens → spaces), matching on
  `name` first and falling back to a translated name. Preloads its curated foods
  (with ingredient) and its translations. Returns `nil` when nothing matches —
  including when the match is a `private` species, so its detail page (and the
  mobile API `show`) 404 rather than leak. Mirrors
  `Mehungry.Food.Ingredients.get_ingredient_by_slug/1`.
  """
  def get_species_by_slug(slug) do
    case find_public_species_by_slug(slug) do
      nil ->
        nil

      species ->
        Repo.preload(species, [
          [foundemental_foods: :ingredient],
          :translations
        ])
    end
  end

  # Resolve a slug to a public species. Fast path: the historical decode (hyphens
  # → spaces) with an exact case-insensitive `name` match, then a translated-name
  # match. Slow path (only on a fast-path miss): a punctuation/whitespace-
  # insensitive match, so slugs for names carrying a comma, a trailing space, or a
  # doubled space — which the lossy `name |> replace(" ", "-")` encoder could never
  # round-trip (e.g. "Bear, black" surfaced as the dead "/foods/Bear-black-") —
  # still resolve instead of 404ing.
  defp find_public_species_by_slug(slug) do
    name = String.replace(slug, "-", " ")

    exact =
      Repo.one(
        from(s in FoundementalFoodSpecies,
          where: fragment("lower(?) = lower(?)", s.name, ^name) and s.private == false,
          order_by: [asc: s.variety],
          limit: 1
        )
      ) || get_species_by_translation_name(name)

    exact || get_public_species_by_normalized_slug(slug)
  end

  # Compare the slug against every public species on a punctuation-insensitive key
  # (lowercased, all non-alphanumerics stripped) — the convergent form every slug
  # variant of a given name collapses to. Scans the whole (small, ~150-row) table,
  # but only on a fast-path miss, i.e. the rare malformed slug. A `name` match wins
  # over a translation match; earliest `variety` breaks ties, mirroring the fast
  # path.
  defp get_public_species_by_normalized_slug(slug) do
    target = normalize_slug(slug)

    if target == "" do
      nil
    else
      by_name =
        Repo.all(
          from(s in FoundementalFoodSpecies,
            where: s.private == false,
            order_by: [asc: s.variety],
            select: {s.id, s.name}
          )
        )
        |> find_species_id_matching(target)

      id = by_name || translation_species_id_matching(target)
      id && Repo.get(FoundementalFoodSpecies, id)
    end
  end

  defp translation_species_id_matching(target) do
    Repo.all(
      from(t in FoundementalFoodSpeciesTranslation,
        join: s in FoundementalFoodSpecies,
        on: s.id == t.foundemental_species_id,
        where: s.private == false,
        select: {t.foundemental_species_id, t.name}
      )
    )
    |> find_species_id_matching(target)
  end

  defp find_species_id_matching(rows, target) do
    Enum.find_value(rows, fn {id, name} ->
      if normalize_slug(name) == target, do: id
    end)
  end

  @doc """
  The URL slug for a species label — Unicode letters and digits kept as-is, every
  run of other characters (punctuation, whitespace) collapsed to a single hyphen,
  leading/trailing hyphens trimmed. Shared by `/foods`, the A–Z directory, the
  species detail canonical/hreflang, and the sitemap so every surface emits the
  same clean slug, and built so `get_species_by_slug/1` can always decode it.
  """
  def species_slug(name) when is_binary(name) do
    name
    |> String.replace(~r/[^\p{L}\p{N}]+/u, "-")
    |> String.trim("-")
  end

  def species_slug(_), do: ""

  # The punctuation-insensitive key both a stored name and an incoming slug reduce
  # to for tolerant matching: downcased, every non-alphanumeric removed.
  defp normalize_slug(str) do
    (str || "")
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}]+/u, "")
  end

  defp get_species_by_translation_name(name) do
    Repo.one(
      from(t in FoundementalFoodSpeciesTranslation,
        join: s in FoundementalFoodSpecies,
        on: s.id == t.foundemental_species_id,
        where: fragment("lower(?) = lower(?)", t.name, ^name) and s.private == false,
        select: s,
        limit: 1
      )
    )
  end

  @doc "The translated names for `(language, species)` — mirror of `find_ingredient_translation/2`."
  def find_species_translation(language_name, species_id) do
    Repo.all(
      from(t in FoundementalFoodSpeciesTranslation,
        where: t.language_name == ^language_name and t.foundemental_species_id == ^species_id,
        # Deterministic: the first name is the one the /foods page derives its
        # canonical slug from, and the sitemap (`species_translation_names/2`)
        # must pick the same one.
        order_by: [asc: t.id],
        select: t.name
      )
    )
  end

  @doc """
  Batched `find_species_translation/2`: `%{species_id => first_name}` for every
  species in `species_ids` that has a `language_name` translation. "First" uses
  the same ordering as `find_species_translation/2`, so a caller building URLs
  in bulk (the sitemap) gets the same per-locale slug the page canonicalizes to.
  """
  def species_translation_names(_language_name, []), do: %{}

  def species_translation_names(language_name, species_ids) when is_list(species_ids) do
    from(t in FoundementalFoodSpeciesTranslation,
      where: t.language_name == ^language_name and t.foundemental_species_id in ^species_ids,
      order_by: [asc: t.id],
      select: {t.foundemental_species_id, t.name}
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn {id, name}, acc -> Map.put_new(acc, id, name) end)
  end

  @doc """
  A cursor page (20) of **public** species, oldest first, ordered like the
  ingredient browse. Backs the `/foods` English feed.
  """
  def list_species_paginated(cursor_after \\ nil) do
    from(s in FoundementalFoodSpecies)
    |> public_only()
    |> paginate_species(cursor_after)
  end

  @doc "A cursor page (20) of only the **public** species that have a translation in `language_name`."
  def list_species_paginated_translated(language_name, cursor_after \\ nil) do
    translated_ids =
      from(t in FoundementalFoodSpeciesTranslation,
        where: t.language_name == ^language_name,
        select: t.foundemental_species_id
      )

    from(s in FoundementalFoodSpecies, where: s.id in subquery(translated_ids))
    |> public_only()
    |> paginate_species(cursor_after)
  end

  @doc """
  Species matching the faceted filters on `/foods`. Each facet is applied as an
  AND constraint; within a facet the ids are OR-ed (a species need only carry one).
  `opts`:

    * `:condition_species_ids` — species ids a condition implicates **via nutrients**
      (high in an encouraged nutrient). A species matches if its id is in this set.
    * `:query` — accent-insensitive substring on `name`/`alternative_name`.

  Empty/omitted facets are skipped. Returns species with `:translations` preloaded,
  name-ordered, capped at `:limit` (default 200).
  """
  def filter_species(opts \\ []) do
    condition_species_ids = Keyword.get(opts, :condition_species_ids, [])
    query_str = Keyword.get(opts, :query, "")
    limit = Keyword.get(opts, :limit, 200)

    from(s in FoundementalFoodSpecies, order_by: [asc: s.name, asc: s.variety], limit: ^limit)
    |> public_only()
    |> filter_species_by_condition(condition_species_ids)
    |> filter_species_by_name(query_str)
    |> Repo.all()
    |> Repo.preload([:translations])
  end

  # The condition facet: a species matches if its id is in the nutrient-derived set.
  # Empty → no constraint. (The former compound-derived branch was retired with the
  # species↔compound graph — condition→food now resolves purely through nutrients.)
  defp filter_species_by_condition(query, []), do: query

  defp filter_species_by_condition(query, species_ids) do
    from(s in query, where: s.id in ^species_ids)
  end

  defp filter_species_by_name(query, term) when is_binary(term) and term != "" do
    like = "%#{String.trim(term)}%"

    from(s in query,
      where:
        fragment("unaccent(?) ILIKE unaccent(?)", s.name, ^like) or
          fragment("unaccent(?) ILIKE unaccent(?)", s.alternative_name, ^like)
    )
  end

  defp filter_species_by_name(query, _term), do: query

  defp paginate_species(query, cursor_after) do
    paginate_opts =
      [cursor_fields: [{:inserted_at, :asc}, {:id, :asc}], limit: 20] ++
        if cursor_after, do: [after: cursor_after], else: []

    %{entries: entries, metadata: metadata} = Repo.paginate(query, paginate_opts)

    {Repo.preload(entries, [:translations]), metadata.after}
  end

  @doc "Species with their curated `foundemental_foods` preloaded, name-ordered."
  def list_species_with_foods do
    Repo.all(
      from s in FoundementalFoodSpecies,
        order_by: [asc: s.name, asc: s.variety],
        preload: [foundemental_foods: ^from(f in FoundementalFood, order_by: [asc: f.usda_name])]
    )
  end

  @doc """
  The curation gap behind "almond shows almond-milk calories": public species
  that have foods curated but **no plain one**, so their page leads with a
  processed or cooked entry. Returns `[%{species:, default:, form:}]`, name-ordered —
  `default` is the ingredient the page shows (`SpeciesNutritionSummary.default_ingredient/1`),
  `form` its `:processed | :cooked`. Fix by curating the plain USDA food onto the
  species. Some entries are legitimate (capers only come canned).
  """
  def species_without_plain_default do
    alias Mehungry.Food.SpeciesNutritionSummary

    from(s in FoundementalFoodSpecies,
      where: s.private == false,
      order_by: [asc: s.name, asc: s.variety],
      preload: [foundemental_foods: :ingredient]
    )
    |> Repo.all()
    |> Enum.flat_map(fn species ->
      default =
        species
        |> SpeciesNutritionSummary.species_ingredients()
        |> SpeciesNutritionSummary.default_ingredient()

      case SpeciesNutritionSummary.ingredient_form(default) do
        :plain -> []
        form -> [%{species: species, default: default, form: form}]
      end
    end)
  end

  def get_species!(id), do: Repo.get!(FoundementalFoodSpecies, id)

  @doc "Fetch a species by id, or `nil` when absent (non-raising `get_species!/1`)."
  def get_species(id), do: Repo.get(FoundementalFoodSpecies, id)

  @doc """
  Fetch species for a list of ids in a single query, returned as an
  `%{id => species}` map (unordered). Lets callers resolve a batch of search hits
  without an N+1 of `get_species!/1`.
  """
  def species_by_ids(ids) when is_list(ids) do
    from(s in FoundementalFoodSpecies, where: s.id in ^ids)
    |> Repo.all()
    |> Map.new(&{&1.id, &1})
  end

  @doc """
  Fetches a species by id with its ingredients preloaded. Mirrors the preload
  `get_species_by_slug/1` uses, so callers holding only an id can reach the
  species' curated ingredients (e.g. for nutrition + sample-recipe lookups).
  """
  def get_species_with_ingredients!(id) do
    FoundementalFoodSpecies
    |> Repo.get!(id)
    |> Repo.preload(foundemental_foods: :ingredient)
  end

  def change_species(%FoundementalFoodSpecies{} = species, attrs \\ %{}) do
    FoundementalFoodSpecies.changeset(species, attrs)
  end

  def create_species(attrs) do
    %FoundementalFoodSpecies{}
    |> FoundementalFoodSpecies.changeset(attrs)
    |> Repo.insert()
  end

  def update_species(%FoundementalFoodSpecies{} = species, attrs) do
    species
    |> FoundementalFoodSpecies.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Batch-resolves the species curated onto each of `ingredient_ids`, as a sparse
  `%{ingredient_id => %FoundementalFoodSpecies{}}` map (only the ids that map to a
  species appear — `ingredient_id` is unique in the join, so one species each).
  """
  def species_by_ingredient_ids(ingredient_ids) when is_list(ingredient_ids) do
    from(f in FoundementalFood,
      join: s in assoc(f, :species),
      where: f.ingredient_id in ^ingredient_ids,
      select: {f.ingredient_id, s}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  An emoji for each of `ingredient_ids`, as `%{ingredient_id => emoji}` (every id
  present). Locale-independent: the emoji is derived from the **English base
  name**, with a curator's species `icon` override winning when the ingredient is
  curated onto a species. At most two queries regardless of input size — the
  species join, then the base names of the ingredients not covered by a species.
  See `Mehungry.Food.SpeciesIcons`.
  """
  def ingredient_icons(ingredient_ids) when is_list(ingredient_ids) do
    ids = Enum.uniq(ingredient_ids)
    species_map = species_by_ingredient_ids(ids)

    name_map =
      ids
      |> Enum.reject(&Map.has_key?(species_map, &1))
      |> ingredient_base_names()

    Map.new(ids, fn id ->
      icon =
        case Map.get(species_map, id) do
          nil -> SpeciesIcons.default_icon(%{name: Map.get(name_map, id)})
          species -> SpeciesIcons.icon_for(species)
        end

      {id, icon}
    end)
  end

  defp ingredient_base_names([]), do: %{}

  defp ingredient_base_names(ingredient_ids) do
    from(i in Ingredient, where: i.id in ^ingredient_ids, select: {i.id, i.name})
    |> Repo.all()
    |> Map.new()
  end

  # ── Foundemental foods (join rows) ───────────────────────────────────────────

  def create_foundemental_food(attrs) do
    %FoundementalFood{}
    |> FoundementalFood.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Assigns an ingredient to a species, snapshotting `usda_name`. Idempotent-ish:
  the unique index on `ingredient_id` prevents duplicate assignment.
  """
  def assign_ingredient(species_id, ingredient_id, usda_name) do
    create_foundemental_food(%{
      foundemental_species_id: species_id,
      ingredient_id: ingredient_id,
      usda_name: usda_name
    })
  end

  @doc """
  Assigns many ingredients to one species in one call. Loops the single-row
  `assign_ingredient/3` (not `insert_all`) so the per-ingredient
  `unique_constraint(:ingredient_id)` is honoured and `timestamps()` auto-fill.
  Partial success is intended: an ingredient already curated onto some species is
  counted as **skipped**, never fatal. `pairs` is a list of
  `%{ingredient_id, usda_name}`. Returns `{:ok, %{assigned: n, skipped: m}}`.
  """
  def assign_ingredients(species_id, pairs) do
    {assigned, skipped} =
      Enum.reduce(pairs, {0, 0}, fn %{ingredient_id: ingredient_id, usda_name: usda_name},
                                    {ok, skip} ->
        case assign_ingredient(species_id, ingredient_id, usda_name) do
          {:ok, _} -> {ok + 1, skip}
          {:error, _} -> {ok, skip + 1}
        end
      end)

    {:ok, %{assigned: assigned, skipped: skipped}}
  end

  @doc """
  Re-points already-curated ingredients onto a different species — the fix for a
  mis-assignment. Only the existing join rows' `foundemental_species_id` changes
  (the `usda_name` snapshot and the one-species-per-ingredient invariant are
  preserved), so an ingredient that isn't curated is simply not matched. Returns
  `{:ok, %{moved: n}}`.
  """
  def move_ingredients(target_species_id, ingredient_ids) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    {moved, _} =
      FoundementalFood
      |> where([f], f.ingredient_id in ^ingredient_ids)
      |> Repo.update_all(set: [foundemental_species_id: target_species_id, updated_at: now])

    {:ok, %{moved: moved}}
  end

  @doc "The ingredient ids curated onto a species (its `foundemental_foods`)."
  def list_ingredient_ids_for_species(species_ids) when is_list(species_ids) do
    FoundementalFood
    |> where([f], f.foundemental_species_id in ^species_ids)
    |> select([f], f.ingredient_id)
    |> Repo.all()
  end

  def list_ingredient_ids_for_species(species_id) do
    FoundementalFood
    |> where([f], f.foundemental_species_id == ^species_id)
    |> select([f], f.ingredient_id)
    |> Repo.all()
  end

  @doc "The species id an ingredient is curated onto, or `nil`."
  def species_id_for_ingredient(ingredient_id) do
    Repo.one(
      from(f in FoundementalFood,
        where: f.ingredient_id == ^ingredient_id,
        select: f.foundemental_species_id
      )
    )
  end

  @doc """
  All curated ingredients with their species, ordered by species then ingredient —
  for admin selectors that record species-rollup data (e.g. compound measurements).
  Returns `[%{ingredient_id, ingredient_name, species_id, species_name}]`.
  """
  def list_curated_ingredients do
    Repo.all(
      from(f in FoundementalFood,
        join: i in assoc(f, :ingredient),
        join: s in assoc(f, :species),
        order_by: [asc: s.name, asc: i.name],
        select: %{
          ingredient_id: f.ingredient_id,
          ingredient_name: i.name,
          species_id: f.foundemental_species_id,
          species_name: s.name
        }
      )
    )
  end

  @doc "MapSet of ingredient ids already curated onto some species."
  def assigned_ingredient_ids do
    FoundementalFood
    |> select([f], f.ingredient_id)
    |> Repo.all()
    |> MapSet.new()
  end
end
