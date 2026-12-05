defmodule Mehungry.Accounts.FoodPreferencesTest do
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures

  alias Mehungry.Accounts
  alias Mehungry.Food.PreferenceFoods

  defp food(label), do: Enum.find(PreferenceFoods.list_active(), &(&1.label_en == label))

  test "the seeded list has foods in every group, each with match terms" do
    grouped = PreferenceFoods.grouped_active()
    assert Enum.map(grouped, &elem(&1, 0)) == PreferenceFoods.groups()

    eggs = food("Eggs")
    assert eggs.label_el == "Αυγά"
    assert "egg" in eggs.match_terms
    assert "olive oil" in food("Olive oil").match_terms
  end

  test "a new person has an empty, incomplete summary" do
    user = user_fixture()
    summary = Accounts.food_preferences_summary(user.id)

    assert summary.love == [] and summary.never == []
    assert summary.fasting == "none"
    refute summary.complete?
    refute Accounts.food_preferences_complete?(user.id)
  end

  test "set_food_preference sets, changes and clears one food, and marks complete" do
    user = user_fixture()
    eggs = food("Eggs")

    assert :ok = Accounts.set_food_preference(user.id, eggs.id, "love")
    assert Accounts.food_preference_levels(user.id) == %{eggs.id => "love"}
    assert Accounts.food_preferences_complete?(user.id)

    assert :ok = Accounts.set_food_preference(user.id, eggs.id, "never")
    assert Accounts.food_preference_levels(user.id) == %{eggs.id => "never"}

    assert :ok = Accounts.set_food_preference(user.id, eggs.id, "fine")
    assert Accounts.food_preference_levels(user.id) == %{}
    # No food marked any more: the nudge comes back.
    refute Accounts.food_preferences_complete?(user.id)
  end

  test "put_food_preferences replaces everything and ignores unknown ids and fine" do
    user = user_fixture()
    eggs = food("Eggs")
    fish = food("Fish")
    lentils = food("Lentils")

    :ok = Accounts.set_food_preference(user.id, eggs.id, "love")

    :ok =
      Accounts.put_food_preferences(user.id, %{
        to_string(fish.id) => "never",
        lentils.id => "try",
        eggs.id => "fine",
        999_999 => "love"
      })

    summary = Accounts.food_preferences_summary(user.id)
    assert Enum.map(summary.never, & &1.id) == [fish.id]
    assert Enum.map(summary.try, & &1.id) == [lentils.id]
    assert summary.love == []
    assert summary.complete?
  end

  test "update_food_safety saves allergens, fasting and kitchen; lactose mirrors the old flag" do
    user = user_fixture()

    assert {:ok, profile} =
             Accounts.update_food_safety(user.id, %{
               "allergens" => ["peanuts", "sesame"],
               "intolerances" => ["lactose"],
               "fasting" => "wed_fri",
               "cooking_time" => "quick",
               "budget" => "tight",
               "who_cooks" => "partner"
             })

    assert profile.lactose_intolerant
    assert profile.food_preferences_updated_at
    # Safety alone, no food marked yet: still nudged.
    refute Accounts.food_preferences_complete?(user.id)

    summary = Accounts.food_preferences_summary(user.id)
    assert summary.allergens == ["peanuts", "sesame"]
    assert summary.fasting == "wed_fri"
    assert summary.cooking_time == "quick"

    assert {:ok, profile} = Accounts.update_food_safety(profile, %{"intolerances" => []})
    refute profile.lactose_intolerant
  end

  test "update_food_safety rejects unknown codes and options" do
    user = user_fixture()

    assert {:error, changeset} =
             Accounts.update_food_safety(user.id, %{"allergens" => ["bananas"], "fasting" => "x"})

    assert %{allergens: [_], fasting: [_]} = errors_on(changeset)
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

  describe "diet category rules and lactose stay in step" do
    setup do
      seed_absolutely_not()
      :ok
    end

    defp rule_ids(user_id) do
      user_id
      |> Accounts.get_user_profile_by_user_id()
      |> Map.fetch!(:user_category_rules)
      |> Enum.map(& &1.category_id)
      |> Enum.sort()
    end

    test "turning lactose on in the food-safety screens adds the dairy rule" do
      user = user_fixture()

      dairy =
        Enum.sort(
          Accounts.diet_category_rules(user.id, "omnivore", true)
          |> Enum.map(& &1["category_id"])
        )

      assert dairy != [], "expected seeded dairy categories and the 'Absolutely not' restriction"

      {:ok, _} = Accounts.update_food_safety(user.id, %{"intolerances" => ["lactose"]})
      assert rule_ids(user.id) == dairy

      {:ok, _} = Accounts.update_food_safety(user.id, %{"intolerances" => []})
      assert rule_ids(user.id) == []
    end

    test "the old lactose switch keeps the intolerances list in step" do
      user = user_fixture()
      {:ok, _} = Accounts.update_food_safety(user.id, %{"intolerances" => ["histamine"]})

      profile = Accounts.get_user_profile_by_user_id(user.id)
      {:ok, profile} = Accounts.update_user_profile(profile, %{lactose_intolerant: true})
      assert profile.intolerances == ["histamine", "lactose"]

      {:ok, profile} = Accounts.update_user_profile(profile, %{lactose_intolerant: false})
      assert profile.intolerances == ["histamine"]
    end
  end
end
