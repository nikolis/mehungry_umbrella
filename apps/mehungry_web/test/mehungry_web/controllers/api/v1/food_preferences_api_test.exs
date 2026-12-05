defmodule MehungryWeb.Api.V1.FoodPreferencesApiTest do
  @moduledoc "Spec §7: food preferences, allergens, fasting and kitchen over /api/v1."
  use MehungryWeb.ConnCase

  alias Mehungry.Accounts
  alias Mehungry.Food.PreferenceFoods

  setup :register_and_log_in_api_user

  defp food(label), do: Enum.find(PreferenceFoods.list_active(), &(&1.label_en == label))

  test "options list allergens, fasting, kitchen and the grouped foods" do
    conn = get(Phoenix.ConnTest.build_conn(), ~p"/api/v1/preferences/options")
    data = json_response(conn, 200)["data"]

    assert length(data["allergens"]) == 14
    assert Enum.any?(data["food_intolerances"], &(&1["key"] == "lactose"))
    assert Enum.map(data["fasting"], & &1["key"]) == ~w(none wed_fri periods all)
    assert data["food_levels"] == ~w(love try never)

    assert [%{"key" => "proteins", "foods" => [%{"id" => _, "label" => _, "emoji" => _} | _]} | _] =
             data["food_groups"]

    # The older lactose-only list stays for older app builds.
    assert [%{"key" => "lactose"}] = data["intolerances"]
  end

  test "PUT saves safety, kitchen and foods; GET /me reports completeness", %{
    conn: conn,
    user: user
  } do
    eggs = food("Eggs")
    fish = food("Fish")

    me = conn |> get(~p"/api/v1/me") |> json_response(200)
    refute me["data"]["food_preferences_complete"]

    conn =
      put(conn, ~p"/api/v1/me/preferences", %{
        "allergens" => ["sesame"],
        "food_intolerances" => ["lactose", "histamine"],
        "fasting" => "periods",
        "cooking_time" => "normal",
        "budget" => "flexible",
        "who_cooks" => "family",
        "food_preferences" => [
          %{"id" => eggs.id, "level" => "love"},
          %{"id" => fish.id, "level" => "never"}
        ]
      })

    data = json_response(conn, 200)["data"]
    assert data["allergens"] == ["sesame"]
    assert data["food_intolerances"] == ["lactose", "histamine"]
    assert data["intolerances"] == ["lactose"]
    assert data["fasting"] == "periods"
    assert data["who_cooks"] == "family"
    assert data["food_preferences_complete"]

    assert Enum.sort_by(data["food_preferences"], & &1["id"]) ==
             Enum.sort_by(
               [%{"id" => eggs.id, "level" => "love"}, %{"id" => fish.id, "level" => "never"}],
               & &1["id"]
             )

    assert Accounts.food_preferences_complete?(user.id)
    me = conn |> get(~p"/api/v1/me") |> json_response(200)
    assert me["data"]["food_preferences_complete"]
  end

  test "an older client's lactose-only intolerances keep the food intolerances in step", %{
    conn: conn,
    user: user
  } do
    {:ok, _} = Accounts.update_food_safety(user.id, %{"intolerances" => ["histamine"]})
    conn = put(conn, ~p"/api/v1/me/preferences", %{"intolerances" => ["lactose"]})
    assert json_response(conn, 200)["data"]["food_intolerances"] == ["histamine", "lactose"]
  end

  test "rejects an unknown allergen", %{conn: conn} do
    conn = put(conn, ~p"/api/v1/me/preferences", %{"allergens" => ["bananas"]})
    assert json_response(conn, 422)
  end

  # The "Absolutely not" restriction the diet rules use is seed data, not in
  # the test database.
  defp seed_absolutely_not do
    {:ok, _} =
      Mehungry.Users.create_user_restriction_type(%{
        title: "Absolutely not",
        alias: "Absolutely not"
      })

    Mehungry.ReferenceCache.clear()
  end

  test "a diet or lactose change over the API rebuilds the category rules like the web", %{
    conn: conn,
    user: user
  } do
    seed_absolutely_not()
    put(conn, ~p"/api/v1/me/preferences", %{"diet" => "vegan"}) |> json_response(200)

    rules = fn ->
      Accounts.get_user_profile_by_user_id(user.id).user_category_rules
      |> Enum.map(& &1.category_id)
      |> Enum.sort()
    end

    expected =
      Accounts.diet_category_rules(user.id, "vegan", false)
      |> Enum.map(& &1["category_id"])
      |> Enum.sort()

    assert expected != []
    assert rules.() == expected

    put(conn, ~p"/api/v1/me/preferences", %{"diet" => "omnivore"}) |> json_response(200)
    assert rules.() == []

    put(conn, ~p"/api/v1/me/preferences", %{"food_intolerances" => ["lactose"]})
    |> json_response(200)

    assert rules.() ==
             Accounts.diet_category_rules(user.id, "omnivore", true)
             |> Enum.map(& &1["category_id"])
             |> Enum.sort()
  end
end
