defmodule MehungryWeb.RecipeVisibilityTest do
  @moduledoc """
  A private recipe is a 404 on every page that shows a single recipe, for
  everyone but its owner (`Mehungry.Food.can_view_recipe?/2`). Also the
  author-only shareable graphic.
  """
  use MehungryWeb.ConnCase

  import Mehungry.{AccountsFixtures, FoodFixtures}
  import Phoenix.LiveViewTest

  alias Mehungry.Accounts

  defp complete_onboarding(user) do
    profile = Accounts.get_user_profile_by_user_id(user.id)
    {:ok, _} = Accounts.update_user_profile(profile, %{onboarding_level: 1})
    user
  end

  setup do
    owner = complete_onboarding(user_fixture())

    %{
      owner: owner,
      private: recipe_fixture(owner, %{private: true}),
      public: recipe_fixture(owner)
    }
  end

  defp recipe_pages(recipe) do
    [
      "/home/#{recipe.id}",
      "/show_recipe/#{recipe.id}",
      "/browse/#{recipe.id}",
      "/profile/show_recipe/#{recipe.id}"
    ]
  end

  describe "a private recipe" do
    test "is a 404 for a visitor on every recipe page", %{conn: conn, private: recipe} do
      for path <- recipe_pages(recipe) do
        assert_raise Ecto.NoResultsError, fn -> get(conn, path) end
      end
    end

    test "is a 404 for another signed-in person, calendar page included", %{
      conn: conn,
      private: recipe
    } do
      conn = log_in_user(conn, complete_onboarding(user_fixture()))

      for path <- recipe_pages(recipe) ++ ["/calendar/recipe/#{recipe.id}"] do
        assert_raise Ecto.NoResultsError, fn -> get(conn, path) end
      end
    end

    test "opens for its owner", %{conn: conn, owner: owner, private: recipe} do
      conn = log_in_user(conn, owner)

      {:ok, _view, html} = live(conn, "/browse/#{recipe.id}")
      assert html =~ recipe.title
    end

    test "is left out of the browse grid", %{conn: conn, private: private, public: public} do
      {:ok, _view, html} = live(conn, "/browse")

      assert html =~ public.title
      refute html =~ private.title
    end
  end

  describe "the recipe editor" do
    test "opens for the owner and is a 404 for anyone else", %{
      conn: conn,
      owner: owner,
      public: recipe
    } do
      {:ok, _view, html} = live(log_in_user(conn, owner), "/create_recipe/#{recipe.id}")
      assert html =~ recipe.title

      stranger = complete_onboarding(user_fixture())

      assert_raise Ecto.NoResultsError, fn ->
        get(log_in_user(conn, stranger), "/create_recipe/#{recipe.id}")
      end
    end
  end

  describe "the profile recipe page" do
    test "does not put the owner's email address in the page title", %{
      conn: conn,
      owner: owner,
      public: recipe
    } do
      html = conn |> get("/profile/show_recipe/#{recipe.id}") |> html_response(200)
      [title] = Regex.run(~r|<title[^>]*>(.*?)</title>|s, html, capture: :all_but_first)

      refute title =~ owner.email
    end
  end

  describe "link sharing on the recipe page" do
    test "any viewer of a public recipe can share its canonical link", %{
      conn: conn,
      public: recipe
    } do
      {:ok, _view, html} = live(conn, "/browse/#{recipe.id}")

      assert html =~ ~s(id="share-recipe-#{recipe.id}")
      assert html =~ ~s(data-url="https://www.m3hungry.com/en/browse/#{recipe.id}")
    end

    test "a private recipe offers no share control, even to its owner", %{
      conn: conn,
      owner: owner,
      private: recipe
    } do
      {:ok, _view, html} = live(log_in_user(conn, owner), "/browse/#{recipe.id}")

      refute html =~ ~s(id="share-recipe-#{recipe.id}")
    end
  end

  describe "the shareable graphic button" do
    test "is shown to the recipe's author only", %{conn: conn, owner: owner, public: recipe} do
      {:ok, _view, html} = live(log_in_user(conn, owner), "/browse/#{recipe.id}")
      assert html =~ "Shareable graphic"

      stranger = complete_onboarding(user_fixture())
      {:ok, _view, html} = live(log_in_user(conn, stranger), "/browse/#{recipe.id}")
      refute html =~ "Shareable graphic"

      {:ok, _view, html} = live(conn, "/browse/#{recipe.id}")
      refute html =~ "Shareable graphic"
    end
  end
end
