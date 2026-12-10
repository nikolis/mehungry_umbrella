defmodule Mehungry.Food do
  @moduledoc """
  Facade for the Food context.

  The implementation is split by concern into sub-modules; every public
  function remains callable through this module so existing call sites keep
  working. New code may call the sub-modules directly:

    * `Mehungry.Food.Recipes` — recipe CRUD, listings, counts, cache
    * `Mehungry.Food.Ingredients` — ingredient CRUD, lookups, pagination
    * `Mehungry.Food.IngredientQueries` — ingredient/recipe/hashtag search
    * `Mehungry.Food.Nutrients` — nutrient records and interactions
    * `Mehungry.Food.Measurements` — measurement units and portions
    * `Mehungry.Food.Categories` — categories and food restriction types
    * `Mehungry.Food.Taxonomies` — hierarchical ingredient taxonomies
    * `Mehungry.Food.MealRoleAssignments` — multi-label recipe meal roles
      (main / side / meze …, vocabulary in `Mehungry.Food.MealRoles`)
    * `Mehungry.Food.SnackIngredients` — admin-curated snack ingredients
      (dried nuts) the AI meal-plan assistant may offer
    * `Mehungry.Food.PreferenceFoods` — admin-curated foods people mark as
      love / willing to try / never ("Foods you enjoy")
    * `Mehungry.Food.Enrichment` — scientific enrichment sidecar
    * `Mehungry.Food.Compounds` — bioactive compound knowledge (scientific facts)
    * `Mehungry.Food.CompoundMeasurements` — quantitative compound measurements (immutable)
    * `Mehungry.Food.EvidenceAggregation` — read-only summaries of compound measurements
    * `Mehungry.Food.Localization` — recipe/ingredient/unit translations
    * `Mehungry.Food.Engagement` — likes, comments, annotations
  """

  alias Mehungry.Food.{
    Categories,
    Compounds,
    CompoundMeasurements,
    Engagement,
    Enrichment,
    EvidenceAggregation,
    FoundementalFoods,
    GlycemicIndex,
    IngredientQueries,
    Ingredients,
    Localization,
    MealRoleAssignments,
    Measurements,
    NutrientClaims,
    Nutrients,
    ParserVocabulary,
    Recipes,
    SnackIngredients,
    SpeciesEnrichment,
    SpeciesIcons,
    Taxonomies,
    TaxonomyClassificationRuns
  }

  # ── Recipes ────────────────────────────────────────────────────────────

  defdelegate get_recipe_no_caching!(id), to: Recipes
  defdelegate total_time_minutes(recipe), to: Recipes
  defdelegate get_recipe!(id), to: Recipes
  defdelegate get_recipe!(id, language_name), to: Recipes
  defdelegate can_view_recipe?(recipe, user), to: Recipes

  # ── Macro adapter (Food.MacroAdapter) ──────────────────────────────────
  defdelegate adapt_recipe(recipe_or_id, target_params, opts \\ []),
    to: Mehungry.Food.MacroAdapter

  defdelegate save_adapted_copy(recipe_or_id, target_params, user_id, opts \\ []),
    to: Mehungry.Food.MacroAdapter

  defdelegate adapted_from_title(recipe, viewer \\ nil), to: Mehungry.Food.MacroAdapter

  defdelegate macro_target_suggestion(recipe),
    to: Mehungry.Food.MacroAdapter,
    as: :suggested_target

  defdelegate meal_kcal(daily, meal_type), to: Mehungry.Food.MacroAdapter
  defdelegate per_serving_kcal(meal_kcal, portions), to: Mehungry.Food.MacroAdapter
  defdelegate per_serving_macros(recipe), to: Mehungry.Food.MacroAdapter
  defdelegate parse_macro_target(params), to: Mehungry.Food.MacroAdapter, as: :parse_target
  defdelegate target_macros(target), to: Mehungry.Food.MacroAdapter
  defdelegate default_macro_split(), to: Mehungry.Food.MacroAdapter, as: :default_split
  defdelegate macro_adapter_min_factor(), to: Mehungry.Food.MacroAdapter, as: :min_factor
  defdelegate macro_adapter_max_factor(), to: Mehungry.Food.MacroAdapter, as: :max_factor

  defdelegate round_adapted_quantity(quantity, recipe_ingredient),
    to: Mehungry.Food.MacroAdapter,
    as: :round_quantity

  defdelegate listable_recipes(query), to: Recipes, as: :listable

  defdelegate delete_recipe(id), to: Recipes
  defdelegate delete_unused_meal_copies(recipe_ids, owner_id), to: Recipes
  defdelegate delete_user_recipe(user, id), to: Recipes
  defdelegate count_recipes_without_ingredients(), to: Recipes
  defdelegate invalidate_recipe_cache(recipe_id), to: Recipes
  defdelegate list_recipes_with_nutrients(opts), to: Recipes
  defdelegate list_recipes_without_ingredients(), to: Recipes
  defdelegate list_recipes_without_servings(), to: Recipes
  defdelegate list_recipes_without_servings(limit), to: Recipes
  defdelegate delete_recipes_without_ingredients(), to: Recipes
  defdelegate delete_recipes_by_ids(recipe_ids), to: Recipes
  defdelegate search_recipes_for_admin(term), to: Recipes
  defdelegate recipe_ids_with_diet_tag(recipe_ids, diet_mode), to: Recipes
  defdelegate recipe_ids_with_all_hashtags(recipe_ids, titles), to: Recipes
  defdelegate pescatarian_recipe_ids(recipe_ids), to: Recipes
  defdelegate recipe_ids_containing_ingredients(recipe_ids, ingredient_ids), to: Recipes
  defdelegate ingredient_names_by_recipe(recipe_ids), to: Recipes
  defdelegate ingredient_ids_in_categories(ingredient_ids, category_ids), to: IngredientQueries
  defdelegate search_recipes_for_admin(term, limit), to: Recipes
  defdelegate change_recipe(recipe, attrs \\ %{}), to: Recipes
  defdelegate validation_changeset(recipe, attrs), to: Recipes
  defdelegate change_step(step, attrs \\ %{}), to: Recipes
  defdelegate create_recipe(attrs \\ %{}, opts \\ []), to: Recipes
  defdelegate update_recipe(recipe_origin, attrs \\ %{}), to: Recipes
  defdelegate ensure_recipe_hashtags(recipe_or_id), to: Recipes
  defdelegate create_post_from_recipe(recipe), to: Recipes
  defdelegate create_recipe_social_graphic(attrs), to: Recipes
  defdelegate latest_recipe_social_graphic(recipe_id), to: Recipes
  defdelegate current_social_graphic_ids(recipes), to: Recipes
  defdelegate create_weekly_plan_graphic(attrs), to: Recipes
  defdelegate latest_weekly_plan_graphic(user_id, week_start), to: Recipes
  defdelegate recipe_with_share_image(recipe), to: Recipes
  defdelegate recipe_with_share_image(recipe, choice), to: Recipes
  defdelegate share_image_options(recipe), to: Recipes
  defdelegate share_image_url(recipe, options, choice), to: Recipes
  defdelegate put_nutrient_info(changeset, attrs), to: Recipes
  defdelegate recipe_counts_by_user_id(), to: Recipes
  defdelegate count_user_created_recipes(user_id), to: Recipes
  defdelegate count_shared_created_recipes(user_id), to: Recipes
  defdelegate count_recipes_created_by_user_ids(user_ids), to: Recipes
  defdelegate count_recipes(), to: Recipes
  defdelegate count_recipes_by_source(source), to: Recipes
  defdelegate recipe_ids_by_source(source), to: Recipes
  defdelegate delete_recipes_by_source(source), to: Recipes
  defdelegate count_recipes_missing_embeddings(), to: Recipes
  defdelegate list_recipe_ids(), to: Recipes
  defdelegate list_recipes(query_or_cursor), to: Recipes
  defdelegate list_recipes(query_or_cursor, language_or_query), to: Recipes
  defdelegate list_recipes(cursor_after, query, language_name), to: Recipes
  defdelegate list_recipes_page(query, page, per_page, language_name \\ nil), to: Recipes
  defdelegate list_user_recipes(user_id), to: Recipes
  defdelegate list_user_recipes_for_selection(user_id), to: Recipes
  defdelegate list_recipes_for_selection_by_ids(ids), to: Recipes

  # ── Ingredients ────────────────────────────────────────────────────────

  defdelegate create_ingredient_portion(attrs), to: Ingredients
  defdelegate broadcast_ingredient_work_item(file_url), to: Ingredients
  defdelegate create_ingredient_nutrient(attrs), to: Ingredients
  defdelegate get_ingredient_by_name(name), to: Ingredients
  defdelegate create_ingredient(attrs), to: Ingredients
  defdelegate create_user_ingredient(user, attrs), to: Ingredients
  defdelegate list_user_ingredients(user), to: Ingredients
  defdelegate get_user_ingredient!(user, id), to: Ingredients
  defdelegate delete_ingredient(ingredient), to: Ingredients
  defdelegate delete_ingredients_without_nutrients(), to: Ingredients
  defdelegate delete_branded_ingredients(), to: Ingredients
  defdelegate branded_delete_topic(), to: Ingredients
  defdelegate broadcast_branded_delete(payload), to: Ingredients
  defdelegate change_ingredient(ingredient, attrs \\ %{}), to: Ingredients
  defdelegate update_ingredient(ingredient, attrs \\ %{}), to: Ingredients
  defdelegate get_ingredient_by_slug(slug), to: Ingredients
  defdelegate enqueue_ingredient_backfill(), to: Ingredients
  defdelegate reconciliation_progress(), to: Ingredients
  defdelegate get_ingredient_by_translation_name(name), to: Ingredients
  defdelegate get_ingredient_details!(id), to: Ingredients
  defdelegate get_ingredient_with_category!(id), to: Ingredients
  defdelegate get_ingredient!(id), to: Ingredients
  defdelegate get_ingredient(id), to: Ingredients
  defdelegate find_ri_allias(rec_in, lang_id), to: Ingredients
  defdelegate list_ingredients(), to: Ingredients
  defdelegate count_ingredients(), to: Ingredients
  defdelegate count_tracked_nutrients(), to: Nutrients
  defdelegate ingredient_macros_per_100g(ingredient_ids), to: Nutrients
  defdelegate list_ingredients_paginated(), to: Ingredients
  defdelegate list_ingredients_paginated(query_or_cursor), to: Ingredients
  defdelegate list_ingredients_paginated(cursor_after, query), to: Ingredients

  defdelegate list_ingredients_paginated_translated(language_name, cursor_after \\ nil),
    to: Ingredients

  defdelegate list_recipe_ingredients(), to: Ingredients
  defdelegate change_recipe_ingredient(recipe_ingredient, attrs \\ %{}), to: Ingredients

  # ── Search / queries ───────────────────────────────────────────────────

  defdelegate search_hashtag(hashtag), to: IngredientQueries
  defdelegate search_hashtag1(hashtag), to: IngredientQueries
  defdelegate search_recipes_by_ingredient(ingredient_name), to: IngredientQueries
  defdelegate list_sample_recipes_for_ingredient(ingredient_id, limit \\ 4), to: IngredientQueries

  defdelegate list_sample_recipes_for_ingredients(ingredient_ids, limit \\ 6),
    to: IngredientQueries

  defdelegate count_recipes_for_ingredients(ingredient_ids), to: IngredientQueries

  defdelegate list_random_recipes_including_excluding(
                include_ingredient_ids,
                exclude_ingredient_ids,
                limit \\ 10
              ),
              to: IngredientQueries

  defdelegate search_recipe(query_string, language_name \\ nil), to: IngredientQueries
  defdelegate pagenate_query(query), to: IngredientQueries
  defdelegate count_search_results(query), to: IngredientQueries
  defdelegate get_second_layer_foods_ids(), to: IngredientQueries
  defdelegate maybe_filter_by_classes(query, classes), to: IngredientQueries
  defdelegate maybe_filter_by_data_types(query, data_types), to: IngredientQueries
  defdelegate list_distinct_food_classes(), to: IngredientQueries
  defdelegate list_distinct_data_types(), to: IngredientQueries

  defdelegate search_ingredient_search(search_term, classes \\ [], owner_id \\ nil),
    to: IngredientQueries

  defdelegate search_ingredients_any_language(search_term, display_locale, owner_id \\ nil),
    to: Mehungry.Food.IngredientSearch,
    as: :search_any_language

  defdelegate search_ingredient_alt_admin(search_term, classes \\ [], data_types \\ []),
    to: IngredientQueries

  defdelegate search_ingredient_admin(search_term, classes \\ [], data_types \\ []),
    to: IngredientQueries

  defdelegate search_ingredient_admin_translated(
                search_term,
                language_name,
                classes \\ [],
                data_types \\ []
              ),
              to: IngredientQueries

  defdelegate search_ingredient(search_term, classes \\ []), to: IngredientQueries
  defdelegate search_ingredient_query(search_term, classes \\ []), to: IngredientQueries

  # ── Nutrients ──────────────────────────────────────────────────────────

  defdelegate get_nutrient(id), to: Nutrients
  defdelegate get_nutrient(name, measurement_unit_id), to: Nutrients
  defdelegate create_nutrient(attrs), to: Nutrients
  defdelegate list_nutrients(), to: Nutrients
  defdelegate nutrient_unit_labels(names), to: Nutrients
  defdelegate nutrient_unit_labels_normalized(labels), to: Nutrients
  defdelegate list_key_nutrients(), to: Nutrients
  defdelegate enqueue_nutrient_recalculation_for_all(), to: Nutrients
  defdelegate get_interactions_for_ingredients(ingredient_ids), to: Nutrients
  defdelegate get_interactions_for_recipe(recipe), to: Nutrients
  defdelegate enqueue_interaction_recalculation_for_all(), to: Nutrients

  # ── Nutrient claims (per-serving "high in / source of" badges) ───────────

  defdelegate nutrient_badges(nutrients, servings), to: NutrientClaims, as: :badges
  defdelegate nutrient_badges(nutrients, servings, opts), to: NutrientClaims, as: :badges
  defdelegate servings_known?(recipe), to: NutrientClaims
  defdelegate recipe_nutrient_badges(recipe), to: NutrientClaims, as: :badges_for_recipe
  defdelegate recipe_nutrient_badges(recipe, opts), to: NutrientClaims, as: :badges_for_recipe
  defdelegate recipes_with_badge(label), to: Recipes
  defdelegate recipes_with_badge(label, level), to: Recipes
  defdelegate search_recipes_by_badge(label), to: Recipes
  defdelegate search_recipes_by_badge(label, level), to: Recipes
  defdelegate search_recipes_by_badge(label, level, language_name), to: Recipes
  defdelegate claim_slug(label), to: NutrientClaims
  defdelegate label_for_slug(slug), to: NutrientClaims
  defdelegate claim_slugs(), to: NutrientClaims

  # ── Measurements ───────────────────────────────────────────────────────

  defdelegate get_measurement_unit!(id), to: Measurements
  defdelegate get_measurement_unit_portions_for_ingredient(ingredient_id), to: Measurements
  defdelegate get_measurement_unit_portions_for_ingredients(ingredient_ids), to: Measurements
  defdelegate get_measurement_unit_by_name(name), to: Measurements
  defdelegate ingredient_unit_options(ingredient_id), to: Measurements
  defdelegate ingredient_unit_options(ingredient_id, locale), to: Measurements
  defdelegate unit_picker(ingredient_id, locale, keep \\ nil), to: Measurements
  defdelegate unit_pickers(ingredient_ids, locale), to: Measurements
  defdelegate build_unit_options(portions), to: Measurements
  defdelegate build_unit_options(portions, locale), to: Measurements
  defdelegate gram_unit_options(), to: Measurements
  defdelegate create_measurement_unit(attrs), to: Measurements
  defdelegate create_measurement_unit(attrs, opts), to: Measurements
  defdelegate update_measurement_unit(measurement_unit, attrs \\ %{}), to: Measurements
  defdelegate delete_measurement_unit(measurement_unit), to: Measurements
  defdelegate delete_measurement_unit_if_unreferenced(name), to: Measurements
  defdelegate delete_numeric_named_measurement_units(), to: Measurements
  defdelegate purge_junk_measurement_unit(name), to: Measurements
  defdelegate real_unit_name?(name), to: Measurements
  defdelegate count_junk_measurement_units(), to: Measurements
  defdelegate list_junk_measurement_units(limit \\ 50), to: Measurements
  defdelegate purge_all_junk_measurement_units(), to: Measurements
  defdelegate change_measurement_unit(measurement_unit, attrs \\ %{}), to: Measurements
  defdelegate list_measurement_units(), to: Measurements
  defdelegate search_measurement_unit(term), to: Measurements
  defdelegate search_measurement_unit(search_term, language_str), to: Measurements
  defdelegate count_numeric_named_measurement_units(), to: Measurements
  defdelegate list_numeric_named_measurement_units(limit \\ 50), to: Measurements
  defdelegate reconcile_measurement_unit(unit, resolved_name), to: Measurements

  defdelegate start_measurement_unit_reconciliation_run(),
    to: Measurements,
    as: :start_reconciliation_run

  defdelegate generate_portions_for_ingredient(ingredient_id), to: Measurements
  defdelegate start_ingredient_portion_generation_run(), to: Measurements

  # ── Categories ─────────────────────────────────────────────────────────

  defdelegate create_category(attrs), to: Categories
  defdelegate update_category(category, attrs \\ %{}), to: Categories
  defdelegate delete_category(category), to: Categories
  defdelegate get_category!(id), to: Categories
  defdelegate change_category(category, attrs \\ %{}), to: Categories
  defdelegate get_category_by_name(name), to: Categories
  defdelegate list_categories(), to: Categories
  defdelegate search_category(term), to: Categories
  defdelegate list_food_restriction_types(), to: Categories
  defdelegate diet_category_ids(base_diet, flags \\ []), to: Categories
  defdelegate diet_mode_for_category_rules(rules), to: Categories

  # ── Localization ───────────────────────────────────────────────────────

  defdelegate apply_recipe_translation(recipe, translation), to: Localization
  defdelegate localize_recipe_ingredients(recipe, locale), to: Localization
  defdelegate localize_recipes(recipes, language_name), to: Localization
  defdelegate load_recipe_translations_map(recipe_ids, language_name), to: Localization
  defdelegate translate_recipe_if_needed(recipe), to: Localization
  defdelegate ingredient_display_names(ingredient_ids, language_name), to: Localization
  defdelegate workspace_ingredient_names(ingredient_ids, locale), to: Localization
  defdelegate ingredient_display_names_by_name(names, language_name), to: Localization
  defdelegate compound_display_names(compound_ids, language_name), to: Localization
  defdelegate portion_display_names(portion_ids, locale), to: Localization
  defdelegate portion_display_names_by_text(pairs, locale), to: Localization
  defdelegate list_portion_translation_pairs(ingredient_id, locale), to: Localization
  defdelegate ingredient_ids_with_untranslated_portions(locale), to: Localization
  defdelegate ingredient_ids_with_untranslated_portions(locale, opts), to: Localization
  defdelegate count_ingredients_with_untranslated_portions(locale), to: Localization
  defdelegate upsert_portion_translation(portion_id, locale, description), to: Localization
  defdelegate upsert_portion_translation(portion_id, locale, description, opts), to: Localization
  defdelegate get_unit_translations_map(unit_ids, language_name), to: Localization
  defdelegate unit_display_names(unit_ids, locale), to: Localization

  defdelegate upsert_ingredient_translation(ingredient_id, language_name, name),
    to: Localization

  defdelegate upsert_measurement_unit_translation(unit_id, language_name, name),
    to: Localization

  defdelegate count_untranslated_ingredients(language_name), to: Localization
  defdelegate ingredient_translation_stats(), to: Localization
  defdelegate find_ingredient_translation(language_name, ingredient_id), to: Localization

  # ── Engagement ─────────────────────────────────────────────────────────

  defdelegate get_user_likes(user_id), to: Engagement
  defdelegate like_recipe(user_id, recipe_id), to: Engagement
  defdelegate count_user_liked_recipes(user_id), to: Engagement
  defdelegate get_recipe_comments(recipe_id), to: Engagement
  defdelegate list_annotations(recipe), to: Engagement

  # ── Taxonomies ─────────────────────────────────────────────────────────

  defdelegate create_taxonomy(attrs), to: Taxonomies
  defdelegate get_taxonomy!(id), to: Taxonomies
  defdelegate get_taxonomy_by_slug(slug), to: Taxonomies
  defdelegate list_taxonomies(), to: Taxonomies
  defdelegate create_node(attrs), to: Taxonomies
  defdelegate update_node(node, attrs), to: Taxonomies
  defdelegate delete_node(node), to: Taxonomies
  defdelegate get_node!(id), to: Taxonomies
  defdelegate get_node_by_slug(taxonomy_id, slug), to: Taxonomies
  defdelegate list_nodes(taxonomy_id), to: Taxonomies
  defdelegate list_leaf_nodes(taxonomy_id), to: Taxonomies
  defdelegate list_leaves_with_paths(taxonomy_id), to: Taxonomies
  defdelegate build_tree(taxonomy_id), to: Taxonomies
  defdelegate subtree_node_ids(node_id), to: Taxonomies
  defdelegate list_ingredients_under_node(node_id), to: Taxonomies
  defdelegate attach_ingredient(ingredient_id, node_id, attrs \\ %{}), to: Taxonomies
  defdelegate detach_ingredient(ingredient_id, node_id), to: Taxonomies
  defdelegate get_ingredient_node_id(taxonomy_id, ingredient_id), to: Taxonomies
  defdelegate set_ingredient_node(taxonomy_id, ingredient_id, node_id), to: Taxonomies
  defdelegate list_pending_review(taxonomy_id, opts \\ []), to: Taxonomies
  defdelegate review_mapping(id, action), to: Taxonomies
  defdelegate classification_progress(taxonomy_id), to: Taxonomies
  defdelegate enqueue_classification(taxonomy_id), to: Taxonomies

  defdelegate latest_classification_run(taxonomy_id),
    to: TaxonomyClassificationRuns,
    as: :latest_run

  # ── Meal roles (recipe main / side / meze …) ──────────────────────────

  defdelegate meal_roles_for(recipe_ids), to: MealRoleAssignments, as: :roles_for
  defdelegate list_recipe_meal_roles(recipe_id), to: MealRoleAssignments, as: :list_recipe_roles

  defdelegate set_recipe_meal_roles(recipe_id, roles, reviewer_id),
    to: MealRoleAssignments,
    as: :set_recipe_roles

  defdelegate confirm_recipe_meal_roles(recipe_id, reviewer_id),
    to: MealRoleAssignments,
    as: :confirm_recipe

  defdelegate confirm_many_recipe_meal_roles(recipe_ids, reviewer_id),
    to: MealRoleAssignments,
    as: :confirm_many

  defdelegate list_recipes_for_meal_role_review(filters \\ %{}, opts \\ []),
    to: MealRoleAssignments,
    as: :list_for_review

  defdelegate meal_role_coverage(), to: MealRoleAssignments, as: :coverage

  defdelegate enqueue_meal_role_classification(mode),
    to: MealRoleAssignments,
    as: :enqueue_classification

  defdelegate reclassify_recipe_meal_roles(recipe_id),
    to: MealRoleAssignments,
    as: :reset_and_classify

  # ── Snack ingredients (admin-curated, e.g. dried nuts) ────────────────

  defdelegate list_snack_ingredients(kind \\ "dried_nut"),
    to: SnackIngredients,
    as: :list_selected

  defdelegate snack_ingredient_ids(kind \\ "dried_nut"),
    to: SnackIngredients,
    as: :selected_ids

  defdelegate add_snack_ingredient(ingredient_id, kind \\ "dried_nut", added_by_id \\ nil),
    to: SnackIngredients,
    as: :add

  defdelegate remove_snack_ingredient(ingredient_id, kind \\ "dried_nut"),
    to: SnackIngredients,
    as: :remove

  defdelegate search_snack_candidates(term, opts \\ []),
    to: SnackIngredients,
    as: :search_candidates

  defdelegate seasonal_fruit_ids(country, month), to: SnackIngredients

  # ── Preference foods (admin-curated "Foods you enjoy" list) ────────────

  defdelegate list_preference_foods(), to: Mehungry.Food.PreferenceFoods, as: :list_active

  defdelegate grouped_preference_foods(),
    to: Mehungry.Food.PreferenceFoods,
    as: :grouped_active

  # ── Recipe time estimation (AI backfill of missing prep/cook times) ─────

  defdelegate recipe_time_coverage(), to: Mehungry.Food.RecipeTimeEstimation, as: :coverage

  defdelegate enqueue_recipe_time_estimation(),
    to: Mehungry.Food.RecipeTimeEstimation,
    as: :enqueue_estimation

  # ── Recipe filter (non-recipes stay private, no cover image) ────────────

  defdelegate recipe_quality_counts(), to: Mehungry.Food.RecipeQuality, as: :counts
  defdelegate list_recipes_failing_filter(), to: Mehungry.Food.RecipeQuality, as: :list_failed
  defdelegate approve_recipe_quality(recipe_id), to: Mehungry.Food.RecipeQuality, as: :approve
  defdelegate enqueue_recipe_quality_sweep(), to: Mehungry.Food.RecipeQuality, as: :enqueue_sweep

  # ── Enrichment (scientific sidecar) ────────────────────────────────────

  defdelegate create_enrichment_source(attrs), to: Enrichment
  defdelegate get_enrichment_source!(id), to: Enrichment
  defdelegate list_enrichment_sources(), to: Enrichment
  defdelegate upsert_enrichment_source(attrs), to: Enrichment
  defdelegate create_scientific_property(attrs), to: Enrichment
  defdelegate upsert_scientific_property(attrs), to: Enrichment
  defdelegate list_scientific_properties(ingredient_id), to: Enrichment
  defdelegate delete_scientific_property(property), to: Enrichment
  defdelegate create_classification(attrs), to: Enrichment
  defdelegate upsert_classification(attrs), to: Enrichment
  defdelegate list_classifications(ingredient_id), to: Enrichment
  defdelegate delete_classification(classification), to: Enrichment
  defdelegate create_health_attribute(attrs), to: Enrichment
  defdelegate upsert_health_attribute(attrs), to: Enrichment
  defdelegate list_health_attributes(ingredient_id), to: Enrichment
  defdelegate delete_health_attribute(attribute), to: Enrichment
  defdelegate list_enrichment(ingredient_id), to: Enrichment

  defdelegate parser_vocabulary_dump(), to: ParserVocabulary, as: :dump

  # ── Compounds (scientific facts) ───────────────────────────────────────

  defdelegate create_compound(attrs), to: Compounds
  defdelegate upsert_compound(attrs), to: Compounds
  defdelegate enrich_compound(compound, attrs), to: Compounds
  defdelegate get_compound!(id), to: Compounds
  defdelegate get_compounds_by_ids(ids), to: Compounds
  defdelegate get_compound_by_name(name), to: Compounds
  defdelegate get_compound_by_identifier(namespace, identifier), to: Compounds
  defdelegate upsert_compound_identifier(attrs), to: Compounds
  defdelegate list_compound_identifiers(compound_id), to: Compounds
  defdelegate list_compounds(), to: Compounds
  defdelegate family_labels(), to: Compounds
  defdelegate list_compounds_by_type(compound_type), to: Compounds
  defdelegate set_dietary_relevance(compound_id, relevance), to: Compounds
  defdelegate list_compounds_by_relevance(relevance), to: Compounds
  defdelegate link_compound(attrs), to: Compounds
  defdelegate upsert_compound_relationship(attrs), to: Compounds
  defdelegate delete_compound_relationship(relationship), to: Compounds
  defdelegate list_compounds_for_ingredient(ingredient_id), to: Compounds
  defdelegate list_positive_compounds_for_ingredient(ingredient_id), to: Compounds
  defdelegate list_ingredients_for_compound(compound_id), to: Compounds
  defdelegate list_compound_relationships(ingredient_id), to: Compounds
  defdelegate add_compound_to_ingredient(ingredient_id, compound_attrs, rel_attrs), to: Compounds

  # ── Compound measurements (immutable quantitative facts) ───────────────────

  defdelegate create_measurement(attrs), to: CompoundMeasurements
  defdelegate record_measurement(attrs), to: CompoundMeasurements
  defdelegate get_measurement!(id), to: CompoundMeasurements
  defdelegate list_recent_measurements(opts \\ []), to: CompoundMeasurements
  defdelegate list_measurements_for_ingredient(ingredient_id), to: CompoundMeasurements
  defdelegate list_measurements_for_compound(compound_id), to: CompoundMeasurements
  defdelegate list_measurements_for_study(study_id), to: CompoundMeasurements

  # Extracted measurement candidates (review-gated, from the PMC/QA pipeline)
  defdelegate upsert_measurement_candidate(attrs), to: CompoundMeasurements
  defdelegate list_measurement_candidates(opts \\ []), to: CompoundMeasurements
  defdelegate count_pending_measurement_candidates(), to: CompoundMeasurements
  defdelegate accept_measurement_candidate(id), to: CompoundMeasurements
  defdelegate reject_measurement_candidate(id), to: CompoundMeasurements
  defdelegate list_measurements(ingredient_id, compound_id), to: CompoundMeasurements

  # ── Evidence aggregation (read-only summaries of measurements) ─────────────

  defdelegate summarize(ingredient_id, compound_id), to: EvidenceAggregation
  defdelegate summarize_for_ingredient(ingredient_id), to: EvidenceAggregation

  # ── Glycemic Index (path-B: re-derived from primary literature) ─────────────
  # Distinct `*_glycemic_*` names so they don't collide with other candidate
  # layers' same-shaped `promote_candidate`/`reject_candidate`/etc.

  defdelegate record_extracted_gi(study_id, findings, species_ids),
    to: GlycemicIndex

  defdelegate upsert_glycemic_candidate(attrs), to: GlycemicIndex, as: :upsert_candidate

  defdelegate promote_glycemic_candidate(candidate_or_id),
    to: GlycemicIndex,
    as: :promote_candidate

  defdelegate promote_glycemic_candidate(id, species_id),
    to: GlycemicIndex,
    as: :promote_candidate

  defdelegate reject_glycemic_candidate(candidate_or_id), to: GlycemicIndex, as: :reject_candidate

  defdelegate unpromote_glycemic_candidate(candidate_or_id),
    to: GlycemicIndex,
    as: :unpromote_candidate

  defdelegate list_pending_glycemic_candidates(opts \\ []),
    to: GlycemicIndex,
    as: :list_pending_candidates

  defdelegate list_promoted_glycemic_candidates(opts \\ []),
    to: GlycemicIndex,
    as: :list_promoted_candidates

  defdelegate get_glycemic_candidate!(id), to: GlycemicIndex, as: :get_candidate!

  defdelegate count_pending_glycemic_candidates(),
    to: GlycemicIndex,
    as: :count_pending_candidates

  defdelegate count_promoted_glycemic_candidates(),
    to: GlycemicIndex,
    as: :count_promoted_candidates

  defdelegate rederived_glycemic_by_species(opts \\ []),
    to: GlycemicIndex,
    as: :rederived_by_species

  # ── Species enrichment facts (Wikidata CC0 + FAOSTAT CC BY) ─────────────────

  defdelegate enrich_species(species, opts \\ []), to: SpeciesEnrichment
  defdelegate load_faostat_rows(), to: SpeciesEnrichment
  defdelegate suggest_faostat_codes(species), to: SpeciesEnrichment

  defdelegate promote_all_pending_species_facts(),
    to: SpeciesEnrichment,
    as: :promote_all_pending_facts

  defdelegate record_species_wikidata_facts(species_id, result),
    to: SpeciesEnrichment,
    as: :record_wikidata_facts

  defdelegate record_species_faostat_facts(species_id, producers),
    to: SpeciesEnrichment,
    as: :record_faostat_facts

  defdelegate upsert_species_fact(attrs), to: SpeciesEnrichment, as: :upsert_fact
  defdelegate promote_species_fact(fact_or_id), to: SpeciesEnrichment, as: :promote_fact
  defdelegate reject_species_fact(fact_or_id), to: SpeciesEnrichment, as: :reject_fact

  defdelegate update_species_fact_value(fact, value_text),
    to: SpeciesEnrichment,
    as: :update_fact_value

  defdelegate list_pending_species_facts(opts \\ []),
    to: SpeciesEnrichment,
    as: :list_pending_facts

  defdelegate list_promoted_species_facts(opts \\ []),
    to: SpeciesEnrichment,
    as: :list_promoted_facts

  defdelegate get_species_fact!(id), to: SpeciesEnrichment, as: :get_fact!
  defdelegate count_pending_species_facts(), to: SpeciesEnrichment, as: :count_pending_facts
  defdelegate count_promoted_species_facts(), to: SpeciesEnrichment, as: :count_promoted_facts

  defdelegate promoted_species_facts_for_species(species_id, locale \\ "en"),
    to: SpeciesEnrichment,
    as: :promoted_facts_for_species

  # ── Foundemental foods ─────────────────────────────────────────────────────

  defdelegate list_foundemental_species(), to: FoundementalFoods, as: :list_species
  defdelegate search_public_species_in_language(term, language), to: FoundementalFoods
  defdelegate list_public_foundemental_species(), to: FoundementalFoods, as: :list_public_species

  defdelegate search_species(term, limit \\ 20), to: FoundementalFoods
  defdelegate search_public_species(term, limit \\ 20), to: FoundementalFoods

  defdelegate species_without_plain_default(), to: FoundementalFoods

  defdelegate list_foundemental_species_with_foods(),
    to: FoundementalFoods,
    as: :list_species_with_foods

  defdelegate list_species_for_directory(), to: FoundementalFoods

  defdelegate get_foundemental_species!(id), to: FoundementalFoods, as: :get_species!
  defdelegate get_foundemental_species(id), to: FoundementalFoods, as: :get_species

  defdelegate species_by_ids(ids), to: FoundementalFoods

  defdelegate get_species_with_ingredients!(id), to: FoundementalFoods

  defdelegate change_foundemental_species(species, attrs \\ %{}),
    to: FoundementalFoods,
    as: :change_species

  defdelegate create_foundemental_species(attrs), to: FoundementalFoods, as: :create_species

  defdelegate update_foundemental_species(species, attrs),
    to: FoundementalFoods,
    as: :update_species

  defdelegate species_icon(species), to: SpeciesIcons, as: :icon_for
  defdelegate species_by_ingredient_ids(ingredient_ids), to: FoundementalFoods
  defdelegate ingredient_icons(ingredient_ids), to: FoundementalFoods
  defdelegate create_foundemental_food(attrs), to: FoundementalFoods

  defdelegate assign_foundemental_ingredient(species_id, ingredient_id, usda_name),
    to: FoundementalFoods,
    as: :assign_ingredient

  defdelegate assign_foundemental_ingredients(species_id, pairs),
    to: FoundementalFoods,
    as: :assign_ingredients

  defdelegate move_foundemental_ingredients(target_species_id, ingredient_ids),
    to: FoundementalFoods,
    as: :move_ingredients

  defdelegate assigned_foundemental_ingredient_ids(),
    to: FoundementalFoods,
    as: :assigned_ingredient_ids

  defdelegate list_ingredient_ids_for_species(species_id), to: FoundementalFoods
  defdelegate species_id_for_ingredient(ingredient_id), to: FoundementalFoods
  defdelegate list_curated_ingredients(), to: FoundementalFoods
  defdelegate get_species_by_slug(slug), to: FoundementalFoods
  defdelegate species_slug(name), to: FoundementalFoods
  defdelegate find_species_translation(language_name, species_id), to: FoundementalFoods

  defdelegate species_translation_names(language_name, species_ids), to: FoundementalFoods
  defdelegate list_species_paginated(), to: FoundementalFoods
  defdelegate list_species_paginated(cursor_after), to: FoundementalFoods

  defdelegate list_species_paginated_translated(language_name, cursor_after \\ nil),
    to: FoundementalFoods

  defdelegate filter_species(opts), to: FoundementalFoods
end
