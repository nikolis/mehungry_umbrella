defmodule MehungryWeb.Api.V1.MealTest do
  use MehungryWeb.ConnCase, async: true
  use Oban.Testing, repo: Mehungry.Repo

  import Ecto.Query

  alias Mehungry.FoodFixtures

  setup :register_and_log_in_api_user

  test "create, list in range, then delete a meal", %{conn: conn, user: user} do
    recipe = FoodFixtures.recipe_fixture(user)

    body = %{
      "date" => "2026-08-12",
      "meal_type" => "dinner",
      "recipe_user_meals" => [%{"recipe_id" => recipe.id, "servings" => 2}]
    }

    created = conn |> post(~p"/api/v1/meals", body) |> json_response(201)

    assert %{"data" => %{"id" => meal_id, "meal_type" => "dinner", "recipes" => recipes}} =
             created

    assert [%{"recipe_id" => rid, "servings" => 2}] = recipes
    assert rid == recipe.id

    listed = conn |> get(~p"/api/v1/meals?start=2026-08-10&end=2026-08-16") |> json_response(200)
    assert %{"data" => %{"days" => days, "meal_type_vocabulary" => vocab}} = listed
    assert Enum.any?(days, fn d -> d["date"] == "2026-08-12" end)
    assert Enum.any?(vocab, &(&1["key"] == "dinner"))

    assert conn |> delete(~p"/api/v1/meals/#{meal_id}") |> response(204)
  end

  test "half a portion round-trips: servings 0.5 on create and on update", %{
    conn: conn,
    user: user
  } do
    recipe = FoodFixtures.recipe_fixture(user)

    body = %{
      "date" => "2026-08-12",
      "meal_type" => "lunch",
      "recipe_user_meals" => [%{"recipe_id" => recipe.id, "servings" => 0.5}]
    }

    %{"data" => %{"id" => id, "recipes" => [%{"servings" => 0.5}]}} =
      conn |> post(~p"/api/v1/meals", body) |> json_response(201)

    # The app sends back what it read (no cooking_portions): must not 422.
    update = %{"recipe_user_meals" => [%{"recipe_id" => recipe.id, "servings" => 1.5}]}

    assert %{"data" => %{"recipes" => [%{"servings" => 1.5}]}} =
             conn |> put(~p"/api/v1/meals/#{id}", update) |> json_response(200)

    # Raising what is eaten raises what is cooked (rounded up to whole).
    [rum] =
      Mehungry.Repo.all(from(r in Mehungry.History.RecipeUserMeal, where: r.user_meal_id == ^id))

    assert rum.cooking_portions == 2
  end

  test "a leftover dinner (an AI plan's cooking: false row) is flagged leftover", %{
    conn: conn,
    user: user
  } do
    recipe = FoodFixtures.recipe_fixture(user)

    {:ok, [_, _], 0} =
      Mehungry.AI.MealPlanGenerator.persist_entries_to_calendar(
        [
          %{
            day_index: 1,
            meal_type: "lunch",
            items: [%{recipe_id: recipe.id, part: "main", cooking_portions: 2, servings: 1}]
          },
          %{
            day_index: 1,
            meal_type: "dinner",
            items: [
              %{
                recipe_id: recipe.id,
                part: "main",
                leftover: true,
                cooking_portions: 0,
                servings: 1
              }
            ]
          }
        ],
        user.id,
        ~D[2026-08-10]
      )

    %{"data" => %{"days" => days}} =
      conn |> get(~p"/api/v1/meals?start=2026-08-10&end=2026-08-10") |> json_response(200)

    by_type =
      for d <- days, m <- d["meals"], into: %{}, do: {m["meal_type"], hd(m["recipes"])}

    assert %{"leftover" => false} = by_type["lunch"]
    assert %{"leftover" => true, "servings" => 1, "consumed" => false} = by_type["dinner"]
  end

  test "update a recipe meal's servings via the mobile edit body", %{conn: conn, user: user} do
    recipe = FoodFixtures.recipe_fixture(user)

    created =
      conn
      |> post(~p"/api/v1/meals", %{
        "date" => "2026-08-12",
        "meal_type" => "dinner",
        "recipe_user_meals" => [%{"recipe_id" => recipe.id, "servings" => 2}]
      })
      |> json_response(201)

    %{"data" => %{"id" => meal_id}} = created

    # Mirrors the mobile RecordDetailModal edit: PUT replaces the whole meal and
    # carries empty ingredient/free-food arrays. Regression — the update fetch
    # didn't preload free_food_user_meals, so the changeset's
    # `cast_assoc(:free_food_user_meals, on_replace: :delete)` raised on the
    # NotLoaded association and the edit 500'd.
    update_body = %{
      "date" => "2026-08-12",
      "meal_type" => "dinner",
      "title" => "Dinner",
      "recipe_user_meals" => [%{"recipe_id" => recipe.id, "servings" => 3}],
      "ingredient_user_meals" => [],
      "free_food_user_meals" => []
    }

    updated = conn |> put(~p"/api/v1/meals/#{meal_id}", update_body) |> json_response(200)
    assert %{"data" => %{"recipes" => [%{"recipe_id" => rid, "servings" => 3}]}} = updated
    assert rid == recipe.id
  end

  test "update a meal that has been consumed does not 500", %{conn: conn, user: user} do
    recipe = FoodFixtures.recipe_fixture(user, %{servings: 4})

    created =
      conn
      |> post(~p"/api/v1/meals", %{
        "date" => "2026-08-12",
        "meal_type" => "dinner",
        "recipe_user_meals" => [%{"recipe_id" => recipe.id, "servings" => 4}]
      })
      |> json_response(201)

    %{"data" => %{"id" => meal_id}} = created

    # Record a consume against the meal's recipe_user_meal (mirrors tapping
    # "I ate this" in the app). This creates a history_consume_recipe_user_meals
    # row FK'd to the recipe_user_meal.
    rum =
      Mehungry.Repo.get_by!(Mehungry.History.RecipeUserMeal, user_meal_id: meal_id)

    Mehungry.Repo.insert!(%Mehungry.History.ConsumeRecipeUserMeal{
      recipe_user_meal_id: rum.id,
      user_meal_id: meal_id,
      consume_portions: 1.0
    })

    # Now edit the meal. The mobile body replaces recipe_user_meals wholesale
    # (no child id), so on_replace: :delete would delete the consumed
    # recipe_user_meal and violate the consume row's FK -> 500 regression.
    update_body = %{
      "date" => "2026-08-12",
      "meal_type" => "dinner",
      "title" => "Dinner",
      "recipe_user_meals" => [%{"recipe_id" => recipe.id, "servings" => 3}],
      "ingredient_user_meals" => [],
      "free_food_user_meals" => []
    }

    updated = conn |> put(~p"/api/v1/meals/#{meal_id}", update_body) |> json_response(200)
    assert %{"data" => %{"recipes" => [%{"recipe_id" => rid}]}} = updated
    assert rid == recipe.id
  end

  test "consume tick toggles a recipe's consumed flag from just {recipe_id}", %{
    conn: conn,
    user: user
  } do
    recipe = FoodFixtures.recipe_fixture(user)

    created =
      conn
      |> post(~p"/api/v1/meals", %{
        "date" => "2026-08-12",
        "meal_type" => "dinner",
        "recipe_user_meals" => [%{"recipe_id" => recipe.id, "servings" => 2}]
      })
      |> json_response(201)

    # Regression: the calendar serializer must load consume rows per recipe, so a
    # freshly-planned recipe reads consumed:false (not NotLoaded → always false).
    assert %{"data" => %{"id" => meal_id, "recipes" => [%{"consumed" => false}]}} = created

    # The mobile tick posts ONLY {recipe_id} (the serialized recipe has no
    # recipe_user_meal_id). Regression: the server used to ignore recipe_id and
    # write an empty consume list, so the tick never registered.
    consumed =
      conn
      |> post(~p"/api/v1/meals/#{meal_id}/consume", %{"recipe_id" => recipe.id})
      |> json_response(200)

    assert %{"data" => %{"recipes" => [%{"recipe_id" => rid, "consumed" => true}]}} = consumed
    assert rid == recipe.id

    # GET /meals (where the calendar actually reads consumed) reflects it too.
    listed = conn |> get(~p"/api/v1/meals?start=2026-08-10&end=2026-08-16") |> json_response(200)
    day = Enum.find(listed["data"]["days"], &(&1["date"] == "2026-08-12"))
    assert [%{"consumed" => true}] = hd(day["meals"])["recipes"]

    # Tapping again toggles it back off.
    unconsumed =
      conn
      |> post(~p"/api/v1/meals/#{meal_id}/consume", %{"recipe_id" => recipe.id})
      |> json_response(200)

    assert %{"data" => %{"recipes" => [%{"consumed" => false}]}} = unconsumed
  end

  test "consume 404s when the meal has no such recipe", %{conn: conn, user: user} do
    recipe = FoodFixtures.recipe_fixture(user)

    %{"data" => %{"id" => meal_id}} =
      conn
      |> post(~p"/api/v1/meals", %{
        "date" => "2026-08-12",
        "meal_type" => "dinner",
        "recipe_user_meals" => [%{"recipe_id" => recipe.id, "servings" => 1}]
      })
      |> json_response(201)

    assert conn
           |> post(~p"/api/v1/meals/#{meal_id}/consume", %{"recipe_id" => recipe.id + 9999})
           |> json_response(404)
  end

  test "create an unsorted (nil meal_type) meal", %{conn: conn} do
    body = %{"date" => "2026-08-12", "meal_type" => nil, "title" => "Snacks"}
    created = conn |> post(~p"/api/v1/meals", body) |> json_response(201)
    assert %{"data" => %{"meal_type" => nil, "title" => "Snacks"}} = created
  end

  test "GET /meals requires start and end", %{conn: conn} do
    assert conn |> get(~p"/api/v1/meals") |> json_response(400)
  end

  test "day nutrition returns an envelope", %{conn: conn} do
    assert %{"data" => %{"date" => "2026-08-12", "nutrition" => _}} =
             conn |> get(~p"/api/v1/meals/day/2026-08-12/nutrition") |> json_response(200)
  end

  test "day nutrition aggregates a logged recipe meal, scaled to consumed portions", %{
    conn: conn,
    user: user
  } do
    recipe =
      FoodFixtures.recipe_fixture(user, %{
        servings: 4,
        nutrients: %{"Energy" => %{"amount" => 200.0, "unit" => "kcal"}}
      })

    body = %{
      "date" => "2026-08-12",
      "meal_type" => "dinner",
      "recipe_user_meals" => [%{"recipe_id" => recipe.id, "servings" => 2}]
    }

    assert conn |> post(~p"/api/v1/meals", body) |> json_response(201)

    assert %{"data" => %{"nutrition" => nutrition}} =
             conn |> get(~p"/api/v1/meals/day/2026-08-12/nutrition") |> json_response(200)

    # 2 of 4 servings consumed → half the recipe's 200 kcal.
    assert %{"Energy" => %{"amount" => 100.0}} = nutrition
  end

  test "day nutrition localizes nutrient names to the request locale", %{conn: conn, user: user} do
    recipe =
      FoodFixtures.recipe_fixture(user, %{
        servings: 1,
        nutrients: %{"Energy" => %{"name" => "Energy", "amount" => 200.0, "unit" => "kcal"}}
      })

    body = %{
      "date" => "2026-08-12",
      "meal_type" => "dinner",
      "recipe_user_meals" => [%{"recipe_id" => recipe.id, "servings" => 1}]
    }

    assert conn |> post(~p"/api/v1/meals", body) |> json_response(201)

    # English (default): canonical English key.
    assert %{"data" => %{"nutrition" => %{"Energy" => _}}} =
             conn |> get(~p"/api/v1/meals/day/2026-08-12/nutrition") |> json_response(200)

    # ?lang=el: the key and node name are the Greek display label.
    assert %{"data" => %{"nutrition" => el_nutrition}} =
             conn |> get(~p"/api/v1/meals/day/2026-08-12/nutrition?lang=el") |> json_response(200)

    assert %{"Ενέργεια" => %{"name" => "Ενέργεια"}} = el_nutrition
    refute Map.has_key?(el_nutrition, "Energy")

    # `canonical_name` stays English in every locale, so a client can identify a
    # nutrient without matching on the translated display name.
    assert el_nutrition["Ενέργεια"]["canonical_name"] == "Energy"

    assert %{"data" => %{"nutrition" => %{"Energy" => %{"canonical_name" => "Energy"}}}} =
             conn |> get(~p"/api/v1/meals/day/2026-08-12/nutrition") |> json_response(200)
  end

  describe "free food (arbitrary) entries" do
    @per_100g [
      %{"name" => "Energy", "unit" => "kcal", "amount" => 250},
      %{"name" => "Protein", "unit" => "g", "amount" => 12}
    ]

    test "grams mode: logs, round-trips, and scales into the day nutrition", %{conn: conn} do
      body = %{
        "date" => "2026-08-12",
        "meal_type" => "dinner",
        "free_food_user_meals" => [
          %{"name" => "Big Mac", "nutrients_per_100g" => @per_100g, "grams" => 250}
        ]
      }

      created = conn |> post(~p"/api/v1/meals", body) |> json_response(201)
      assert %{"data" => %{"free_foods" => [ff]}} = created
      assert %{"name" => "Big Mac", "grams" => 250.0, "nutrients_per_100g" => returned} = ff
      assert Enum.any?(returned, &(&1["name"] == "Energy" and &1["amount"] == 250))

      assert %{"data" => %{"nutrition" => nutrition}} =
               conn |> get(~p"/api/v1/meals/day/2026-08-12/nutrition") |> json_response(200)

      # 250 kcal/100g × 250 g / 100 = 625 kcal; 12 g/100g × 2.5 = 30 g protein.
      assert %{"Energy" => %{"amount" => 625.0}, "Protein" => %{"amount" => 30.0}} = nutrition
    end

    test "meals carry a per-meal nutrition_summary (energy + macros) in every payload", %{
      conn: conn
    } do
      body = %{
        "date" => "2026-08-12",
        "meal_type" => "dinner",
        "free_food_user_meals" => [
          %{
            "name" => "Test Food",
            "nutrients_per_100g" => [
              %{"name" => "Energy", "unit" => "kcal", "amount" => 250},
              %{"name" => "Protein", "unit" => "g", "amount" => 12},
              %{"name" => "Carbohydrate", "unit" => "g", "amount" => 30},
              %{"name" => "Fat", "unit" => "g", "amount" => 10}
            ],
            "grams" => 200
          }
        ]
      }

      # The create response (MealJSON.meal/1) carries the summary; 200 g = ×2.
      created = conn |> post(~p"/api/v1/meals", body) |> json_response(201)
      assert %{"data" => %{"nutrition_summary" => summary}} = created
      assert %{"energy" => 500, "protein" => 24.0, "carbs" => 60.0, "fat" => 20.0} = summary

      # The week range (the calendar overview's source) carries it per meal too —
      # this is the surface that previously read zeros.
      listed =
        conn |> get(~p"/api/v1/meals?start=2026-08-10&end=2026-08-16") |> json_response(200)

      meal =
        listed["data"]["days"]
        |> Enum.flat_map(& &1["meals"])
        |> Enum.find(&(&1["id"] == created["data"]["id"]))

      assert %{"energy" => 500, "protein" => 24.0, "carbs" => 60.0, "fat" => 20.0} =
               meal["nutrition_summary"]
    end

    test "portion mode: resolves grams = portion_grams × portions", %{conn: conn} do
      body = %{
        "date" => "2026-08-12",
        "meal_type" => "lunch",
        "free_food_user_meals" => [
          %{
            "name" => "Souvlaki",
            "nutrients_per_100g" => @per_100g,
            "portion_name" => "stick",
            "portion_grams" => 150,
            "portions" => 2
          }
        ]
      }

      created = conn |> post(~p"/api/v1/meals", body) |> json_response(201)
      assert %{"data" => %{"free_foods" => [ff]}} = created
      assert %{"grams" => 300.0, "portion_name" => "stick", "portions" => 2.0} = ff

      assert %{"data" => %{"nutrition" => nutrition}} =
               conn |> get(~p"/api/v1/meals/day/2026-08-12/nutrition") |> json_response(200)

      # 250 kcal/100g × 300 g / 100 = 750 kcal.
      assert %{"Energy" => %{"amount" => 750.0}} = nutrition
    end

    test "is isolated — creates no Recipe or Ingredient rows", %{conn: conn} do
      recipes_before = Mehungry.Repo.aggregate(Mehungry.Food.Recipe, :count)
      ingredients_before = Mehungry.Repo.aggregate(Mehungry.Food.Ingredient, :count)

      body = %{
        "date" => "2026-08-12",
        "meal_type" => "dinner",
        "free_food_user_meals" => [
          %{"name" => "Mystery snack", "nutrients_per_100g" => @per_100g, "grams" => 100}
        ]
      }

      assert conn |> post(~p"/api/v1/meals", body) |> json_response(201)

      assert Mehungry.Repo.aggregate(Mehungry.Food.Recipe, :count) == recipes_before
      assert Mehungry.Repo.aggregate(Mehungry.Food.Ingredient, :count) == ingredients_before
    end

    test "rejects an entry with no grams and no portion pair", %{conn: conn} do
      body = %{
        "date" => "2026-08-12",
        "meal_type" => "dinner",
        "free_food_user_meals" => [
          %{"name" => "No amount", "nutrients_per_100g" => @per_100g}
        ]
      }

      assert conn |> post(~p"/api/v1/meals", body) |> json_response(422)
    end
  end

  test "deleting another user's meal 404s", %{conn: conn} do
    other = Mehungry.AccountsFixtures.user_fixture()
    recipe = FoodFixtures.recipe_fixture(other)

    {:ok, meal} =
      Mehungry.History.create_user_meal(%{
        "user_id" => other.id,
        "title" => "Theirs",
        "meal_type" => "lunch",
        "start_dt" => ~N[2026-08-12 13:00:00],
        "end_dt" => ~N[2026-08-12 13:30:00],
        "recipe_user_meals" => [
          %{"recipe_id" => recipe.id, "consume_portions" => 1, "cooking_portions" => 1}
        ]
      })

    assert conn |> delete(~p"/api/v1/meals/#{meal.id}") |> json_response(404)
  end

  describe "plan-with-ai" do
    test "403 upgrade when out of quota (free tier, trial used up)", %{conn: conn, user: user} do
      for _ <- 1..Mehungry.Subscriptions.free_trial_meal_plans(),
          do: Mehungry.Subscriptions.record_usage(user.id, "meal_plan")

      conn = post(conn, ~p"/api/v1/meals/plan-with-ai", %{"start" => "2026-08-11", "days" => 5})
      assert %{"errors" => %{"upgrade" => true}} = json_response(conn, 403)
    end

    test "202 + job id when quota available, then poll", %{conn: conn, user: user} do
      {:ok, _sub} = Mehungry.Subscriptions.upsert_subscription(user.id, %{tier: "m3hungry_plus"})

      accepted =
        conn
        |> post(~p"/api/v1/meals/plan-with-ai", %{
          "start" => "2026-08-11",
          "days" => 5,
          "notes" => "high protein"
        })
        |> json_response(202)

      assert %{"data" => %{"job_id" => job_id, "status" => "queued"}} = accepted

      polled = conn |> get(~p"/api/v1/meals/plan-with-ai/#{job_id}") |> json_response(200)
      assert %{"data" => %{"job_id" => ^job_id, "status" => "queued"}} = polled

      # A client is waiting on this, so it runs on its own queue — never behind
      # batch work on :ai_agents.
      assert_enqueued(
        worker: MehungryWeb.Api.MealPlanWorker,
        queue: :ai_interactive,
        args: %{"job_id" => job_id}
      )
    end

    test "existing_meals picks the mode; anything else falls back to fill_gaps", %{
      conn: conn,
      user: user
    } do
      {:ok, _sub} = Mehungry.Subscriptions.upsert_subscription(user.id, %{tier: "m3hungry_plus"})

      %{"data" => %{"job_id" => replace_id}} =
        conn
        |> post(~p"/api/v1/meals/plan-with-ai", %{"existing_meals" => "replace_week"})
        |> json_response(202)

      %{"data" => %{"job_id" => default_id}} =
        conn |> post(~p"/api/v1/meals/plan-with-ai", %{}) |> json_response(202)

      %{"data" => %{"job_id" => junk_id}} =
        conn
        |> post(~p"/api/v1/meals/plan-with-ai", %{"existing_meals" => "wipe"})
        |> json_response(202)

      assert Mehungry.MealPlanJobs.get_job(replace_id).mode == "replace_week"
      assert Mehungry.MealPlanJobs.get_job(default_id).mode == "fill_gaps"
      assert Mehungry.MealPlanJobs.get_job(junk_id).mode == "fill_gaps"
    end

    test "polling a job orphaned in generating resolves to error", %{conn: conn, user: user} do
      {:ok, job} = Mehungry.MealPlanJobs.create_job(%{user_id: user.id, status: "generating"})

      stale = NaiveDateTime.add(NaiveDateTime.utc_now(), -3600) |> NaiveDateTime.truncate(:second)

      Mehungry.Repo.update_all(
        from(j in Mehungry.MealPlanJobs.MealPlanJob, where: j.id == ^job.id),
        set: [updated_at: stale]
      )

      polled = conn |> get(~p"/api/v1/meals/plan-with-ai/#{job.id}") |> json_response(200)
      assert %{"data" => %{"status" => "error", "error" => "generation timed out"}} = polled
    end

    test "polling another user's job 404s", %{conn: conn} do
      other = Mehungry.AccountsFixtures.user_fixture()
      {:ok, job} = Mehungry.MealPlanJobs.create_job(%{user_id: other.id, status: "queued"})
      assert conn |> get(~p"/api/v1/meals/plan-with-ai/#{job.id}") |> json_response(404)
    end
  end

  test "opening a week marks the nutritionist's approved draft for it as seen (5-J)", %{
    conn: conn,
    user: user
  } do
    pro = Mehungry.AccountsFixtures.user_fixture()
    week = Date.beginning_of_week(Date.utc_today())

    draft =
      Mehungry.Repo.insert!(%Mehungry.Professionals.PlanDraft{
        professional_id: pro.id,
        client_id: user.id,
        start_date: week,
        status: "approved",
        approved_at: DateTime.utc_now() |> DateTime.truncate(:second),
        entries: []
      })

    get(
      conn,
      "/api/v1/meals?start=#{Date.to_iso8601(week)}&end=#{Date.to_iso8601(Date.add(week, 6))}"
    )

    assert Mehungry.Repo.reload!(draft).client_seen_at
  end
end
