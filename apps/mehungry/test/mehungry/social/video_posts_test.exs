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
               VideoPosts.queue(ctx.user, ctx.recipe, "tiktok", ctx.video.id)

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

  describe "Facebook Reels" do
    setup ctx do
      on_exit(fn -> Application.delete_env(:mehungry, :facebook_http_stub) end)

      pages = %{
        "Alpha" => %{"id" => "p1", "name" => "Alpha", "access_token" => "tok-1"},
        "Beta" => %{"id" => "p2", "name" => "Beta", "access_token" => "tok-2"}
      }

      {:ok, user} = Accounts.update_user_tokens(ctx.user, %{"facebook_token" => pages})
      %{user: user}
    end

    defp json(status, body),
      do: {:ok, %HTTPoison.Response{status_code: status, body: Jason.encode!(body)}}

    # Facebook's three calls, reported to the test in order.
    defp stub_reels(test_pid, overrides \\ []) do
      Application.put_env(:mehungry, :facebook_http_stub,
        post: fn url, _body, headers, opts ->
          params = opts[:params]
          send(test_pid, {:fb_post, url, Map.new(headers), params})

          cond do
            overrides[:post] && overrides[:post].(url, params) ->
              overrides[:post].(url, params)

            params[:upload_phase] == "start" ->
              json(200, %{"video_id" => "vid-1", "upload_url" => "https://rupload.test/vid-1"})

            params[:upload_phase] == "finish" ->
              json(200, %{"success" => true, "post_id" => "p1_777"})

            true ->
              json(200, %{"success" => true})
          end
        end,
        get: fn _url, _headers, _opts ->
          json(200, overrides[:status] || %{"status" => %{"video_status" => "ready"}})
        end
      )
    end

    test "one attempt and one job per chosen Page; an unknown Page selects nothing", ctx do
      assert {:ok, [first, second]} =
               VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id,
                 target_ids: ["p1", "p2", "someone-elses"]
               )

      assert Enum.sort([
               {first.target_id, first.target_name},
               {second.target_id, second.target_name}
             ]) ==
               [{"p1", "Alpha"}, {"p2", "Beta"}]

      assert length(all_enqueued(worker: SocialVideoPostWorker)) == 2

      assert {:error, :no_target} =
               VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id,
                 target_ids: ["someone-elses"]
               )

      assert {:error, :no_target} =
               VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id)
    end

    test "a Page with a post on its way is refused; another Page is not", ctx do
      {:ok, [_]} =
        VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id, target_ids: ["p1"])

      assert {:error, :already_posting} =
               VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id,
                 target_ids: ["p1", "p2"]
               )

      assert {:ok, [%{target_id: "p2"}]} =
               VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id,
                 target_ids: ["p2"]
               )
    end

    test "start, hand Facebook the file's address, finish as published, record the post", ctx do
      stub_reels(self())

      {:ok, [attempt]} =
        VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id,
          target_ids: ["p1"],
          text: "My own words"
        )

      assert :ok = perform_job(SocialVideoPostWorker, %{attempt_id: attempt.id})

      assert_received {:fb_post, start_url, _headers,
                       %{upload_phase: "start", access_token: "tok-1"}}

      assert start_url =~ "/p1/video_reels"

      assert_received {:fb_post, "https://rupload.test/vid-1", upload_headers, _params}
      assert upload_headers["Authorization"] == "OAuth tok-1"
      assert upload_headers["file_url"] == "https://example.com/v.mp4"

      assert_received {:fb_post, _url, _headers,
                       %{
                         upload_phase: "finish",
                         video_id: "vid-1",
                         video_state: "PUBLISHED",
                         description: "My own words" <> _credit
                       }}

      assert %{status: "posted"} = Repo.get!(VideoPostAttempt, attempt.id)

      assert [post] = RecipePosts.list_for_user(ctx.user.id)
      assert post.platform == "facebook"
      assert post.media_type == "video"
      assert post.remote_id == "p1_777"
      assert {post.target_id, post.target_name} == {"p1", "Alpha"}
    end

    test "without edited text the recipe's caption is the description", ctx do
      stub_reels(self())

      {:ok, [attempt]} =
        VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id, target_ids: ["p1"])

      VideoPosts.run(attempt.id)

      assert_received {:fb_post, _url, _headers,
                       %{upload_phase: "finish", description: description}}

      assert description =~ ctx.recipe.title
    end

    test "a video Facebook rejects while processing fails with Facebook's reason", ctx do
      stub_reels(self(),
        status: %{
          "status" => %{
            "video_status" => "error",
            "processing_phase" => %{"errors" => [%{"message" => "Bad aspect ratio"}]}
          }
        }
      )

      {:ok, [attempt]} =
        VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id, target_ids: ["p1"])

      VideoPosts.run(attempt.id)

      attempt = Repo.get!(VideoPostAttempt, attempt.id)
      assert attempt.status == "failed"
      assert RecipePosts.list_for_user(ctx.user.id) == []

      assert %{state: :failed, name: "Alpha"} =
               ShareDialog.video_status(ctx.user, ctx.recipe, "facebook")
    end

    test "a refused upload stops before anything is published", ctx do
      stub_reels(self(),
        post: fn url, _params ->
          if url =~ "rupload",
            do: json(400, %{"error" => %{"message" => "Could not fetch the file"}}),
            else: nil
        end
      )

      {:ok, [attempt]} =
        VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id, target_ids: ["p1"])

      VideoPosts.run(attempt.id)

      attempt = Repo.get!(VideoPostAttempt, attempt.id)
      assert attempt.status == "failed"
      assert attempt.error =~ "Could not fetch the file"
      refute_received {:fb_post, _url, _headers, %{upload_phase: "finish"}}
    end

    test "a video still processing when the wait ends counts as posted", ctx do
      stub_reels(self(), status: %{"status" => %{"video_status" => "processing"}})

      {:ok, [attempt]} =
        VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id, target_ids: ["p1"])

      VideoPosts.run(attempt.id)
      assert %{status: "posted"} = Repo.get!(VideoPostAttempt, attempt.id)
    end

    test "a Page disconnected since the post was queued fails in words", ctx do
      {:ok, [attempt]} =
        VideoPosts.queue(ctx.user, ctx.recipe, "facebook", ctx.video.id, target_ids: ["p1"])

      {:ok, _user} = Accounts.update_user_tokens(ctx.user, %{"facebook_token" => %{}})
      VideoPosts.run(attempt.id)

      assert %{status: "failed", error: error} = Repo.get!(VideoPostAttempt, attempt.id)
      assert error =~ "no longer connected"
    end

    test "the dialog queues the chosen Pages", ctx do
      assert {:ok, results} =
               ShareDialog.post(ctx.user, ctx.recipe, "facebook",
                 image: :video,
                 target_ids: ["p1", "p2"]
               )

      assert Enum.sort(Enum.map(results, & &1.name)) == ["Alpha", "Beta"]
      assert Enum.all?(results, &(&1.ok and &1.pending))
    end
  end

  describe "Pinterest video pins" do
    setup ctx do
      on_exit(fn -> Application.delete_env(:mehungry, :pinterest_http_stub) end)

      {:ok, user} =
        Accounts.update_user_tokens(ctx.user, %{
          "pinterest_token" => %{"access_token" => "pin-tok", "refresh_token" => "r"}
        })

      %{user: user}
    end

    defp resp(status, body),
      do: {:ok, %HTTPoison.Response{status_code: status, body: body}}

    # Pinterest's calls, reported to the test. `media` is the answers to the
    # status reads, in order (the last one repeats).
    defp stub_pinterest(test_pid, opts \\ []) do
      {:ok, statuses} = Agent.start_link(fn -> opts[:media] || ["succeeded"] end)

      Application.put_env(:mehungry, :pinterest_http_stub,
        get: fn url, _headers ->
          cond do
            url == "https://example.com/v.mp4" ->
              resp(200, "MP4BYTES")

            url =~ "/media/" ->
              status =
                Agent.get_and_update(statuses, fn
                  [only] -> {only, [only]}
                  [next | rest] -> {next, rest}
                end)

              send(test_pid, {:media_status, status})
              resp(200, Jason.encode!(%{"media_id" => "m1", "status" => status}))
          end
        end,
        post: fn url, body, _headers ->
          cond do
            url =~ ~r{/media$} ->
              send(test_pid, {:register, Jason.decode!(body)})

              resp(
                201,
                Jason.encode!(%{
                  "media_id" => "m1",
                  "upload_url" => "https://upload.test/bucket",
                  "upload_parameters" => %{"key" => "uploads/x", "policy" => "p"}
                })
              )

            url == "https://upload.test/bucket" ->
              send(test_pid, {:upload, body})
              resp(204, "")

            url =~ ~r{/pins$} ->
              pin = Jason.decode!(body)
              send(test_pid, {:pin, pin})
              (opts[:pin] && opts[:pin].(pin)) || resp(201, Jason.encode!(%{"id" => "pin-55"}))
          end
        end
      )
    end

    defp queue_pin!(ctx, opts \\ []) do
      {:ok, [attempt]} =
        VideoPosts.queue(
          ctx.user,
          ctx.recipe,
          "pinterest",
          ctx.video.id,
          [target_ids: ["b7"], target_name: "Salads"] ++ opts
        )

      attempt
    end

    test "needs a board and a connection", ctx do
      assert {:error, :no_target} =
               VideoPosts.queue(ctx.user, ctx.recipe, "pinterest", ctx.video.id)

      {:ok, user} = Accounts.update_user_tokens(ctx.user, %{"pinterest_token" => nil})

      assert {:error, :not_connected} =
               VideoPosts.queue(user, ctx.recipe, "pinterest", ctx.video.id, target_ids: ["b7"])
    end

    test "uploads the file, waits for Pinterest, then pins it to the board", ctx do
      stub_pinterest(self(), media: ["registered", "processing", "succeeded"])
      attempt = queue_pin!(ctx, text: "My own words")

      assert :ok = perform_job(SocialVideoPostWorker, %{attempt_id: attempt.id})

      assert_received {:register, %{"media_type" => "video"}}

      # Pinterest's own form fields first, the file last.
      assert_received {:upload, {:multipart, parts}}
      assert {"key", "uploads/x"} in parts
      assert {"policy", "p"} in parts

      assert {"file", "MP4BYTES", _disposition, [{"Content-Type", "video/mp4"}]} =
               List.last(parts)

      assert_received {:media_status, "registered"}
      assert_received {:media_status, "processing"}
      assert_received {:media_status, "succeeded"}

      assert_received {:pin, pin}
      assert pin["board_id"] == "b7"
      assert pin["description"] =~ "My own words"
      assert pin["title"] not in [nil, ""]
      assert pin["link"] =~ "#{ctx.recipe.id}"

      assert pin["media_source"] == %{
               "source_type" => "video_id",
               "media_id" => "m1",
               "cover_image_key_frame_time" => 8
             }

      assert %{status: "posted"} = Repo.get!(VideoPostAttempt, attempt.id)

      assert [post] = RecipePosts.list_for_user(ctx.user.id)
      assert post.platform == "pinterest"
      assert post.media_type == "video"
      assert post.remote_id == "pin-55"
      assert {post.target_id, post.target_name} == {"b7", "Salads"}
    end

    test "a refused frame cover is tried again with the recipe's photo", ctx do
      stub_pinterest(self(),
        pin: fn pin ->
          if pin["media_source"]["cover_image_key_frame_time"],
            do: resp(400, ~s({"message":"cover_image_url is required"})),
            else: nil
        end
      )

      attempt = queue_pin!(ctx)
      VideoPosts.run(attempt.id)

      assert_received {:pin, %{"media_source" => %{"cover_image_key_frame_time" => 8}}}
      assert_received {:pin, %{"media_source" => %{"cover_image_url" => @cover} = source}}
      refute Map.has_key?(source, "cover_image_key_frame_time")

      assert %{status: "posted"} = Repo.get!(VideoPostAttempt, attempt.id)
    end

    test "a video still processing when the wait ends makes no pin", ctx do
      stub_pinterest(self(), media: ["processing"])
      attempt = queue_pin!(ctx)
      VideoPosts.run(attempt.id)

      attempt = Repo.get!(VideoPostAttempt, attempt.id)
      assert attempt.status == "failed"
      assert attempt.error =~ "still processing"
      refute_received {:pin, _pin}
    end

    test "a video Pinterest cannot process makes no pin", ctx do
      stub_pinterest(self(), media: ["failed"])
      attempt = queue_pin!(ctx)
      VideoPosts.run(attempt.id)

      assert %{status: "failed", error: error} = Repo.get!(VideoPostAttempt, attempt.id)
      assert error =~ "could not use this video"
      refute_received {:pin, _pin}
    end

    test "the dialog queues the pin for the chosen board", ctx do
      assert {:ok, [%{name: "Salads", ok: true, pending: true}]} =
               ShareDialog.post(ctx.user, ctx.recipe, "pinterest",
                 image: :video,
                 target_ids: ["b7"],
                 target_name: "Salads"
               )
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
      assert %{id: ^id} = ShareDialog.video_option(ctx.user, ctx.recipe, "facebook")
      assert %{id: ^id} = ShareDialog.video_option(ctx.user, ctx.recipe, "pinterest")
      assert ShareDialog.video_option(ctx.user, ctx.recipe, "tiktok") == nil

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
