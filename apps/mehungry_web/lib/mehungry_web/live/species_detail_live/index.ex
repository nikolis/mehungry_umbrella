defmodule MehungryWeb.SpeciesDetailLive.Index do
  use MehungryWeb, :live_view
  use MehungryWeb.Presence, :user_tracking

  alias Mehungry.FactMining
  alias Mehungry.Food
  alias Mehungry.Food.SpeciesNutritionSummary
  alias Mehungry.Literature.ResearchType
  alias Phoenix.LiveView.AsyncResult

  @base_url "https://www.m3hungry.com"

  # ═══════════════════════════════════════════════════════════════════════════
  # Update (mount / events)
  # ═══════════════════════════════════════════════════════════════════════════

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    maybe_track_user(%{}, socket)

    case Food.get_species_by_slug(slug) do
      nil ->
        # A missing food must be a real 404, never a 302 to /foods — redirecting a
        # dead URL to the catalog is a soft-404 that wastes crawl budget and can
        # suppress the whole /foods/:slug pattern in search. Raising
        # Ecto.NoResultsError renders the 404 on the disconnected (crawler) render
        # via Plug.Exception.
        raise Ecto.NoResultsError, queryable: Mehungry.Food.FoundementalFoodSpecies

      species ->
        language = socket.assigns[:current_language] || "en"

        el_name =
          case Food.find_species_translation("el", species.id) do
            [greek_name | _] -> greek_name
            _ -> nil
          end

        display_name = if language == "el" and el_name, do: el_name, else: species.name

        # One canonical slug per locale, derived from the species (not from the
        # slug the request happened to use), so every variant — /foods/Beef,
        # /en/foods/Beef, /el/foods/Beef, /el/foods/Βοδινό-κρέας — consolidates
        # onto a single URL per language and the hreflang pair is reciprocal.
        # Fixes the Greek duplicate-canonical fold (Κάρδαμο → Cress). `head`
        # reads :canonical_path + :hreflang_paths off the dead-render conn.
        en_slug = species_slug(species)
        el_slug = if el_name, do: species_slug(%{name: el_name}), else: en_slug
        cur_slug = if language == "el", do: el_slug, else: en_slug
        hreflang_paths = %{"en" => "/foods/" <> en_slug, "el" => "/foods/" <> el_slug}

        ingredients = SpeciesNutritionSummary.species_ingredients(species)
        selected = SpeciesNutritionSummary.default_ingredient(ingredients)

        socket =
          socket
          |> assign(:species, species)
          |> assign(:display_name, display_name)
          |> assign(:ingredients, ingredients)
          |> assign_ingredient_view(selected && selected.id)
          |> load_species_sidecars(species)

        # Title + description lead with the query intent the GSC data shows
        # (calories / protein / fat "per 100g") and the description carries the
        # real macro numbers — numbers in the snippet lift CTR on nutrient queries.
        #
        # The numbers are the default food's, so they are published under a name
        # that says what that food is: the species name for a plain food, the
        # species name + its form ("almond (milk)") when the species has no plain
        # food curated — never almond milk's kcal as "almond".
        headline_name = SpeciesNutritionSummary.headline_name(display_name, selected)
        page_title = seo_title(headline_name, socket.assigns.top_nutrients)
        page_description = seo_description(headline_name, socket.assigns.top_nutrients)

        socket =
          socket
          |> assign(:page_title, page_title)
          |> assign(:page_description, page_description)
          |> assign(:canonical_path, "/foods/" <> cur_slug)
          |> assign(:hreflang_paths, hreflang_paths)

        # JSON-LD for the dead render (crawler-visible). The nutrition node reflects
        # the default-selected ingredient's tree — the one rendered on first paint;
        # switching ingredients happens over the socket, after the head is sent.
        {:ok,
         assign(
           socket,
           :structured_data,
           build_structured_data(
             species,
             display_name,
             language,
             cur_slug,
             page_title,
             page_description
           )
         )}
    end
  end

  # The kcal number leads the title — the GSC queries are "<food> calories 100g",
  # so the answer in the blue link is what earns the click. Localized (EL pages
  # used to carry an English title). Falls back to the generic title when the
  # selected food has no kcal value, never asserting a number we don't have.
  defp seo_title(name, top_nutrients) do
    case macro_amount(top_nutrients, "Calories") do
      nil ->
        gettext("%{name} Calories & Nutrition Facts (per 100g)", name: name)

      kcal ->
        gettext("%{name} Calories per 100g (%{kcal} kcal) & Macros",
          name: name,
          kcal: format_macro(kcal)
        )
    end
  end

  @doc """
  The answer-first sentence under the H1 — "Per 100 g, Carrots, raw has 41 kcal,
  0.9 g protein, 9.6 g carbs and 0.2 g fat (USDA FoodData Central)." Rendered in
  the dead render so the crawler sees the answer before the variant picker.
  `nil` when the selected food has no macros (zero/absent ones are dropped, as in
  the meta description).
  """
  def answer_sentence(nil, _top_nutrients), do: nil

  def answer_sentence(ingredient, top_nutrients) do
    parts =
      [
        {"Calories", &gettext("%{n} kcal", n: &1)},
        {"Protein", &gettext("%{n} g protein", n: &1)},
        {"Carbs", &gettext("%{n} g carbs", n: &1)},
        {"Fat", &gettext("%{n} g fat", n: &1)}
      ]
      |> Enum.flat_map(fn {label, fmt} ->
        case macro_amount(top_nutrients, label) do
          nil -> []
          amount -> [fmt.(format_macro(amount))]
        end
      end)

    case parts do
      [] ->
        nil

      _ ->
        gettext("Per 100 g, %{food} has %{facts} (USDA FoodData Central).",
          food: ingredient.name,
          facts: join_with_and(parts)
        )
    end
  end

  @doc """
  The honesty note under the answer sentence when the species has no plain food
  curated (only a juice / canned / cooked entry): says which food the figures on
  screen belong to. `ingredients` is the picker list, default first — a plain
  food always ranks first, so a non-plain head means there is none. `nil`
  otherwise.
  """
  def default_form_note([default | _], %{name: name}) do
    case SpeciesNutritionSummary.ingredient_form(default) do
      :plain ->
        nil

      _ ->
        gettext(
          "These figures are for %{food}. We don't have the plain, uncooked food in our data yet.",
          food: name
        )
    end
  end

  def default_form_note(_ingredients, _selected), do: nil

  defp join_with_and([one]), do: one

  defp join_with_and(parts) do
    {init, [last]} = Enum.split(parts, -1)
    Enum.join(init, ", ") <> " " <> gettext("and") <> " " <> last
  end

  defp macro_amount(top_nutrients, label) do
    Enum.find_value(top_nutrients, fn
      %{label: ^label, amount: amount} when is_number(amount) and amount > 0 -> amount
      _ -> nil
    end)
  end

  # One-line meta description carrying the selected ingredient's real per-100g
  # macros ("Beef per 100 g: 291 kcal, 24 g protein, 19 g fat. …"). Zero/absent
  # macros are dropped so we never assert a fabricated number.
  defp seo_description(name, top_nutrients) do
    by_label = Map.new(top_nutrients, &{&1.label, &1.amount})

    parts =
      [
        {"Calories", &gettext("%{n} kcal", n: &1)},
        {"Protein", &gettext("%{n} g protein", n: &1)},
        {"Carbs", &gettext("%{n} g carbs", n: &1)},
        {"Fat", &gettext("%{n} g fat", n: &1)}
      ]
      |> Enum.flat_map(fn {label, fmt} ->
        case Map.get(by_label, label) do
          amount when is_number(amount) and amount > 0 -> [fmt.(format_macro(amount))]
          _ -> []
        end
      end)

    case parts do
      [] ->
        gettext(
          "%{name}: full USDA nutrition facts per 100 g — calories, protein, carbs, fat, vitamins, minerals and the research behind it, on M3Hungry.",
          name: name
        )

      _ ->
        gettext(
          "%{name} per 100 g: %{macros}. Full USDA nutrition facts — vitamins, minerals and research on M3Hungry.",
          name: name,
          macros: Enum.join(parts, ", ")
        )
    end
  end

  # Compounds are secondary to the (synchronous) nutrition facts, so the live
  # client loads them asynchronously for a fast paint. On the disconnected
  # ("dead") render Googlebot indexes — it never opens the LiveView WebSocket —
  # that async assign would stay in its loading state and render as skeletons,
  # hiding the "Compounds" section the page title advertises. So on the dead
  # render we load it synchronously and hand the template a resolved
  # `AsyncResult`.
  defp load_species_sidecars(socket, species) do
    language = socket.assigns[:current_language] || "en"
    ingredient_ids = Enum.map(socket.assigns.ingredients, & &1.id)

    # Enrichment facts (origin / producers / description) are a tiny read and must be in
    # the dead render crawlers index, so they're assigned synchronously on both renders
    # (unlike the heavier compounds/recipes, which go async when connected).
    socket = assign(socket, :facts, Food.promoted_species_facts_for_species(species.id, language))

    # `@research` is now the *curated* set — the on-subject verified top 10, not the
    # full (potentially thousands-strong) fact list. That is the SEO-visible payload
    # and the first paint; the rest is reached via the search box (search_research).
    # The verdict tally reads a cheap grouped count, so it still reports the true
    # totals. Search state starts empty.
    name_term = FactMining.species_name_term(species)

    socket =
      socket
      |> assign(:research_counts, FactMining.research_counts_for_species(species.id))
      |> assign(:recipes_count, Food.count_recipes_for_ingredients(ingredient_ids))
      |> assign(:research_query, "")
      |> assign(:research_results, [])

    if connected?(socket) do
      assign_async(socket, [:research, :recipes], fn ->
        {:ok,
         %{
           research: FactMining.curated_facts_for_species(species.id, name_term: name_term),
           recipes: Food.list_sample_recipes_for_ingredients(ingredient_ids)
         }}
      end)
    else
      socket
      |> assign(
        :research,
        AsyncResult.ok(FactMining.curated_facts_for_species(species.id, name_term: name_term))
      )
      |> assign(
        :recipes,
        AsyncResult.ok(Food.list_sample_recipes_for_ingredients(ingredient_ids))
      )
    end
  end

  # ── Enrichment facts (Origins & cultivation section) ─────────────────────────
  # `@facts` is a fact_key => SpeciesFact map from `promoted_species_facts_for_species/2`.

  @doc "The text of a single-value fact (origin_region / description / wikipedia_url), else nil."
  def fact_text(facts, key) do
    case facts[key] do
      %{value_text: text} when is_binary(text) and text != "" -> text
      _ -> nil
    end
  end

  @doc "Ranked producing-country names from the top_producers fact (names only — tonnage isn't shown)."
  def producer_countries(facts) do
    case facts["top_producers"] do
      %{value_json: %{"producers" => producers}} when is_list(producers) ->
        producers |> Enum.map(& &1["country"]) |> Enum.reject(&(&1 in [nil, ""]))

      _ ->
        []
    end
  end

  @doc "The source year of the top_producers fact, for the FAOSTAT credit line."
  def producers_year(facts) do
    case facts["top_producers"] do
      %{value_json: %{"producers" => [%{"year" => year} | _]}} -> year
      _ -> nil
    end
  end

  @doc "Whether any enrichment fact is present, to decide whether to render the section."
  def enrichment?(facts) do
    not is_nil(fact_text(facts, "origin_region")) or
      not is_nil(fact_text(facts, "description")) or
      not is_nil(fact_text(facts, "wikipedia_url")) or
      producer_countries(facts) != []
  end

  @impl true
  def handle_event("select_ingredient", %{"id" => id}, socket) do
    {:noreply, assign_ingredient_view(socket, parse_id(id))}
  end

  # Fuzzy search over the full fact set — the on-demand path for everything the
  # curated top-10 omits (contradicted + unverified + off-subject findings). A
  # blank query falls back to the curated set (empty results list).
  def handle_event("search_research", %{"q" => q}, socket) do
    results = FactMining.search_facts_for_species(socket.assigns.species.id, q)
    {:noreply, assign(socket, research_query: q, research_results: results)}
  end

  # The ingredient `{id, name}` options + the selected ingredient's nutrient view.
  defp assign_ingredient_view(socket, nil) do
    socket
    |> assign(:selected_ingredient, nil)
    |> assign(:top_nutrients, [])
    |> assign(:nutrient_tree, %{})
    |> assign(:composition_summary, nil)
    |> assign(:micronutrient_summary, nil)
  end

  defp assign_ingredient_view(socket, ingredient_id) do
    ingredient = Food.get_ingredient_details!(ingredient_id)

    # Same string-keyed, hierarchical per-100g tree recipes persist and the
    # calendar "Nutrition Facts" accordion consumes (gram_weight 100 => factor
    # 1.0), so this breakdown renders identically — fat/carb/vitamin/mineral
    # groups foldable — for whichever connected ingredient the dropdown selects.
    nutrient_tree = Mehungry.Food.NutrientCalculation.ingredient_nutrient_tree(ingredient, 100)

    micro_name = socket.assigns[:display_name] || ingredient.name

    socket
    |> assign(:selected_ingredient, ingredient)
    |> assign(
      :top_nutrients,
      SpeciesNutritionSummary.top_nutrients(ingredient.ingredient_nutrients)
    )
    |> assign(
      :composition_summary,
      MehungryWeb.SpeciesNutritionText.composition_summary(ingredient.name, nutrient_tree)
    )
    |> assign(:nutrient_tree, nutrient_tree)
    |> assign(
      :micronutrient_summary,
      MehungryWeb.SpeciesNutritionText.micronutrient_summary(micro_name, nutrient_tree)
    )
  end

  defp parse_id(id) when is_integer(id), do: id
  defp parse_id(id) when is_binary(id), do: String.to_integer(id)

  # ═══════════════════════════════════════════════════════════════════════════
  # View helpers
  # ═══════════════════════════════════════════════════════════════════════════

  # ── JSON-LD structured data (head reads @structured_data) ─────────────────
  # BreadcrumbList (the real rich-result win, mirrors the visible "Foods › name"
  # trail) + a WebPage `about` the food. It used to carry a `MenuItem` with a
  # NutritionInformation, but a raw food is not a menu item and no rich result
  # reads that pairing (schema.org has no "food with nutrition" type outside
  # Recipe/MenuItem), so the nutrition numbers live in the crawlable visible
  # table only — which is what search engines and AI answers quote anyway.
  defp build_structured_data(species, name, language, slug, title, description) do
    foods_url = "#{@base_url}/#{language}/foods"
    food_url = "#{foods_url}/#{slug}"

    about =
      %{"@type" => "Thing", "name" => name}
      |> maybe_put("alternateName", present(species.scientific_name))
      |> maybe_put("image", present(species.image_url))

    page =
      %{
        "@type" => "WebPage",
        "@id" => food_url,
        "name" => title,
        "url" => food_url,
        "description" => description,
        "inLanguage" => language,
        "isPartOf" => %{"@id" => @base_url <> "/#website"},
        "about" => about
      }
      |> maybe_put("dateModified", iso_date(species.updated_at))

    [
      %{
        "@type" => "BreadcrumbList",
        "itemListElement" => [
          %{"@type" => "ListItem", "position" => 1, "name" => "Foods", "item" => foods_url},
          %{"@type" => "ListItem", "position" => 2, "name" => name, "item" => food_url}
        ]
      },
      page
    ]
  end

  defp present(value) when is_binary(value) do
    if String.trim(value) == "", do: nil, else: String.trim(value)
  end

  defp present(_), do: nil

  defp iso_date(%NaiveDateTime{} = dt), do: dt |> NaiveDateTime.to_date() |> Date.to_iso8601()
  defp iso_date(%DateTime{} = dt), do: dt |> DateTime.to_date() |> Date.to_iso8601()
  defp iso_date(_), do: nil

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  @doc "The URL slug for a species — the shared clean, decode-tolerant slug."
  def species_slug(%{name: name}), do: Food.species_slug(name || "")

  # String-keyed nutrient-tree accessors + formatting live in the shared
  # `SpeciesNutritionSummary` (also used by the mobile API).
  defdelegate top_node(tree, name), to: SpeciesNutritionSummary
  defdelegate child_node(node, name), to: SpeciesNutritionSummary
  defdelegate child_amount(node, name), to: SpeciesNutritionSummary
  defdelegate find_desc(node, names), to: SpeciesNutritionSummary
  defdelegate normalize_unit(unit), to: SpeciesNutritionSummary
  defdelegate format_amount(amount), to: SpeciesNutritionSummary
  defdelegate macro_unit(unit), to: SpeciesNutritionSummary

  @doc """
  Headline-macro formatting for the stat cards: at most one decimal, with a
  trailing `.0` stripped (`341.0 → "341"`, `0.69 → "0.7"`, `1.7 → "1.7"`). Keeps
  the row visually even — unlike `format_amount/1`, which widens sub-1 values to
  three decimals (right for a micronutrient cell, wrong beside `341`).
  """
  def format_macro(nil), do: "—"

  def format_macro(amount) when is_float(amount) do
    rounded = Float.round(amount, 1)

    if rounded == Float.round(amount, 0) do
      rounded |> trunc() |> Integer.to_string()
    else
      :erlang.float_to_binary(rounded, decimals: 1)
    end
  end

  def format_macro(amount) when is_integer(amount), do: Integer.to_string(amount)
  def format_macro(amount), do: to_string(amount)

  @doc "PubMed permalink for a study's PMID."
  def pubmed_url(%{pmid: pmid}) when not is_nil(pmid),
    do: "https://pubmed.ncbi.nlm.nih.gov/#{pmid}"

  def pubmed_url(_), do: nil

  # ── Research findings: verdict-led "evidence ledger" ──────────────────────
  # Every mined fact carries an honest verification `label`; the section groups
  # them by verdict (the credibility axis) and ranks within a group by human
  # relevance (`claim_type`: a treatment outcome beats a lab mechanism) then
  # evidence strength (`study_design` via the shared ResearchType pyramid). The
  # readable Verified group leads; the disputed + unverified tail collapses.

  @doc "Human label for a mined fact's verification state (its nuanced, localized wording)."
  def research_label("verified"), do: gettext("Corroborated")
  def research_label("contradicted"), do: gettext("Contradicted")
  def research_label("unverified_quality"), do: gettext("Unverified — study quality")
  def research_label("unverified_fulltext"), do: gettext("Unverified — abstract only")
  def research_label("unverified_insufficient"), do: gettext("Unverified — too few studies")
  def research_label("unverified_verification"), do: gettext("Unverified — not confirmed")
  def research_label(other), do: Phoenix.Naming.humanize(other || "")

  @doc "Coarse verdict group (credibility axis) for a mined fact's `label`."
  def verdict_group("verified"), do: :verified
  def verdict_group("contradicted"), do: :contradicted
  def verdict_group(_unverified), do: :unverified

  @doc "Accent classes (left rail colour + badge colours) per verdict group."
  def verdict_accent(:verified), do: %{rail: "bg-basil", badge: "bg-basil/15 text-basil"}

  def verdict_accent(:contradicted),
    do: %{rail: "bg-paprika", badge: "bg-paprika/15 text-paprika"}

  def verdict_accent(:unverified),
    do: %{rail: "bg-parchment-dim/30", badge: "bg-ink-panel2 text-parchment-dim"}

  # Short, acronym-correct study-design chip label ("RCT", "Mechanistic"), not the
  # mis-cased `Phoenix.Naming.humanize("rct") => "Rct"`. nil/unknown → no chip.
  @doc "Short display label for a `study_design`, or nil when unknown/blank."
  def study_design_label(design) when design in [nil, "", "unknown"], do: nil
  def study_design_label("rct"), do: gettext("RCT")
  def study_design_label("mechanistic_experiment"), do: gettext("Mechanistic")
  def study_design_label("systematic_review"), do: gettext("Systematic review")
  def study_design_label("meta_analysis"), do: gettext("Meta-analysis")
  def study_design_label("cohort"), do: gettext("Cohort study")
  def study_design_label("case_control"), do: gettext("Case–control")
  def study_design_label("cross_sectional"), do: gettext("Cross-sectional")
  def study_design_label("case_report"), do: gettext("Case report")
  def study_design_label("gwas"), do: gettext("GWAS")
  def study_design_label(design), do: Phoenix.Naming.humanize(design)

  @doc "Whether a study design is a human controlled trial — worth highlighting."
  def rct?(design), do: ResearchType.bucket(design) == :controlled_trial

  # ── Lead-photo credit ─────────────────────────────────────────────────────
  # The species photo is a licence-gated Wikimedia Commons image; we always show a
  # credit next to it (author · licence · source) — even for CC0/public-domain, where
  # attribution isn't strictly required — because we chose to display it.
  attr :species, :map, required: true

  def species_photo_credit(assigns) do
    ~H"""
    <p class="mt-2 text-xs text-parchment-dim/70">
      {gettext("Photo")}<span :if={present?(@species.image_attribution)}>: {@species.image_attribution}</span>
      <span :if={present?(@species.image_license)} aria-hidden="true">·</span>
      <a
        :if={present?(@species.image_license) && present?(@species.image_license_url)}
        href={@species.image_license_url}
        target="_blank"
        rel="noopener nofollow"
        class="underline hover:text-parchment"
      >{@species.image_license}</a>
      <span :if={present?(@species.image_license) && !present?(@species.image_license_url)}>
        {@species.image_license}
      </span>
      <span aria-hidden="true">·</span>
      <a
        href={@species.image_source_url}
        target="_blank"
        rel="noopener nofollow"
        class="underline hover:text-parchment"
      >{gettext("via Wikimedia Commons")}</a>
    </p>
    """
  end

  defp present?(value), do: is_binary(value) and value != ""

  # ── Research-finding row (shared by the curated + search lists) ───────────
  attr :fact, :map, required: true

  def research_fact(assigns) do
    assigns =
      assign(assigns,
        group: verdict_group(assigns.fact.label),
        design: study_design_label(Mehungry.FactMining.display_study_design(assigns.fact))
      )

    ~H"""
    <li class="flex gap-3 bg-ink-panel border border-ink-panel2 rounded-xl p-4">
      <span
        class={"w-1 shrink-0 self-stretch rounded-full #{verdict_accent(@group).rail}"}
        aria-hidden="true"
      />
      <div class="min-w-0 flex-1">
        <div class="flex flex-col-reverse sm:flex-row sm:items-start sm:justify-between gap-1.5 sm:gap-3">
          <p class="text-sm text-parchment leading-relaxed">{@fact.text}</p>
          <span class={"self-start shrink-0 inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-xs font-medium #{verdict_accent(@group).badge}"}>
            <.verdict_icon group={@group} />
            {research_label(@fact.label)}
          </span>
        </div>
        <div class="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-parchment-dim">
          <span
            :if={@design}
            class={[
              "inline-flex items-center rounded px-1.5 py-0.5 font-medium",
              if(rct?(Mehungry.FactMining.display_study_design(@fact)),
                do: "bg-basil/10 text-basil-soft",
                else: "bg-ink-panel2 text-parchment-dim"
              )
            ]}
          >
            {@design}
          </span>
          <a
            :if={pubmed_url(@fact)}
            href={pubmed_url(@fact)}
            target="_blank"
            rel="noopener"
            class="underline decoration-dotted underline-offset-2 hover:text-paprika-soft transition-colors"
          >
            PMID {@fact.pmid}
          </a>
        </div>
        <%!-- Native <details> — no JS, keyboard-accessible, and the reason stays in
             the crawlable DOM. --%>
        <details :if={@fact.reason not in [nil, ""]} class="group/why mt-2 text-xs">
          <summary class="inline-flex items-center gap-0.5 cursor-pointer list-none text-parchment-dim hover:text-parchment transition-colors [&::-webkit-details-marker]:hidden">
            {gettext("Why?")}
            <svg
              class="w-3 h-3 transition-transform group-open/why:rotate-180"
              fill="none"
              stroke="currentColor"
              stroke-width="2"
              viewBox="0 0 24 24"
            >
              <path stroke-linecap="round" stroke-linejoin="round" d="M19 9l-7 7-7-7" />
            </svg>
          </summary>
          <p class="mt-2 border-t border-ink-panel2 pt-2 text-parchment-dim/90 leading-relaxed">
            {@fact.reason}
          </p>
        </details>
      </div>
    </li>
    """
  end

  # Tiny verdict glyph for the badge: check / cross / dash.
  attr :group, :atom, required: true

  def verdict_icon(%{group: :verified} = assigns) do
    ~H"""
    <svg class="w-3 h-3" fill="none" stroke="currentColor" stroke-width="2.5" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" d="M5 13l4 4L19 7" />
    </svg>
    """
  end

  def verdict_icon(%{group: :contradicted} = assigns) do
    ~H"""
    <svg class="w-3 h-3" fill="none" stroke="currentColor" stroke-width="2.5" viewBox="0 0 24 24">
      <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
    </svg>
    """
  end

  def verdict_icon(assigns) do
    ~H"""
    <svg class="w-3 h-3" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24">
      <circle cx="12" cy="12" r="7" />
    </svg>
    """
  end
end
