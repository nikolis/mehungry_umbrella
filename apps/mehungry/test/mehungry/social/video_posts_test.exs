defmodule Mehungry.Social.VideoPostsTest do
  # Flips global app config (platform switches, the Instagram stub), so not async.
  use Mehungry.DataCase, async: false
  use Oban.Testing, repo: Mehungry.Repo

  import Ecto.Query
  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Accounts
  alias Mehungry.Food
  alias Mehungry.InsightVideo.Video
  alias Mehungry.ObanWorkers.SocialVideoPostWorker
  alias Mehungry.Repo
  alias Mehungry.Social.Instagram.Token
  alias Mehungry.Social.{RecipePosts, ShareDialog, VideoPostAttempt, VideoPosts}

  @cover "https://example.com/cover.jpg"

  setup do
    previous = Application.get_env(:mehungry, :social_platforms)
    previous_video = Application.get_env(:mehungry, :social_video_posting)

    on_exit(fn ->
      Application.put_env(:mehungry, :social_platforms, previous)
      Application.put_env(:mehungry, :social_video_posting, previous_video)
      Application.delete_env(:mehungry, :instagram_stub)
    end)

    Application.put_env(:mehungry, :social_platforms,
      facebook: true,
      instagram: true,
      pinterest: true
    )

    Application.put_env(:mehungry, :social_video_posting, true)

    user = connect_instagram(user_fixture())
    recipe = recipe_fixture(user)
    Repo.update_all(from(r in Food.Recipe, where: r.id == ^recipe.id), set: [image_url: @cover])
    recipe = Food.get_recipe_no_caching!(recipe.id)

    video =
      Repo.insert!(%Video{
        recipe_id: recipe.id,
        video_url: "https://example.com/v.mp4",
        source_image_url: @cover,
        headline: "A headline"
      })

    %{user: user, recipe: recipe, video: video}
  end

  defp connect_instagram(user) do
    token =
      %{"access_token" => "tok", "token_type" => "bearer", "expires_in" => 5_184_000}
      |> Token.build("42")
      |> Map.put("username", "m3hungryapp")

    {:ok, user} = Accounts.update_user_tokens(user, %{"instagram_token" => token})
    user
  end

  defp stub(overrides), do: Application.put_env(:mehungry, :instagram_stub, overrides)

  defp queue!(user, recipe, video, opts \\ []) do
    {:ok, [attempt]} = VideoPosts.queue(user, recipe, "instagram", video.id, opts)
    attempt
  end

  describe "queue/5" do
    test "writes a pending attempt and a job for it", ctx do
      attempt = queue!(ctx.user, ctx.recipe, ctx.video)

      assert %VideoPostAttempt{status: "pending", platform: "instagram"} = attempt
      assert attempt.target_id == "42"
      assert attempt.target_name == "@m3hungryapp"
      assert attempt.text == nil
      assert_enqueued(worker: SocialVideoPostWorker, args: %{attempt_id: attempt.id})
    end

    # The fixture recipe credits another author, and that credit is required.
    test "keeps the author's text, with the required source credit", ctx do
      attempt = queue!(ctx.user, ctx.recipe, ctx.video, text: "  My own words  ")
      assert attempt.text == "My own words\n\nSource: another author"
    end

    test "refuses another person's recipe", ctx do
      other = connect_instagram(user_fixture())

      assert {:error, :not_owner} =
               VideoPosts.queue(other, ctx.recipe, "instagram", ctx.video.id)

      refute_enqueued(worker: SocialVideoPostWorker)
    end

    test "refuses when video posting is off, and on a network without video", ctx do
      assert {:error, :video_posting_disabled} =
               VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id)

      Application.put_env(:mehungry, :social_video_posting, :owner_only)

      assert {:error, :video_posting_disabled} =
               VideoPosts.queue(ctx.user, ctx.recipe, "instagram", ctx.video.id)
    end

    test "refuses without a connected account", ctx do
      {:ok, user} = Accounts.update_user_tokens(ctx.user, %{"instagram_token" => nil})

      assert {:error, :not_connected} =
               VideoPosts.queue(user, ctx.recipe, "instagram", ctx.video.id)
    end

    test "refuses a second post while the first is on its way", ctx do
      queue!(ctx.user, ctx.recipe, ctx.video)

      assert {:error, :already_posting} =
               VideoPosts.queue(ctx.user, ctx.recipe, "instagram", ctx.video.id)
    end
  end

  describe "run/1" do
    test "posts the Reel, records the post as a video and marks the attempt posted", ctx do
      test_pid = self()

      stub(
        create_reel_container: fn user_id, _token, video_url, caption ->
          send(test_pid, {:reel, user_id, video_url, caption})
          {:ok, "reel-1"}
        end,
        publish_media_container: fn "42", _token, "reel-1" -> {:ok, "media-9"} end
      )

      RecipePosts.subscribe(ctx.user.id)
      attempt = queue!(ctx.user, ctx.recipe, ctx.video, text: "My own words")

      assert :ok = perform_job(SocialVideoPostWorker, %{attempt_id: attempt.id})

      assert_received {:reel, "42", "https://example.com/v.mp4", "My own words" <> _credit}

      attempt = Repo.get!(VideoPostAttempt, attempt.id)
      assert attempt.status == "posted"
      assert VideoPosts.state(attempt) == :posted

      assert [post] = RecipePosts.list_for_user(ctx.user.id)
      assert post.id == attempt.recipe_social_post_id
      assert post.platform == "instagram"
      assert post.media_type == "video"
      assert post.remote_id == "media-9"
      assert post.target_name == "@m3hungryapp"

      user_id = ctx.user.id
      assert_received {:social_posts_updated, ^user_id}
    end

    test "waits while Instagram processes the video", ctx do
      {:ok, checks} = Agent.start_link(fn -> 0 end)

      stub(
        container_status: fn _token, _id ->
          case Agent.get_and_update(checks, &{&1, &1 + 1}) do
            0 -> {:ok, "IN_PROGRESS"}
            _ -> {:ok, "FINISHED"}
          end
        end
      )

      attempt = queue!(ctx.user, ctx.recipe, ctx.video)
      VideoPosts.run(attempt.id)

      assert Repo.get!(VideoPostAttempt, attempt.id).status == "posted"
      assert Agent.get(checks, & &1) == 2
    end

    test "a video still not ready is a failure, never published blind", ctx do
      test_pid = self()

      stub(
        container_status: fn _token, _id -> {:ok, "IN_PROGRESS"} end,
        publish_media_container: fn _user, _token, _id ->
          send(test_pid, :published)
          {:ok, "x"}
        end
      )

      attempt = queue!(ctx.user, ctx.recipe, ctx.video)
      VideoPosts.run(attempt.id)

      attempt = Repo.get!(VideoPostAttempt, attempt.id)
      assert attempt.status == "failed"
      assert attempt.error =~ "still processing"
      refute_received :published
      assert RecipePosts.list_for_user(ctx.user.id) == []
    end

    test "a video Instagram rejects fails with its reason in words", ctx do
      stub(container_status: fn _token, _id -> {:ok, "ERROR"} end)

      attempt = queue!(ctx.user, ctx.recipe, ctx.video)
      VideoPosts.run(attempt.id)

      attempt = Repo.get!(VideoPostAttempt, attempt.id)
      assert attempt.status == "failed"
      assert attempt.error =~ "could not use this video"
      assert VideoPosts.state(attempt) == :failed
    end

    test "the network's own error message is kept", ctx do
      stub(
        create_reel_container: fn _user, _token, _url, _caption ->
          {:error, {:http_error, 400, %{"error" => %{"message" => "Unsupported format"}}}}
        end
      )

      attempt = queue!(ctx.user, ctx.recipe, ctx.video)
      VideoPosts.run(attempt.id)

      assert Repo.get!(VideoPostAttempt, attempt.id).error =~ "Unsupported format"
    end

    test "an attempt is never posted twice", ctx do
      test_pid = self()

      stub(
        create_reel_container: fn _user, _token, _url, _caption ->
          send(test_pid, :created)
          {:ok, "reel-1"}
        end
      )

      attempt = queue!(ctx.user, ctx.recipe, ctx.video)
      VideoPosts.run(attempt.id)
      VideoPosts.run(attempt.id)

      assert_received :created
      refute_received :created
    end
  end

  describe "state/1" do
    test "an attempt that never reported back is unknown, not posting forever", ctx do
      attempt = queue!(ctx.user, ctx.recipe, ctx.video)
      assert VideoPosts.state(attempt) == :posting

      old = NaiveDateTime.add(NaiveDateTime.utc_now(), -3600) |> NaiveDateTime.truncate(:second)
      assert VideoPosts.state(%{attempt | status: "posting", updated_at: old}) == :unknown
    end
  end

  describe "the share dialog" do
    test "offers the video only on a network that takes one, to a person who may post it", ctx do
      assert %{id: id, url: "https://example.com/v.mp4"} =
               ShareDialog.video_option(ctx.user, ctx.recipe, "instagram")

      assert id == ctx.video.id
      assert ShareDialog.video_option(ctx.user, ctx.recipe, "facebook") == nil

      Application.put_env(:mehungry, :social_video_posting, :owner_only)
      assert ShareDialog.video_option(ctx.user, ctx.recipe, "instagram") == nil
    end

    test "does not offer a video made from an earlier cover", ctx do
      recipe = %{ctx.recipe | image_url: "https://example.com/new-cover.jpg"}
      assert ShareDialog.video_option(ctx.user, recipe, "instagram") == nil
    end

    test "post/4 with image: :video queues the post and says so", ctx do
      assert {:ok, [%{name: "@m3hungryapp", ok: true, pending: true, message: nil}]} =
               ShareDialog.post(ctx.user, ctx.recipe, "instagram", image: :video, text: "Hi")

      assert [%{args: %{"attempt_id" => attempt_id}}] =
               all_enqueued(worker: SocialVideoPostWorker)

      assert Repo.get!(VideoPostAttempt, attempt_id).text =~ ~r/^Hi/
      assert %{state: :posting} = ShareDialog.video_status(ctx.user, ctx.recipe, "instagram")
    end

    test "post/4 with image: :video and no video to post is refused", ctx do
      Repo.delete!(ctx.video)

      assert {:error, :no_video} =
               ShareDialog.post(ctx.user, ctx.recipe, "instagram", image: :video)
    end

    test "video_status/3 reports a failure and is silent after a success", ctx do
      assert ShareDialog.video_status(ctx.user, ctx.recipe, "instagram") == nil

      stub(container_status: fn _token, _id -> {:ok, "ERROR"} end)
      attempt = queue!(ctx.user, ctx.recipe, ctx.video)
      VideoPosts.run(attempt.id)

      assert %{state: :failed, message: message} =
               ShareDialog.video_status(ctx.user, ctx.recipe, "instagram")

      assert message =~ "could not use this video"

      Application.delete_env(:mehungry, :instagram_stub)
      attempt = queue!(ctx.user, ctx.recipe, ctx.video)
      VideoPosts.run(attempt.id)
      assert ShareDialog.video_status(ctx.user, ctx.recipe, "instagram") == nil
    end
  end
end
