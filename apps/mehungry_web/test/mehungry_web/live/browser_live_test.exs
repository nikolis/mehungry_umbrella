defmodule MehungryWeb.BrowserLiveTest do
  @moduledoc false

  use MehungryWeb.ConnCase

  import Mehungry.{FoodFixtures, AccountsFixtures}
  import Phoenix.LiveViewTest
  import Ecto.Query
  alias Mehungry.{Accounts, Food, Users}

  defp complete_onboarding(user) do
    profile = Accounts.get_user_profile_by_user_id(user.id)
    {:ok, _} = Accounts.update_user_profile(profile, %{onboarding_level: 1})
    :ok
  end

  # Wires a condition → encourage → compound advice row down to a recipe through
  # the ingredient → species → compound chain, returning {condition, recipe}.
  # ──────────────────────────────────────────────────────────────────────────
  # Mount / basic render
  # ──────────────────────────────────────────────────────────────────────────

  describe "mount" do
    setup [:register_and_log_in_user]

    test "renders the browse header", %{conn: conn, user: user} do
      complete_onboarding(user)
      {:ok, _view, html} = live(conn, ~p"/browse")
      assert html =~ "Recipes worth saving"
    end

    test "shows existing recipes on load", %{conn: conn, user: user} do
      complete_onboarding(user)
      recipe = recipe_fixture(user)
      {:ok, _view, html} = live(conn, ~p"/browse")
      assert html =~ recipe.title
      assert html =~ recipe.image_url
    end

    test "shows no-results message when no recipes match", %{conn: conn, user: user} do
      complete_onboarding(user)
      {:ok, _view, html} = live(conn, ~p"/search/xyznonexistentquery123")
      assert html =~ "Nothing matches that yet."
    end

    test "shows onboarding modal when profile is not complete", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/browse")
      assert html =~ "onboarding-modal"
    end

    test "does not show onboarding modal after onboarding is complete", %{conn: conn, user: user} do
      complete_onboarding(user)
      {:ok, _view, html} = live(conn, ~p"/browse")
      refute html =~ "onboarding-modal"
    end
  end

  # ──────────────────────────────────────────────────────────────────────────
  # Unauthenticated access
  # ──────────────────────────────────────────────────────────────────────────

  describe "unauthenticated access" do
    test "browse page loads without login", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/browse")
      assert html =~ "Recipes worth saving"
    end

    test "unauthenticated user sees recipes", %{conn: conn} do
      author = user_fixture()
      recipe = recipe_fixture(author)
      {:ok, _view, html} = live(conn, ~p"/browse")
      assert html =~ recipe.title
    end

    test "unauthenticated user can view recipe detail via direct URL", %{conn: conn} do
      author = user_fixture()
      recipe = recipe_fixture(author, %{title: "Publicly Visible Recipe"})
      {:ok, _view, html} = live(conn, ~p"/browse/#{recipe.id}")
      assert html =~ "Publicly Visible Recipe"
    end

    test "the Greek recipe page is in Greek, head and body", %{conn: conn} do
      author = user_fixture()
      recipe = recipe_fixture(author, %{title: "Schema Soup"})

      body = conn |> get("/el/browse/#{recipe.id}") |> html_response(200)

      assert body =~ "Πλήρη διατροφικά στοιχεία στο M3Hungry."
      assert body =~ "Οδηγίες και διατροφικά στοιχεία"
      assert body =~ ~s("recipeYield":"4 μερίδες")
      assert body =~ "Για 4 μερίδες"

      refute body =~ "Full nutrition facts on M3Hungry."
      refute body =~ "Instructions and Nutrition Facts"
      refute body =~ "For 4 servings"
      # The fuzzy-matched catalog entries that used to be served here.
      refute body =~ ">Cookies<"
      refute body =~ "Ύψος"
      refute body =~ "προϊόντα"
    end

    test "recipe JSON-LD uses the locale-prefixed URL and carries breadcrumbs + publisher",
         %{conn: conn} do
      author = user_fixture()
      recipe = recipe_fixture(author, %{title: "Schema Soup"})

      body = conn |> get("/el/browse/#{recipe.id}") |> html_response(200)

      assert body =~ ~s("@type":"Recipe")
      assert body =~ ~s("url":"https://www.m3hungry.com/el/browse/#{recipe.id}")
      refute body =~ ~s("https://www.m3hungry.com/browse/#{recipe.id}")
      assert body =~ ~s("@type":"BreadcrumbList")
      assert body =~ ~s("publisher":{"@id":"https://www.m3hungry.com/#organization"})
      assert body =~ ~s("author":)
    end

    test "saving a recipe while unauthenticated shows login modal", %{conn: conn} do
      author = user_fixture()
      recipe = recipe_fixture(author)
      {:ok, view, _html} = live(conn, ~p"/browse")

      html =
        view
        |> element("#button_save_recipe#{recipe.id}")
        |> render_click()

      assert html =~ "browse_index_must_be_login"
    end

    test "keep_browsing dismisses the login modal", %{conn: conn} do
      author = user_fixture()
      recipe = recipe_fixture(author)
      {:ok, view, _html} = live(conn, ~p"/browse")

      view |> element("#button_save_recipe#{recipe.id}") |> render_click()
      html = render_hook(view, "keep_browsing", %{})
      refute html =~ "browse_index_must_be_login"
    end
  end

  # ──────────────────────────────────────────────────────────────────────────
  # Recipe detail modal (:show_recipe action)
  # ──────────────────────────────────────────────────────────────────────────

  describe ":show_recipe action" do
    setup [:register_and_log_in_user]

    test "clicking a recipe card opens the detail modal", %{conn: conn, user: user} do
      complete_onboarding(user)
      recipe = recipe_fixture(user)
      {:ok, view, _html} = live(conn, ~p"/browse")

      html =
        view
        |> element("#recipe-card-details-link-recipes-#{recipe.id}-#{recipe.id}")
        |> render_click()

      assert html =~ recipe.title
      assert html =~ "Method"
      assert html =~ "Ingredients"
    end

    test "navigating directly to /browse/:id renders recipe detail", %{conn: conn, user: user} do
      complete_onboarding(user)
      recipe = recipe_fixture(user)
      {:ok, _view, html} = live(conn, ~p"/browse/#{recipe.id}")
      assert html =~ recipe.title
      assert html =~ "Ingredients"
      assert html =~ "Method"
    end

    test "recipe detail renders clickable hashtag links (Rule 3)", %{conn: conn, user: user} do
      complete_onboarding(user)
      recipe = recipe_fixture(user, %{title: "Tagged Recipe", description: "yum #paprika"})
      {:ok, _view, html} = live(conn, ~p"/browse/#{recipe.id}")
      assert html =~ "/search/hashtag/paprika"
      assert html =~ "#paprika"
    end

    test "recipe detail sets the page title", %{conn: conn, user: user} do
      complete_onboarding(user)
      recipe = recipe_fixture(user, %{title: "Unique Browser Title Recipe"})
      {:ok, view, _html} = live(conn, ~p"/browse/#{recipe.id}")
      assert page_title(view) =~ "Unique Browser Title Recipe"
    end

    test "close-modal event patches back to browse list", %{conn: conn, user: user} do
      complete_onboarding(user)
      recipe = recipe_fixture(user)
      {:ok, view, _html} = live(conn, ~p"/browse/#{recipe.id}")
      assert render(view) =~ "recipe_details_modal"

      render_hook(view, "close-modal", %{})
      assert_patch(view, ~p"/en/browse")
      refute render(view) =~ "recipe_details_modal"
    end
  end

  # ──────────────────────────────────────────────────────────────────────────
  # Save / unsave recipe
  # ──────────────────────────────────────────────────────────────────────────

  describe "save recipe" do
    setup [:register_and_log_in_user]

    test "save recipe from browse grid saves it to user recipes", %{conn: conn, user: user} do
      complete_onboarding(user)
      recipe = recipe_fixture(user)
      {:ok, view, _html} = live(conn, ~p"/browse")

      view |> element("#button_save_recipe#{recipe.id}") |> render_click()

      [saved] = Users.list_user_saved_recipes(user)
      assert saved.recipe_id == recipe.id
    end

    test "saving a recipe twice (toggle) removes it", %{conn: conn, user: user} do
      complete_onboarding(user)
      recipe = recipe_fixture(user)
      {:ok, view, _html} = live(conn, ~p"/browse")

      view |> element("#button_save_recipe#{recipe.id}") |> render_click()
      assert [_] = Users.list_user_saved_recipes(user)

      view |> element("#button_save_recipe#{recipe.id}") |> render_click()
      assert [] = Users.list_user_saved_recipes(user)
    end

    test "save recipe from detail modal saves it", %{conn: conn, user: user} do
      complete_onboarding(user)
      recipe = recipe_fixture(user)

      {:ok, view, _html} =
        live(conn, Routes.recipe_browser_index_path(conn, :show_recipe, recipe.id))

      view |> element("#recipe_details_componentlike_container") |> render_click()

      [saved] = Users.list_user_saved_recipes(user)
      assert saved.recipe_id == recipe.id
    end
  end

  # ──────────────────────────────────────────────────────────────────────────
  # Search / filter actions
  # ──────────────────────────────────────────────────────────────────────────

  describe "search" do
    setup [:register_and_log_in_user]

    test "search with text navigates to /search/:query", %{conn: conn, user: user} do
      complete_onboarding(user)
      {:ok, view, _html} = live(conn, ~p"/browse")

      assert {:ok, _search_live, html} =
               view
               |> form(".form-search", recipe_search_item: %{query_string: "eggs"})
               |> render_submit()
               |> follow_redirect(conn, "/en/search/eggs")

      assert is_binary(html)
    end

    test "search with # prefix navigates to hashtag route", %{conn: conn, user: user} do
      complete_onboarding(user)
      {:ok, view, _html} = live(conn, ~p"/browse")

      assert {:ok, _live, _html} =
               view
               |> form(".form-search", recipe_search_item: %{query_string: "#vegan"})
               |> render_submit()
               |> follow_redirect(conn, "/en/search/hashtag/vegan")
    end

    test "search with @ prefix navigates to ingredient route", %{conn: conn, user: user} do
      complete_onboarding(user)
      {:ok, view, _html} = live(conn, ~p"/browse")

      assert {:ok, _live, _html} =
               view
               |> form(".form-search", recipe_search_item: %{query_string: "@tomato"})
               |> render_submit()
               |> follow_redirect(conn, "/en/search/ingredient/tomato")
    end

    test "empty search navigates back to /browse", %{conn: conn, user: user} do
      complete_onboarding(user)
      {:ok, view, _html} = live(conn, ~p"/browse")

      assert {:error, {:live_redirect, %{to: "/en/browse"}}} =
               view
               |> form(".form-search", recipe_search_item: %{query_string: ""})
               |> render_submit()
    end

    test "hashtag route shows only recipes with that hashtag", %{conn: conn, user: user} do
      complete_onboarding(user)
      # Use a distinctive tag (not #vegan): the auto-tagger would tag both
      # generic-ingredient fixtures as #vegan, so a bespoke tag isolates the
      # association-filtering behaviour under test.
      tagged = recipe_fixture(user, %{title: "Vegan Pasta", description: "yum #brunchspecial"})
      untagged = recipe_fixture(user, %{title: "Beef Stew", description: "desc"})

      {:ok, _view, html} = live(conn, ~p"/search/hashtag/brunchspecial")

      assert html =~ tagged.title
      refute html =~ untagged.title
    end

    test "ingredient route shows recipes that contain the ingredient", %{conn: conn, user: user} do
      complete_onboarding(user)
      ingredient = ingredient_fixture(%{name: "unique_test_ingredient_xyz"})
      mu = measurement_unit_fixture()

      recipe_with =
        recipe_fixture(user, %{
          title: "Recipe With Unique Ingredient",
          recipe_ingredients: [
            %{ingredient_id: ingredient.id, measurement_unit_id: mu.id, quantity: 1}
          ]
        })

      {:ok, _view, html} = live(conn, ~p"/search/ingredient/unique_test_ingredient_xyz")
      assert html =~ recipe_with.title
    end

    test "query route filters recipes by title", %{conn: conn, user: user} do
      complete_onboarding(user)
      recipe = recipe_fixture(user, %{title: "Spinach Quiche Special"})

      {:ok, _view, html} = live(conn, ~p"/search/Spinach Quiche Special")
      assert html =~ recipe.title
    end
  end

  # ──────────────────────────────────────────────────────────────────────────
  # Extended search settings — filter by health condition
  # ──────────────────────────────────────────────────────────────────────────

  # ──────────────────────────────────────────────────────────────────────────
  # Diet mode filtering
  # ──────────────────────────────────────────────────────────────────────────

  describe "diet mode" do
    setup [:register_and_log_in_user]

    # Sets the profile's `diet` to "vegan" (the source of truth Accounts.diet_mode/1
    # now reads) and seeds the excluded-category vocabulary + matching
    # UserCategoryRules so meat recipes can be categorized. Returns the excluded ids.
    defp make_user_vegan(user) do
      frt =
        Mehungry.Repo.insert!(%Mehungry.Food.FoodRestrictionType{title: "avoid", alias: "avoid"})

      for name <- ~w(Beef Poultry Dairy Pork Sausages Lamb Fish) do
        Food.get_category_by_name(name) || Food.create_category(%{name: name, description: "x"})
      end

      vegan_ids = Food.diet_category_ids(:vegan)

      for id <- vegan_ids do
        Mehungry.Repo.insert!(%Mehungry.Accounts.UserCategoryRule{
          user_id: user.id,
          category_id: id,
          food_restriction_type_id: frt.id
        })
      end

      user_profile = Accounts.get_user_profile_by_user_id(user.id)
      {:ok, _} = Accounts.update_user_profile(user_profile, %{diet: "vegan"})

      vegan_ids
    end

    defp beef_recipe(user, vegan_ids, title) do
      mu = measurement_unit_fixture()
      ingredient = ingredient_fixture(%{name: unique_ingredient()})

      {:ok, ingredient} =
        Food.update_ingredient(ingredient, %{category_id: List.first(vegan_ids)})

      recipe_fixture(user, %{
        title: title,
        recipe_ingredients: [
          %{ingredient_id: ingredient.id, measurement_unit_id: mu.id, quantity: 5}
        ]
      })
    end

    test "vegan user sees the badge and only #vegan recipes on browse", %{conn: conn, user: user} do
      complete_onboarding(user)
      cats = make_user_vegan(user)

      vegan = recipe_fixture(user, %{title: "Green Salad Browse"})
      beef = beef_recipe(user, cats, "Beefy Browse")

      {:ok, _view, html} = live(conn, ~p"/browse")

      assert html =~ "vegan mode"
      assert html =~ vegan.title
      refute html =~ beef.title
    end

    test "toggling the badge off shows all recipes", %{conn: conn, user: user} do
      complete_onboarding(user)
      cats = make_user_vegan(user)

      _vegan = recipe_fixture(user, %{title: "Green Salad Browse"})
      beef = beef_recipe(user, cats, "Beefy Browse")

      {:ok, view, html} = live(conn, ~p"/browse")
      refute html =~ beef.title

      html = view |> element("button[phx-click='toggle_diet_mode']") |> render_click()
      assert html =~ beef.title
    end
  end

  # ──────────────────────────────────────────────────────────────────────────
  # Pagination (load-more)
  # ──────────────────────────────────────────────────────────────────────────

  describe "load-more" do
    setup [:register_and_log_in_user]

    test "load-more adds more recipes to the stream", %{conn: conn, user: user} do
      complete_onboarding(user)
      # Create enough recipes to need pagination (page size is typically 12-20)
      # We just verify the event doesn't crash and returns a valid render
      for i <- 1..5, do: recipe_fixture(user, %{title: "Load More Recipe #{i}"})

      {:ok, view, _html} = live(conn, ~p"/browse")
      html = render_hook(view, "load-more", %{})
      assert html =~ "Recipes worth saving"
    end

    test "data-page attribute increments after load-more", %{conn: conn, user: user} do
      complete_onboarding(user)
      for i <- 1..5, do: recipe_fixture(user, %{title: "Page Recipe #{i}"})

      {:ok, view, _html} = live(conn, ~p"/browse")
      assert view |> element("#recipes_container") |> render() =~ "data-page=\"1\""

      render_hook(view, "load-more", %{})
      assert view |> element("#recipes_container") |> render() =~ "data-page=\"2\""
    end
  end

  # ──────────────────────────────────────────────────────────────────────────
  # Search form validation (validate event)
  # ──────────────────────────────────────────────────────────────────────────

  describe "search form validation" do
    setup [:register_and_log_in_user]

    test "validate event does not crash and updates changeset", %{conn: conn, user: user} do
      complete_onboarding(user)
      {:ok, view, _html} = live(conn, ~p"/browse")

      html =
        view
        |> form(".form-search", recipe_search_item: %{query_string: "pasta"})
        |> render_change()

      assert html =~ "Recipes worth saving"
    end
  end

  # ──────────────────────────────────────────────────────────────────────────
  # Page title / SEO assigns
  # ──────────────────────────────────────────────────────────────────────────

  describe "page titles" do
    setup [:register_and_log_in_user]

    test "default browse has generic page title", %{conn: conn, user: user} do
      complete_onboarding(user)
      {:ok, view, _html} = live(conn, ~p"/browse")
      assert page_title(view) =~ "Browse Recipes"
    end

    test "query search sets title to the query string", %{conn: conn, user: user} do
      complete_onboarding(user)
      {:ok, view, _html} = live(conn, ~p"/search/pasta")
      assert page_title(view) =~ "pasta"
    end

    test "hashtag search sets title with the hashtag", %{conn: conn, user: user} do
      complete_onboarding(user)
      {:ok, view, _html} = live(conn, ~p"/search/hashtag/vegan")
      assert page_title(view) =~ "vegan"
    end
  end

  # ──────────────────────────────────────────────────────────────────────────
  # Recipe-detail SEO (disconnected render — what crawlers see)
  #
  # These assert on `get/2` (the static HTTP render that includes the root
  # layout `<head>`), not `live/2` (which only returns the LiveView body). The
  # whole SEO story hinges on the LiveView's socket assigns reaching
  # `@conn.assigns` on that render, so this is the regression guard for it.
  # ──────────────────────────────────────────────────────────────────────────
  describe "recipe detail SEO" do
    test "a recipe with no ingredients is noindex and left out of the sitemap", %{conn: conn} do
      user = user_fixture()
      empty = recipe_fixture(user)
      kept = recipe_fixture(user)

      Mehungry.Repo.delete_all(
        from(ri in Mehungry.Food.RecipeIngredient, where: ri.recipe_id == ^empty.id)
      )

      Mehungry.Food.invalidate_recipe_cache(empty.id)

      html = conn |> get(~p"/browse/#{empty.id}") |> html_response(200)
      assert html =~ ~s(<meta name="robots" content="noindex)
      refute html =~ ~s("recipeIngredient")

      sitemap = build_conn() |> get("/sitemap.xml") |> response(200)
      refute sitemap =~ "/en/browse/#{empty.id}<"
      assert sitemap =~ "/en/browse/#{kept.id}<"
    end

    test "the recipe title is the page's only <h1>", %{conn: conn} do
      recipe = recipe_fixture(user_fixture())

      for path <- [~p"/en/browse/#{recipe.id}", ~p"/en/home/#{recipe.id}"] do
        html = conn |> get(path) |> html_response(200)
        h1s = html |> Floki.parse_document!() |> Floki.find("h1")

        assert length(h1s) == 1, "expected one <h1> on #{path}, got #{length(h1s)}"
        assert Floki.text(h1s) =~ recipe.title
      end

      # The list page keeps its own heading as the <h1>.
      list = conn |> get(~p"/en/browse") |> html_response(200)
      assert list |> Floki.parse_document!() |> Floki.find("h1") |> Floki.text() =~
               "Recipes worth saving"
    end

    test "a recipe landing page shows the recipe without JavaScript", %{conn: conn} do
      recipe = recipe_fixture(user_fixture())

      for path <- [~p"/en/browse/#{recipe.id}", ~p"/en/home/#{recipe.id}"] do
        doc = conn |> get(path) |> html_response(200) |> Floki.parse_document!()

        for selector <- ["#recipe_details_modal", "#recipe_details_modal-container"] do
          [class] = Floki.attribute(doc, selector, "class")
          refute "hidden" in String.split(class), "#{selector} is hidden on #{path}"
        end
      end
    end

    test "a recipe opened from the list still starts hidden for its entrance", %{conn: conn} do
      recipe = recipe_fixture(user_fixture())

      {:ok, view, _html} = live(conn, ~p"/en/browse")
      html = render_patch(view, ~p"/en/browse/#{recipe.id}")

      [class] = html |> Floki.parse_document!() |> Floki.attribute("#recipe_details_modal", "class")
      assert "hidden" in String.split(class)
    end

    test "schema author is the person named in the page byline", %{conn: conn} do
      # Email signups have no name: the byline shows the email handle, and the
      # structured data must name the same person, not the organisation.
      user = user_fixture()
      {:ok, user} = user |> Ecto.Changeset.change(name: nil) |> Mehungry.Repo.update()
      recipe = recipe_fixture(user, %{author: nil})
      byline = MehungryWeb.UserDisplay.display_name(user)

      html = conn |> get(~p"/en/browse/#{recipe.id}") |> html_response(200)

      assert html =~ ~s("author":{"@type":"Person","name":"#{byline}")
      assert html =~ "/en/profile/#{user.id}"
      refute html =~ ~s("author":{"@id")
    end

    test "ingredient names follow the page language, not the recipe's", %{conn: conn} do
      # A Greek-authored recipe: its English page lists English ingredient
      # names, its Greek page the Greek ones.
      if is_nil(Mehungry.Languages.get_language_by_name("el")),
        do: {:ok, _} = Mehungry.Languages.create_language(%{name: "el"})

      ingredient = ingredient_fixture(%{name: "Aubergine test"})
      mu = measurement_unit_fixture()

      recipe =
        recipe_fixture(user_fixture(), %{
          language_name: "el",
          recipe_ingredients: [
            %{ingredient_id: ingredient.id, measurement_unit_id: mu.id, quantity: 2}
          ]
        })

      {:ok, _} = Food.upsert_ingredient_translation(ingredient.id, "el", "Μελιτζάνα")
      Food.invalidate_recipe_cache(recipe.id)

      en = conn |> get(~p"/en/browse/#{recipe.id}") |> html_response(200)
      assert en =~ "Aubergine test"
      refute en =~ "Μελιτζάνα"

      el = conn |> get(~p"/el/browse/#{recipe.id}") |> html_response(200)
      assert el =~ "Μελιτζάνα"
    end

    test "/browse/:id emits Recipe JSON-LD + meta for anonymous crawlers", %{conn: conn} do
      user = user_fixture()
      recipe = recipe_fixture(user)

      html = conn |> get(~p"/browse/#{recipe.id}") |> html_response(200)

      # Structured data: a schema.org Recipe block with the real data.
      assert html =~ "application/ld+json"
      assert html =~ ~s("@type":"Recipe")
      assert html =~ ~s("recipeIngredient")
      assert html =~ ~s("recipeYield":"4 servings")

      # Dynamic meta description + indexable canonical pointing at /browse/:id.
      assert html =~ "Full nutrition facts on M3Hungry."
      assert html =~ ~s(rel="canonical")
      assert html =~ "/browse/#{recipe.id}"
      assert html =~ ~s(<meta name="robots" content="index, follow")
      assert html =~ recipe.title
    end

    # Security worklist S1-02: user text inside a JSON-LD <script> block must not
    # be able to close the block and start a script of its own.
    test "/browse/:id JSON-LD cannot be broken out of by a recipe title", %{conn: conn} do
      payload = "Pie</script><script>alert(1)</script>"
      recipe = recipe_fixture(user_fixture(), %{title: payload})

      html = conn |> get(~p"/browse/#{recipe.id}") |> html_response(200)

      assert html =~ "application/ld+json"
      refute html =~ "</script><script>alert(1)"
    end

    test "/home/:id canonicalizes to /browse/:id and emits the same JSON-LD", %{conn: conn} do
      user = user_fixture()
      recipe = recipe_fixture(user)

      html = conn |> get(~p"/home/#{recipe.id}") |> html_response(200)

      # Full structured data now renders on the /home variant too (was missing).
      assert html =~ ~s("@type":"Recipe")
      assert html =~ "Full nutrition facts on M3Hungry."

      # Canonical consolidates the duplicate URL back to /browse/:id — never /home.
      assert html =~ ~s(<link rel="canonical" href="https://www.m3hungry.com)
      assert html =~ "/browse/#{recipe.id}"
      refute html =~ ~s(rel="canonical" href="https://www.m3hungry.com/en/home/#{recipe.id}")
    end

    test "a non-absolute image_url degrades to the default OG card, never a broken URL",
         %{conn: conn} do
      user = user_fixture()
      # A half-failed upload can leave a raw object key / tmp path (no scheme or
      # host) in image_url. It must never be emitted as an og:image or JSON-LD
      # "image" — it would resolve against the page path and 404.
      recipe = recipe_fixture(user, %{image_url: "recipe_images/tmp/broken.jpg"})

      html = conn |> get(~p"/browse/#{recipe.id}") |> html_response(200)

      # Falls back to the default OG card instead of the broken path.
      assert html =~ "/images/og-default.png"
      refute html =~ "recipe_images/tmp/broken.jpg"
      # JSON-LD omits the image entirely rather than asserting a dead URL.
      refute html =~ ~s("image":"recipe_images)
    end

    test "a missing recipe returns 404, not a 302 to /home", %{conn: conn} do
      # Deleted/never-existed recipes must 404 (not soft-404 via redirect to the
      # homepage, which wastes crawl budget and can suppress /browse/:id).
      assert_error_sent(404, fn -> get(conn, ~p"/browse/999999") end)
    end
  end
end
