defmodule MehungryWeb.ProfileLive.CreatedStudioTest do
  @moduledoc """
  The owner's Created tab as a posting ledger (post tracking on), the unchanged
  card grid when it is off, and the rule that people post only their own recipes.
  """
  # Flips global app config (the tracking switch), so not async.
  use MehungryWeb.ConnCase, async: false
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.FoodFixtures
  import Phoenix.LiveViewTest

  alias Mehungry.Accounts
  alias Mehungry.Social.RecipePosts

  setup [:register_and_log_in_user]

  setup %{user: user} do
    previous = Application.get_env(:mehungry, :social_post_tracking)
    on_exit(fn -> Application.put_env(:mehungry, :social_post_tracking, previous) end)

    {:ok, profile} =
      user.id
      |> Accounts.get_user_profile_by_user_id()
      |> Accounts.update_user_profile(%{onboarding_level: 1})

    # The ledger is the content creator's view of the Created tab.
    {:ok, _profile} = Accounts.set_profile_type(profile, "content_creator")

    %{recipe: recipe_fixture(user)}
  end

  defp set_profile_type(user, type) do
    {:ok, _profile} =
      user.id |> Accounts.get_user_profile_by_user_id() |> Accounts.set_profile_type(type)

    :ok
  end

  describe "the profile switch" do
    test "a normal profile keeps the card grid until switched to content creator", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      track(true)
      set_profile_type(user, "normal")

      {:ok, view, _html} = live(conn, ~p"/profile")

      refute has_element?(view, "#created-studio")
      assert has_element?(view, "#edit-recipe-#{recipe.id}")
      assert has_element?(view, "#profile-type-normal[aria-checked=true]")

      view |> element("#profile-type-content_creator") |> render_click()

      assert has_element?(view, "#created-studio")
      assert has_element?(view, "#profile-type-content_creator[aria-checked=true]")
      assert Accounts.content_creator?(Accounts.get_user_profile_by_user_id(user.id))

      # The choice is the person's setting: it is still there on the next visit.
      {:ok, view, _html} = live(conn, ~p"/profile")
      assert has_element?(view, "#created-studio")

      view |> element("#profile-type-normal") |> render_click()

      refute has_element?(view, "#created-studio")
      assert has_element?(view, "#edit-recipe-#{recipe.id}")
      refute Accounts.content_creator?(Accounts.get_user_profile_by_user_id(user.id))
    end

    test "is not offered outside the rollout", %{conn: conn} do
      track(false)
      {:ok, view, _html} = live(conn, ~p"/profile")

      refute has_element?(view, "#profile-type-switch")
      refute has_element?(view, "#created-studio")
    end

    test "only the two profile types are accepted", %{user: user} do
      profile = Accounts.get_user_profile_by_user_id(user.id)
      assert {:error, _changeset} = Accounts.set_profile_type(profile, "influencer")
    end
  end

  defp track(value), do: Application.put_env(:mehungry, :social_post_tracking, value)

  defp video_posting(value) do
    previous = Application.get_env(:mehungry, :social_video_posting)
    on_exit(fn -> Application.put_env(:mehungry, :social_video_posting, previous) end)
    Application.put_env(:mehungry, :social_video_posting, value)
  end

  # A video is made from the cover photo: give the recipe one.
  defp with_cover(recipe) do
    import Ecto.Query

    Mehungry.Repo.update_all(from(r in Mehungry.Food.Recipe, where: r.id == ^recipe.id),
      set: [image_url: "https://example.com/cover-#{recipe.id}.jpg"]
    )

    Mehungry.Food.get_recipe_no_caching!(recipe.id)
  end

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

  describe "recipe partners" do
    setup %{user: user} do
      previous = Application.get_env(:mehungry, :recipe_partner_groups)
      previous_admin = Application.get_env(:mehungry, :admin_email)

      on_exit(fn ->
        Application.put_env(:mehungry, :recipe_partner_groups, previous || [])
        Application.put_env(:mehungry, :admin_email, previous_admin)
      end)

      partner = Mehungry.AccountsFixtures.user_fixture()
      Application.put_env(:mehungry, :recipe_partner_groups, [[user.email, partner.email]])
      %{partner: partner}
    end

    test "the owner-only ledger is also on for the owner's partner, with the partner's posts",
         %{conn: conn, user: user, partner: partner, recipe: recipe} do
      # The partner is the owner here; the logged-in user is their partner.
      Application.put_env(:mehungry, :admin_email, partner.email)
      track(:owner_only)

      theirs = recipe_fixture(partner)
      their_post = post_fixture(partner, theirs, %{"reach" => 640})
      my_post = post_fixture(user, recipe, %{"reach" => 60})

      {:ok, view, _html} = live(conn, ~p"/profile")

      assert has_element?(view, "#created-studio")
      assert has_element?(view, "#social-post-#{their_post.id}")
      assert has_element?(view, "#social-post-#{my_post.id}")
      assert view |> element("#created-summary") |> render() =~ "700"

      # The partner's recipe can be edited and posted here; only its author
      # deletes it.
      assert has_element?(view, "#edit-recipe-#{theirs.id}")
      refute has_element?(view, "#delete-recipe-#{theirs.id}")
      assert has_element?(view, "#delete-recipe-#{recipe.id}")

      # The partner's numbers update live too.
      {:ok, _} = RecipePosts.put_stats(their_post, %{"reach" => 999})
      RecipePosts.broadcast_updated(partner.id)
      assert view |> element("#social-post-#{their_post.id}") |> render() =~ "999"
    end

    test "a partner posts the author's recipe from their own account", %{
      conn: conn,
      user: user,
      partner: partner
    } do
      track(true)

      {:ok, _user} =
        Accounts.update_user_tokens(user, %{
          "facebook_token" => %{
            "Mine" => %{"id" => "1", "name" => "Mine", "access_token" => "t"}
          }
        })

      theirs = recipe_fixture(partner)
      {:ok, view, _html} = live(conn, ~p"/profile")

      view |> element("#post-#{theirs.id}-facebook") |> render_click()
      assert has_element?(view, "#share_recipe_modal")
    end

    test "Make video: queued, shown as being made, then ready", %{
      conn: conn,
      partner: partner
    } do
      track(true)
      on_exit(fn -> Application.delete_env(:mehungry, :insight_video_stub_reachable) end)
      Application.put_env(:mehungry, :admin_email, partner.email)
      video_posting(:owner_only)

      theirs = with_cover(recipe_fixture(partner))
      {:ok, view, _html} = live(conn, ~p"/profile")

      assert has_element?(view, "#video-#{theirs.id}[data-state=none]")
      view |> element("#make-video-#{theirs.id}") |> render_click()
      assert has_element?(view, "#video-#{theirs.id}[data-state=making]")
      render_async(view)

      assert_enqueued(
        worker: Mehungry.ObanWorkers.RecipeInsightVideoWorker,
        args: %{recipe_id: theirs.id}
      )

      assert has_element?(view, "#video-#{theirs.id}[data-state=making]")

      # A reload while it is being made still says so.
      {:ok, view, _html} = live(conn, ~p"/profile")
      assert has_element?(view, "#video-#{theirs.id}[data-state=making]")

      Phoenix.PubSub.broadcast(
        Mehungry.PubSub,
        Mehungry.InsightVideo.topic(theirs.id),
        {:recipe_insight_video, theirs.id, {:ok, %{}}}
      )

      assert has_element?(view, "#video-#{theirs.id}[data-state=ready]")
    end

    test "Make graphic: queued without charging the quota, then ready", %{
      conn: conn,
      partner: partner
    } do
      track(true)
      Application.put_env(:mehungry, :admin_email, partner.email)
      video_posting(:owner_only)

      theirs = with_cover(recipe_fixture(partner))
      {:ok, view, _html} = live(conn, ~p"/profile")

      assert has_element?(view, "#graphic-#{theirs.id}[data-state=none]")
      view |> element("#make-graphic-#{theirs.id}") |> render_click()

      # No user_id: the admin/bot path, not counted against graphic_generation.
      assert_enqueued(
        worker: MehungryWeb.RecipeSocialGraphicWorker,
        args: %{recipe_id: theirs.id}
      )

      [job] = all_enqueued(worker: MehungryWeb.RecipeSocialGraphicWorker)
      refute Map.has_key?(job.args, "user_id")

      assert has_element?(view, "#graphic-#{theirs.id}[data-state=making]")

      Phoenix.PubSub.broadcast(
        Mehungry.PubSub,
        MehungryWeb.RecipeSocialGraphicWorker.topic(theirs.id),
        {:recipe_social_graphic, theirs.id, {:ok, %{}}}
      )

      assert has_element?(view, "#graphic-#{theirs.id}[data-state=ready]")
    end

    test "image and video posts on Instagram and Facebook both carry their numbers", %{
      conn: conn,
      user: user,
      partner: partner,
      recipe: recipe
    } do
      track(true)
      # Instagram is owner-only: the owner's group sees it.
      Application.put_env(:mehungry, :admin_email, partner.email)

      previous_platforms = Application.get_env(:mehungry, :social_platforms)
      on_exit(fn -> Application.put_env(:mehungry, :social_platforms, previous_platforms) end)
      Application.put_env(:mehungry, :social_platforms, facebook: true, instagram: :owner_only)

      posts =
        for {owner, platform, media, reach} <- [
              {user, "instagram", "image", 101},
              {user, "instagram", "video", 102},
              {partner, "facebook", "image", 103},
              {partner, "facebook", "video", 104}
            ] do
          {:ok, post} =
            RecipePosts.record(%{
              user_id: owner.id,
              recipe_id: recipe.id,
              platform: platform,
              media_type: media,
              remote_id: "m-#{System.unique_integer([:positive])}",
              target_name: "M3hungry"
            })

          {:ok, post} = RecipePosts.put_stats(post, %{"reach" => reach})
          {post, reach}
        end

      {:ok, view, _html} = live(conn, ~p"/profile")

      # The latest post per network is on the slot; the earlier one is folded
      # away under it — both show their numbers.
      for {post, reach} <- posts do
        assert view |> element("#social-post-#{post.id}") |> render() =~
                 Integer.to_string(reach)
      end
    end

    test "Make video says so when the video maker does not answer", %{conn: conn, user: user} do
      track(true)
      on_exit(fn -> Application.delete_env(:mehungry, :insight_video_stub_reachable) end)
      Application.put_env(:mehungry, :admin_email, user.email)
      video_posting(:owner_only)

      Application.put_env(
        :mehungry,
        :insight_video_stub_reachable,
        {:error, {:network, :econnrefused}}
      )

      mine = with_cover(recipe_fixture(user))
      {:ok, view, _html} = live(conn, ~p"/profile")

      view |> element("#make-video-#{mine.id}") |> render_click()
      html = render_async(view)
      assert html =~ "video maker isn"
      refute_enqueued(worker: Mehungry.ObanWorkers.RecipeInsightVideoWorker)
    end

    test "no Make video while video posting is off for the person", %{conn: conn, user: user} do
      track(true)
      Application.put_env(:mehungry, :admin_email, "someone-else@example.com")
      video_posting(:owner_only)

      mine = with_cover(recipe_fixture(user))
      {:ok, view, _html} = live(conn, ~p"/profile")

      assert has_element?(view, "#created-recipe-#{mine.id}")
      refute has_element?(view, "#video-#{mine.id}")
    end

    test "someone outside the owner's group stays outside the owner-only rollout", %{conn: conn} do
      Application.put_env(:mehungry, :admin_email, "someone-else@example.com")
      track(:owner_only)

      {:ok, view, _html} = live(conn, ~p"/profile")
      refute has_element?(view, "#created-studio")
    end
  end

  test "updates when new numbers arrive", %{conn: conn, user: user, recipe: recipe} do
    track(true)
    post = post_fixture(user, recipe, %{"likes" => 1})
    {:ok, view, _html} = live(conn, ~p"/profile")

    {:ok, _} = RecipePosts.put_stats(post, %{"likes" => 77})
    RecipePosts.broadcast_updated(user.id)

    assert view |> element("#social-post-#{post.id}") |> render() =~ "77"
  end

  describe "video posts in the ledger" do
    defp attempt_fixture(user, recipe, attrs) do
      video =
        Mehungry.Repo.insert!(%Mehungry.InsightVideo.Video{
          recipe_id: recipe.id,
          video_url: "https://x.test/reel.mp4",
          source_image_url: recipe.image_url,
          headline: "A headline"
        })

      Mehungry.Repo.insert!(
        struct(
          %Mehungry.Social.VideoPostAttempt{
            user_id: user.id,
            recipe_id: recipe.id,
            video_id: video.id,
            platform: "facebook",
            target_id: "p1",
            target_name: "M3hungry"
          },
          attrs
        )
      )
    end

    test "a video post is tagged as a Reel, or a video pin on Pinterest", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      track(true)

      record = fn platform, media_type ->
        {:ok, post} =
          RecipePosts.record(%{
            user_id: user.id,
            recipe_id: recipe.id,
            platform: platform,
            media_type: media_type,
            remote_id: "v-#{System.unique_integer([:positive])}",
            target_name: "M3hungry"
          })

        post
      end

      reel = record.("facebook", "video")
      pin = record.("pinterest", "video")
      image = record.("instagram", "image")

      {:ok, view, _html} = live(conn, ~p"/profile")

      assert has_element?(view, "#social-post-#{reel.id}-video", "Reel")
      assert has_element?(view, "#social-post-#{pin.id}-video", "Video pin")
      refute has_element?(view, "#social-post-#{image.id}-video")
      # A photo post on Instagram / Facebook says it is a photo.
      photo = record.("facebook", "image")
      {:ok, view, _html} = live(conn, ~p"/profile")
      assert has_element?(view, "#social-post-#{photo.id}-photo", "Photo")
      refute has_element?(view, "#social-post-#{reel.id}-photo")
    end

    test "a video on its way is shown, and replaced by the post when it lands", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      track(true)
      attempt = attempt_fixture(user, recipe, status: "posting")

      {:ok, view, _html} = live(conn, ~p"/profile")

      assert has_element?(
               view,
               "#video-attempt-#{recipe.id}-facebook-0[data-state=posting]",
               "Posting the video to M3hungry"
             )

      {:ok, post} =
        RecipePosts.record(%{
          user_id: user.id,
          recipe_id: recipe.id,
          platform: "facebook",
          media_type: "video",
          remote_id: "p1_9",
          target_id: "p1",
          target_name: "M3hungry"
        })

      attempt
      |> Ecto.Changeset.change(status: "posted", recipe_social_post_id: post.id)
      |> Mehungry.Repo.update!()

      RecipePosts.broadcast_updated(user.id)

      assert has_element?(view, "#social-post-#{post.id}-video", "Reel")
      refute has_element?(view, "#video-attempt-#{recipe.id}-facebook-0")
    end

    test "a failed video post stays in view with its reason", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      track(true)
      attempt_fixture(user, recipe, status: "failed", error: "Facebook could not fetch the file")

      {:ok, view, _html} = live(conn, ~p"/profile")

      assert has_element?(
               view,
               "#video-attempt-#{recipe.id}-facebook-0[data-state=failed]",
               "Facebook could not fetch the file"
             )

      # The other networks' slots say nothing about it.
      refute has_element?(view, "#video-attempt-#{recipe.id}-pinterest-0")
    end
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

  describe "the share dialog" do
    defp connect_pages(user, names) do
      pages =
        for {name, index} <- Enum.with_index(names, 1), into: %{} do
          {name,
           %{"id" => "#{index}", "name" => name, "access_token" => "t", "category" => "Food"}}
        end

      {:ok, _user} = Accounts.update_user_tokens(user, %{"facebook_token" => pages})
      :ok
    end

    defp eventually(check, tries \\ 40) do
      cond do
        check.() -> true
        tries == 0 -> false
        true -> Process.sleep(25) && eventually(check, tries - 1)
      end
    end

    defp open_share(conn, recipe, network \\ "facebook") do
      track(true)
      {:ok, view, _html} = live(conn, ~p"/profile")
      view |> element("#post-#{recipe.id}-#{network}") |> render_click()
      view
    end

    test "a Facebook connection that no longer works says to reconnect", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      connect_pages(user, ["M3hungry"])

      Application.put_env(:mehungry, :facebook_http_stub,
        get: fn _url, _headers, _opts ->
          {:ok,
           %HTTPoison.Response{
             status_code: 400,
             body: Mehungry.Social.FacebookHttpStub.invalid_token_body()
           }}
        end
      )

      on_exit(fn -> Application.delete_env(:mehungry, :facebook_http_stub) end)

      view = open_share(conn, recipe)

      assert has_element?(view, "#share-not-connected", "no longer accepts the connection")
      assert has_element?(view, "#share-not-connected a", "Reconnect it")
      refute has_element?(view, "#share-targets")
      refute has_element?(view, "#share-post")
    end

    test "several Pages: nothing is posted until one is chosen", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      connect_pages(user, ["Maria's Table", "M3hungry"])
      view = open_share(conn, recipe)

      assert has_element?(view, "#share-target-1[role=checkbox][aria-checked=false]")
      assert has_element?(view, "#share-target-2[role=checkbox][aria-checked=false]")
      assert has_element?(view, "#share-post[disabled]")
      assert has_element?(view, "#share-hint", "Choose at least one Page.")

      view |> element("#share-target-2") |> render_click()

      assert has_element?(view, "#share-target-2[aria-checked=true]")
      assert has_element?(view, "#share-post:not([disabled])", "Post photo to M3hungry")
      assert has_element?(view, "#share-preview-identity", "M3hungry")
      refute has_element?(view, "#share-hint")

      # Facebook posts the same thing to every chosen Page.
      view |> element("#share-target-1") |> render_click()
      assert has_element?(view, "#share-post", "Post photo to 2 Pages")
      assert has_element?(view, "#share-preview-more", "and 1 more")

      view |> element("#share-target-1") |> render_click()
      refute has_element?(view, "#share-preview-more")
    end

    test "a single Page is already chosen", %{conn: conn, user: user, recipe: recipe} do
      connect_pages(user, ["M3hungry"])
      view = open_share(conn, recipe)

      assert has_element?(view, "#share-target-1[aria-checked=true]")
      assert has_element?(view, "#share-post:not([disabled])", "Post photo to M3hungry")
    end

    test "the preview shows the text and image that will be sent", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      connect_pages(user, ["M3hungry"])

      {:ok, _graphic} =
        Mehungry.Food.create_recipe_social_graphic(%{
          recipe_id: recipe.id,
          image_url: "https://x.test/graphic.jpg",
          source_image_url: "https://x.test/old.jpg",
          insight_type: "macro"
        })

      view = open_share(conn, recipe)
      preview = Mehungry.Social.preview_recipe(Mehungry.Food.get_recipe!(recipe.id), "facebook")

      assert preview.text =~ recipe.title
      assert view |> element("#share-preview-text") |> render() =~ recipe.title

      assert view |> element("#share-preview-text") |> render() =~
               "m3hungry.com/en/browse/#{recipe.id}?utm_source=facebook"

      assert has_element?(view, "#share-preview-count", "#{preview.length} characters")
      assert has_element?(view, ~s|#share-preview-image[data-source="#{recipe.image_url}"]|)

      view |> element("#share-image-graphic") |> render_click()

      assert has_element?(
               view,
               ~s|#share-preview-image[data-source="https://x.test/graphic.jpg"]|
             )
    end

    test "the text can be edited, and reset", %{conn: conn, user: user, recipe: recipe} do
      connect_pages(user, ["M3hungry"])
      view = open_share(conn, recipe)

      refute has_element?(view, "#share-text-reset")

      view |> form("#share-text-form", %{text: "In my own words."}) |> render_change()

      # The fixture recipe has a source ("another author"), so its credit stays
      # and is counted.
      sent =
        Mehungry.Social.PostPreview.final_text(
          Mehungry.Food.get_recipe!(recipe.id),
          "facebook",
          "In my own words."
        )

      assert sent =~ "another author"
      assert has_element?(view, "#share-preview-count", "#{String.length(sent)} characters")
      assert has_element?(view, "#share-text-reset")
      assert has_element?(view, "#share-credit-note", "another author")

      view |> form("#share-text-form", %{text: "   "}) |> render_change()
      assert has_element?(view, "#share-post[disabled]")
      assert has_element?(view, "#share-hint", "The post has no text")

      view |> element("#share-text-reset") |> render_click()
      refute has_element?(view, "#share-text-reset")
      refute has_element?(view, "#share-credit-note")
      assert has_element?(view, "#share-post:not([disabled])")
      assert view |> element("#share-preview-text") |> render() =~ recipe.title
    end

    test "no Pages connected: says so and offers nothing to post", %{conn: conn, recipe: recipe} do
      {:ok, view, _html} = live(conn, ~p"/share_social_media/#{recipe.id}/facebook")

      assert has_element?(view, "#share-not-connected", "No Facebook Pages connected")
      refute has_element?(view, "#share-post")
    end

    test "Pinterest: pick one board, see the pin", %{conn: conn, user: user, recipe: recipe} do
      on_exit(fn -> Application.delete_env(:mehungry, :pinterest_http_stub) end)

      {:ok, _user} =
        Accounts.update_user_tokens(user, %{
          "pinterest_token" => %{"access_token" => "tok", "refresh_token" => "r"}
        })

      Application.put_env(:mehungry, :pinterest_http_stub,
        get: fn _url, _headers ->
          {:ok,
           %HTTPoison.Response{
             status_code: 200,
             body:
               Jason.encode!(%{
                 "items" => [
                   %{"id" => "b1", "name" => "Weeknight dinners", "pin_count" => 12},
                   %{"id" => "b2", "name" => "Salads", "pin_count" => 1, "privacy" => "SECRET"}
                 ]
               })
           }}
        end
      )

      {:ok, view, _html} = live(conn, ~p"/share_social_media/#{recipe.id}/pinterest")

      assert has_element?(
               view,
               "#share-target-b1[role=radio][aria-checked=false]",
               "12 pins · Public"
             )

      assert has_element?(view, "#share-target-b2", "1 pin · Secret")
      assert has_element?(view, "#share-post[disabled]")
      assert has_element?(view, "#share-preview-title", recipe.title)
      assert has_element?(view, "#share-preview-count", "/ 800 characters")

      view |> element("#share-target-b1") |> render_click()
      view |> element("#share-target-b2") |> render_click()

      # One board at a time.
      assert has_element?(view, "#share-target-b1[aria-checked=false]")
      assert has_element?(view, "#share-target-b2[aria-checked=true]")
      assert has_element?(view, "#share-post:not([disabled])", "Pin to Salads")
      assert has_element?(view, "#share-preview-identity", "Salads")

      # The edited text is what Pinterest receives.
      test_pid = self()

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, body, _headers ->
          send(test_pid, {:pin_body, Jason.decode!(body)})
          {:ok, %HTTPoison.Response{status_code: 201, body: Jason.encode!(%{"id" => "pin_1"})}}
        end
      )

      view |> form("#share-text-form", %{text: "Salad, my way."}) |> render_change()

      # While it is being sent the dialog shows the loading mark. Every state
      # sits inside the same root element: a root that changes its id between
      # states is emptied by the browser's patch, which left the dialog blank.
      assert has_element?(view, "#share-dialog > #share-form")
      posting = view |> element("#share-post") |> render_click()
      assert posting =~ ~s(id="share-posting")

      assert posting
             |> Floki.parse_fragment!()
             |> Floki.find("#share-dialog > #share-posting svg") != []

      assert_receive {:pin_body, pin}, 2_000
      assert pin["board_id"] == "b2"
      assert pin["description"] =~ "Salad, my way."
      assert pin["description"] =~ "another author"

      # The result arrives from the posting task a moment after the pin is sent.
      assert eventually(fn -> has_element?(view, "#share-dialog > #share-results") end)
    end
  end

  describe "posting the insight video" do
    setup %{user: user, recipe: recipe} do
      previous = Application.get_env(:mehungry, :social_platforms)
      previous_video = Application.get_env(:mehungry, :social_video_posting)

      on_exit(fn ->
        Application.put_env(:mehungry, :social_platforms, previous)
        Application.put_env(:mehungry, :social_video_posting, previous_video)
      end)

      Application.put_env(:mehungry, :social_platforms,
        facebook: true,
        instagram: true,
        pinterest: true
      )

      page = %{
        "id" => "p1",
        "name" => "M3hungry",
        "access_token" => "t",
        "instagram_business_account" => %{"id" => "42", "username" => "m3hungryapp"}
      }

      token =
        %{"access_token" => "page-token", "token_type" => "bearer"}
        |> Mehungry.Social.Instagram.Token.build("42")
        |> Map.merge(%{
          "via" => "facebook",
          "username" => "m3hungryapp",
          "facebook_page_id" => "p1"
        })

      {:ok, _user} =
        Accounts.update_user_tokens(user, %{
          "facebook_token" => %{"M3hungry" => page},
          "instagram_token" => token
        })

      video =
        Mehungry.Repo.insert!(%Mehungry.InsightVideo.Video{
          recipe_id: recipe.id,
          video_url: "https://x.test/reel.mp4",
          source_image_url: recipe.image_url,
          headline: "A headline"
        })

      %{video: video}
    end

    defp open_instagram(conn, recipe) do
      track(true)
      {:ok, view, _html} = live(conn, ~p"/profile")
      view |> element("#post-#{recipe.id}-instagram") |> render_click()
      view
    end

    test "is not offered while video posting is off for the person", %{conn: conn, recipe: recipe} do
      Application.put_env(:mehungry, :social_video_posting, :owner_only)
      view = open_instagram(conn, recipe)

      assert has_element?(view, "#share-form")
      refute has_element?(view, "#share-image-video")
    end

    test "is a third choice, shown as a video in the preview, and is queued on Post", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      Application.put_env(:mehungry, :social_video_posting, true)
      view = open_instagram(conn, recipe)

      # Offered, never preselected.
      assert has_element?(view, "#share-image-video[aria-pressed=false]")
      refute has_element?(view, "#share-preview-video")
      assert has_element?(view, "#share-what[data-media=photo]", "A photo post")

      view |> element("#share-image-video") |> render_click()

      # The dialog says, in words and on the button, that a Reel goes out.
      assert has_element?(view, "#share-what[data-media=video]", "A Reel")
      assert has_element?(view, "#share-post", "Post Reel to")

      assert has_element?(view, "#share-image-video[aria-pressed=true]")
      assert has_element?(view, ~s|#share-preview-video[src="https://x.test/reel.mp4"]|)
      refute has_element?(view, "#share-preview-image")

      view |> element("#share-post") |> render_click()

      assert eventually(fn -> has_element?(view, "#share-dialog > #share-results") end)
      assert has_element?(view, "#share-results", "Posting in the background")

      assert %{status: "pending"} =
               Mehungry.Social.VideoPosts.latest(user.id, recipe.id, "instagram")

      # Opened again while it is on its way, the dialog says so.
      view = open_instagram(conn, recipe)
      assert has_element?(view, "#share-video-status", "being posted right now")
    end

    test "photo and Reel in one go: the photo is posted and the video queued", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      Application.put_env(:mehungry, :social_video_posting, true)
      view = open_instagram(conn, recipe)

      # Offered beside a photo choice, never ticked by default.
      assert has_element?(view, "#share-with-video input:not([checked])")
      view |> element("#share-with-video input") |> render_click()
      assert has_element?(view, "#share-with-video input[checked]")
      assert has_element?(view, "#share-what[data-media=both]", "Two posts")
      assert has_element?(view, "#share-post", "Post photo + Reel to")

      # Choosing the video itself leaves nothing to add.
      view |> element("#share-image-video") |> render_click()
      refute has_element?(view, "#share-with-video")
      view |> element("#share-image-cover") |> render_click()
      assert has_element?(view, "#share-with-video input[checked]")

      view |> element("#share-post") |> render_click()
      assert eventually(fn -> has_element?(view, "#share-dialog > #share-results") end)

      assert %{status: "pending"} =
               Mehungry.Social.VideoPosts.latest(user.id, recipe.id, "instagram")

      assert eventually(fn ->
               Enum.any?(
                 RecipePosts.list_for_user(user.id),
                 &(&1.platform == "instagram" and &1.media_type == "image")
               )
             end)
    end

    test "on Facebook it is offered too, and queued for the chosen Page", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      Application.put_env(:mehungry, :social_video_posting, true)
      view = open_share(conn, recipe)

      view |> element("#share-image-video") |> render_click()
      assert has_element?(view, ~s|#share-preview-video[src="https://x.test/reel.mp4"]|)

      view |> element("#share-post") |> render_click()

      assert eventually(fn -> has_element?(view, "#share-dialog > #share-results") end)
      assert has_element?(view, "#share-results", "Posting in the background")

      assert [%{status: "pending", target_id: "p1", target_name: "M3hungry"}] =
               Mehungry.Social.VideoPosts.latest_per_target(user.id, recipe.id, "facebook")
    end
  end

  describe "posting the video to TikTok" do
    setup %{user: user} do
      previous = Application.get_env(:mehungry, :social_platforms)
      previous_video = Application.get_env(:mehungry, :social_video_posting)

      on_exit(fn ->
        Application.put_env(:mehungry, :social_platforms, previous)
        Application.put_env(:mehungry, :social_video_posting, previous_video)
        Application.delete_env(:mehungry, :tiktok_http_stub)
      end)

      Application.put_env(:mehungry, :social_platforms, facebook: true, tiktok: true)
      Application.put_env(:mehungry, :social_video_posting, true)

      token =
        Mehungry.Social.TikTok.Token.build(%{
          "access_token" => "tt-tok",
          "refresh_token" => "tt-refresh",
          "expires_in" => 7200,
          "refresh_expires_in" => 15_552_000,
          "open_id" => "open-1",
          "scope" => "user.info.basic,video.publish",
          "username" => "m3hungry"
        })

      {:ok, _user} = Accounts.update_user_tokens(user, %{"tiktok_token" => token})

      # What TikTok says the account allows: no public posts, duets off.
      Application.put_env(:mehungry, :tiktok_http_stub,
        post: fn _url, _body, _headers ->
          body = %{
            "data" => %{
              "creator_nickname" => "M3hungry",
              "creator_username" => "m3hungry",
              "privacy_level_options" => ["FOLLOWER_OF_CREATOR", "SELF_ONLY"],
              "comment_disabled" => false,
              "duet_disabled" => true,
              "stitch_disabled" => false,
              "max_video_post_duration_sec" => 600
            },
            "error" => %{"code" => "ok"}
          }

          {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(body)}}
        end
      )

      :ok
    end

    defp make_video(recipe) do
      Mehungry.Repo.insert!(%Mehungry.InsightVideo.Video{
        recipe_id: recipe.id,
        video_url: "https://x.test/reel.mp4",
        plain_video_url: "https://x.test/reel-plain.mp4",
        source_image_url: recipe.image_url,
        headline: "A headline"
      })
    end

    defp open_tiktok(conn, recipe) do
      track(true)
      {:ok, view, _html} = live(conn, ~p"/profile")
      view |> element("#post-#{recipe.id}-tiktok") |> render_click()
      view
    end

    # The test helper keeps the boxes ticked on the page unless told otherwise
    # (a browser simply leaves an unticked box out), so every box is stated.
    defp choose(view, choices) do
      boxes =
        ~w(allow_comment allow_duet allow_stitch disclose your_brand branded_content)
        |> Map.new(&{&1, "false"})

      choices = Map.new(choices, fn {key, value} -> {to_string(key), value} end)

      view
      |> element("#share-tiktok-settings")
      |> render_change(%{"tiktok" => Map.merge(boxes, choices)})
    end

    test "a recipe without a video has nothing to post", %{conn: conn, recipe: recipe} do
      view = open_tiktok(conn, recipe)

      assert has_element?(view, "#share-no-video")
      assert has_element?(view, "#share-post[disabled]")
      refute has_element?(view, "#share-image-cover")
    end

    test "the person chooses every setting; nothing is chosen for them", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      make_video(recipe)
      view = open_tiktok(conn, recipe)

      # The video is what goes out: there is no image to choose.
      assert has_element?(view, ~s|#share-preview-video[src="https://x.test/reel-plain.mp4"]|)
      refute has_element?(view, "#share-image-video")

      assert has_element?(view, "#share-tiktok-creator", "M3hungry")
      assert has_element?(view, "#share-tiktok-consent", "Music Usage Confirmation")
      assert has_element?(view, "#share-tiktok-unaudited")

      # No privacy level, no interaction, no disclosure to begin with.
      assert has_element?(view, ~s|#share-tiktok-privacy option[value=""][selected]|)
      refute has_element?(view, "#share-tiktok-comment[checked]")
      refute has_element?(view, "#share-tiktok-stitch[checked]")
      assert has_element?(view, "#share-tiktok-duet[disabled]")
      refute has_element?(view, "#share-tiktok-disclose[checked]")
      assert has_element?(view, "#share-post[disabled]")
      assert has_element?(view, "#share-hint", "Choose who can see the post.")

      choose(view, %{privacy_level: "SELF_ONLY", allow_comment: "true"})
      refute has_element?(view, "#share-post[disabled]")

      # Commercial content has to say which kind before it can be posted.
      choose(view, %{privacy_level: "SELF_ONLY", allow_comment: "true", disclose: "true"})
      assert has_element?(view, "#share-post[disabled]")
      assert has_element?(view, "#share-hint", "promotes yourself, a third party, or both")

      # Branded content cannot be "Only me": that choice is cleared.
      choose(view, %{
        privacy_level: "SELF_ONLY",
        allow_comment: "true",
        disclose: "true",
        branded_content: "true"
      })

      assert has_element?(view, ~s|#share-tiktok-privacy option[value="SELF_ONLY"][disabled]|)
      assert has_element?(view, "#share-tiktok-label", "Paid partnership")
      assert has_element?(view, "#share-tiktok-consent", "Branded Content Policy")
      assert has_element?(view, "#share-post[disabled]")

      choose(view, %{
        privacy_level: "SELF_ONLY",
        allow_comment: "true",
        disclose: "true",
        your_brand: "true"
      })

      assert has_element?(view, "#share-tiktok-label", "Promotional content")
      refute has_element?(view, "#share-post[disabled]")

      view |> element("#share-post") |> render_click()

      assert eventually(fn -> has_element?(view, "#share-dialog > #share-results") end)
      assert has_element?(view, "#share-results", "Posting in the background")

      assert %{status: "pending", target_name: "@m3hungry", options: options} =
               Mehungry.Social.VideoPosts.latest(user.id, recipe.id, "tiktok")

      assert options == %{
               "privacy_level" => "SELF_ONLY",
               "allow_comment" => true,
               "allow_duet" => false,
               "allow_stitch" => false,
               "your_brand" => true,
               "branded_content" => false
             }
    end

    test "an account that cannot post today says why", %{conn: conn, recipe: recipe} do
      make_video(recipe)

      Application.put_env(:mehungry, :tiktok_http_stub,
        post: fn _url, _body, _headers ->
          body = %{"data" => %{}, "error" => %{"code" => "spam_risk_too_many_posts"}}
          {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(body)}}
        end
      )

      view = open_tiktok(conn, recipe)

      assert has_element?(view, "#share-tiktok-unavailable", "daily limit")
      refute has_element?(view, "#share-tiktok-settings")
      assert has_element?(view, "#share-post[disabled]")
    end

    test "the connections page offers to connect and to disconnect", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/profile?#{[tab: "connected_accounts"]}")

      assert has_element?(view, "#tiktok-connection", "Connected as @m3hungry")

      view
      |> element(~s|#tiktok-connection button[phx-value-provider="tiktok"]|)
      |> render_click()

      assert Accounts.get_user!(user.id).tiktok_token == %{}
      assert has_element?(view, ~s|#tiktok-connection a[href="/auth/connect/tiktok"]|, "Connect")
    end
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

  describe "posting by hand (networks that aren't connected)" do
    defp stored_video(recipe) do
      base = "https://proj.supabase.co/storage/v1/object/public/media/videos"

      Mehungry.Repo.insert!(%Mehungry.InsightVideo.Video{
        recipe_id: recipe.id,
        video_url: "#{base}/#{recipe.id}.mp4",
        plain_video_url: "#{base}/#{recipe.id}-plain.mp4",
        source_image_url: recipe.image_url,
        headline: "A headline"
      })
    end

    test "Post text opens the caption, ready to copy", %{conn: conn, recipe: recipe} do
      track(true)
      {:ok, view, _html} = live(conn, ~p"/profile")

      refute has_element?(view, "#post_text_modal")
      view |> element("#post-text-#{recipe.id}") |> render_click()

      assert has_element?(view, "#post_text_modal")
      assert view |> element("#post-text-area-#{recipe.id}") |> render() =~ recipe.title
      assert has_element?(view, "#copy-post-text[phx-hook=Copy]")
    end

    test "a ready video can be downloaded, with or without the logo", %{
      conn: conn,
      recipe: recipe
    } do
      track(true)
      video_posting(true)
      recipe = with_cover(recipe)
      stored_video(recipe)

      {:ok, view, _html} = live(conn, ~p"/profile")
      assert has_element?(view, "#video-#{recipe.id}[data-state=ready]")
      assert has_element?(view, "#download-video-#{recipe.id}")
      assert has_element?(view, "#download-plain-video-#{recipe.id}")

      to = conn |> get(~p"/profile/recipes/#{recipe.id}/video/download") |> redirected_to()
      assert to =~ "/#{recipe.id}.mp4?download="
      assert to =~ ".mp4"

      plain =
        conn |> get(~p"/profile/recipes/#{recipe.id}/video/download?plain=1") |> redirected_to()

      assert plain =~ "/#{recipe.id}-plain.mp4?download="
      assert plain =~ "no-logo.mp4"
    end

    test "no download of someone else's video, or while video posting is off", %{
      conn: conn,
      recipe: recipe
    } do
      track(true)
      video_posting(true)
      other = with_cover(recipe_fixture(Mehungry.AccountsFixtures.user_fixture()))
      stored_video(other)

      assert conn |> get(~p"/profile/recipes/#{other.id}/video/download") |> redirected_to() ==
               "/profile?tab=created"

      mine = with_cover(recipe)
      stored_video(mine)
      video_posting(false)

      assert conn |> get(~p"/profile/recipes/#{mine.id}/video/download") |> redirected_to() ==
               "/profile?tab=created"
    end
  end
end
