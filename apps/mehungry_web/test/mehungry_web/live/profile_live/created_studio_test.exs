defmodule MehungryWeb.ProfileLive.CreatedStudioTest do
  @moduledoc """
  The owner's Created tab as a posting ledger (post tracking on), the unchanged
  card grid when it is off, and the rule that people post only their own recipes.
  """
  # Flips global app config (the tracking switch), so not async.
  use MehungryWeb.ConnCase, async: false

  import Mehungry.FoodFixtures
  import Phoenix.LiveViewTest

  alias Mehungry.Accounts
  alias Mehungry.Social.RecipePosts

  setup [:register_and_log_in_user]

  setup %{user: user} do
    previous = Application.get_env(:mehungry, :social_post_tracking)
    on_exit(fn -> Application.put_env(:mehungry, :social_post_tracking, previous) end)

    user.id
    |> Accounts.get_user_profile_by_user_id()
    |> Accounts.update_user_profile(%{onboarding_level: 1})

    %{recipe: recipe_fixture(user)}
  end

  defp track(value), do: Application.put_env(:mehungry, :social_post_tracking, value)

  defp post_fixture(user, recipe, stats, platform \\ "facebook") do
    {:ok, post} =
      RecipePosts.record(%{
        user_id: user.id,
        recipe_id: recipe.id,
        platform: platform,
        remote_id: "p-#{System.unique_integer([:positive])}",
        target_name: "M3hungry"
      })

    {:ok, post} = RecipePosts.put_stats(post, stats, "https://facebook.com/p/1")
    post
  end

  test "shows where each recipe was posted, with its numbers", %{
    conn: conn,
    user: user,
    recipe: recipe
  } do
    track(true)
    unposted = recipe_fixture(user)
    post = post_fixture(user, recipe, %{"likes" => 18, "reach" => 1312})

    {:ok, view, _html} = live(conn, ~p"/profile")

    assert has_element?(view, "#created-studio")
    assert has_element?(view, "#slot-#{recipe.id}-facebook[data-state=posted]")

    line = view |> element("#social-post-#{post.id}") |> render()
    assert line =~ "M3hungry"
    assert line =~ "1,312"
    assert line =~ "18"

    summary = view |> element("#created-summary") |> render()
    assert summary =~ "1,312"
    assert summary =~ "people reached"

    # A network with no connected account offers to connect, never to post.
    assert has_element?(view, "#slot-#{unposted.id}-facebook[data-state=disconnected]")
    refute has_element?(view, "#post-#{unposted.id}-facebook")

    # The existing recipe actions are still there.
    assert has_element?(view, "#edit-recipe-#{recipe.id}")
    assert has_element?(view, "#delete-recipe-#{recipe.id}")

    view |> element("#created-filter-unposted") |> render_click()
    refute has_element?(view, "#created-recipe-#{recipe.id}")
    assert has_element?(view, "#created-recipe-#{unposted.id}")
  end

  test "a connected network with no post offers to post from the recipe", %{
    conn: conn,
    user: user,
    recipe: recipe
  } do
    track(true)

    {:ok, _user} =
      Accounts.update_user_tokens(user, %{
        "facebook_token" => %{
          "M3hungry" => %{"id" => "1", "name" => "M3hungry", "access_token" => "t"}
        }
      })

    {:ok, view, _html} = live(conn, ~p"/profile")

    assert has_element?(view, "#slot-#{recipe.id}-facebook[data-state=empty]")

    # Posting opens the share dialog over the profile, without leaving it.
    refute has_element?(view, "#share_recipe_modal")
    view |> element("#post-#{recipe.id}-facebook") |> render_click()
    assert has_element?(view, "#share_recipe_modal")
    assert has_element?(view, "#created-studio")
  end

  test "updates when new numbers arrive", %{conn: conn, user: user, recipe: recipe} do
    track(true)
    post = post_fixture(user, recipe, %{"likes" => 1})
    {:ok, view, _html} = live(conn, ~p"/profile")

    {:ok, _} = RecipePosts.put_stats(post, %{"likes" => 77})
    RecipePosts.broadcast_updated(user.id)

    assert view |> element("#social-post-#{post.id}") |> render() =~ "77"
  end

  describe "a post's numbers" do
    defp post_line(conn, post) do
      {:ok, view, _html} = live(conn, ~p"/profile")
      view |> element("#social-post-#{post.id}") |> render()
    end

    defp position(html, text) do
      {index, _length} = :binary.match(html, text)
      index
    end

    test "Pinterest reads in the shared order, with the 90-day note", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      track(true)

      stats = %{"clicks" => 5, "saves" => 4, "comments" => 3, "likes" => 2, "views" => 240}
      line = post_line(conn, post_fixture(user, recipe, stats, "pinterest"))

      order = ~w(impressions reactions comments saves clicks)

      assert Enum.map(order, &position(line, &1)) ==
               Enum.sort(Enum.map(order, &position(line, &1)))

      assert line =~ "Impressions, saves and clicks: last 90 days"
    end

    test "zeros are left out; only lifetime Pinterest numbers carry no 90-day note", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      track(true)

      stats = %{"views" => 0, "saves" => 0, "clicks" => 0, "likes" => 12, "comments" => 0}
      line = post_line(conn, post_fixture(user, recipe, stats, "pinterest"))

      assert line =~ "12"
      assert line =~ "reactions"
      refute line =~ "impressions"
      refute line =~ "comments"
      refute line =~ "last 90 days"
    end

    test "a post with nothing but zeros says so", %{conn: conn, user: user, recipe: recipe} do
      track(true)
      line = post_line(conn, post_fixture(user, recipe, %{"likes" => 0, "comments" => 0}))

      assert line =~ "No activity yet"
      refute line =~ "reactions"
    end

    test "other networks carry no 90-day note", %{conn: conn, user: user, recipe: recipe} do
      track(true)
      line = post_line(conn, post_fixture(user, recipe, %{"views" => 9, "likes" => 2}))

      assert line =~ "views"
      refute line =~ "last 90 days"
    end
  end

  test "people outside the rollout keep the card grid", %{conn: conn, user: user, recipe: recipe} do
    track(:owner_only)
    post_fixture(user, recipe, %{"likes" => 18})

    {:ok, view, _html} = live(conn, ~p"/profile")

    refute has_element?(view, "#created-studio")
    assert has_element?(view, "#edit-recipe-#{recipe.id}")
    assert render(view) =~ recipe.title
  end

  test "the share dialog shows the image that will be posted and lets the person choose", %{
    conn: conn,
    user: user,
    recipe: recipe
  } do
    track(true)

    {:ok, _user} =
      Accounts.update_user_tokens(user, %{
        "facebook_token" => %{
          "M3hungry" => %{"id" => "1", "name" => "M3hungry", "access_token" => "t"}
        }
      })

    {:ok, recipe} =
      recipe
      |> Ecto.Changeset.change(image_url: "https://x.test/new.jpg")
      |> Mehungry.Repo.update()

    # A graphic made from an earlier cover: offered, but never the default.
    {:ok, _graphic} =
      Mehungry.Food.create_recipe_social_graphic(%{
        recipe_id: recipe.id,
        image_url: "https://x.test/graphic.jpg",
        source_image_url: "https://x.test/old.jpg",
        insight_type: "macro"
      })

    assert %{default: :cover, graphic_current?: false} = Mehungry.Food.share_image_options(recipe)
    assert Mehungry.Food.recipe_with_share_image(recipe).image_url == "https://x.test/new.jpg"

    assert Mehungry.Food.recipe_with_share_image(recipe, :graphic).image_url ==
             "https://x.test/graphic.jpg"

    {:ok, view, _html} = live(conn, ~p"/profile")
    view |> element("#post-#{recipe.id}-facebook") |> render_click()

    assert has_element?(view, "#share-image-cover[aria-pressed=true]")
    assert has_element?(view, "#share-image-graphic[aria-pressed=false]")
    assert has_element?(view, "#share-image-stale")

    view |> element("#share-image-graphic") |> render_click()
    assert has_element?(view, "#share-image-graphic[aria-pressed=true]")

    # A graphic made from the current cover is the default.
    {:ok, _graphic} =
      Mehungry.Food.create_recipe_social_graphic(%{
        recipe_id: recipe.id,
        image_url: "https://x.test/graphic2.jpg",
        source_image_url: "https://x.test/new.jpg",
        insight_type: "macro"
      })

    assert %{default: :graphic, graphic_current?: true} =
             Mehungry.Food.share_image_options(recipe)
  end

  describe "sharing" do
    test "the share dialog opens for the person's own recipe", %{conn: conn, recipe: recipe} do
      {:ok, view, _html} = live(conn, ~p"/share_social_media/#{recipe.id}/facebook")

      assert has_element?(view, "#recipe_details_modal")
    end

    test "someone else's recipe cannot be posted", %{conn: conn} do
      theirs = recipe_fixture(Mehungry.AccountsFixtures.user_fixture())

      assert {:error, {:live_redirect, %{to: "/home", flash: flash}}} =
               live(conn, ~p"/share_social_media/#{theirs.id}/facebook")

      assert flash["error"] =~ "only post your own recipes"
    end
  end
end
