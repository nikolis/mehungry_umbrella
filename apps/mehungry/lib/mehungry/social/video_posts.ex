defmodule Mehungry.Social.VideoPosts do
  @moduledoc """
  Posting a recipe's insight video (`Mehungry.InsightVideo`) to a social network.

  An image post is answered within seconds, so the share dialog waits for it. A
  video is different: the network fetches and processes it first, which takes
  from half a minute to several minutes. So a video post is **queued**
  (`queue/5` → `Mehungry.ObanWorkers.SocialVideoPostWorker` → `run/1`), and each
  one is a `Mehungry.Social.VideoPostAttempt` row that keeps the outcome where
  the person can find it later (`latest/3`, `state/1`) — the dialog may be long
  closed when the post lands or fails.

  The rules are the ones for image posts (`Mehungry.Social.check_share/3`: own
  recipes only, not private, the network enabled), plus the video rollout
  switch (`Mehungry.Social.video_posting_enabled?/1`). A successful post is
  recorded like any other (`Mehungry.Social.RecipePosts`, `media_type: "video"`).

  Networks: Instagram Reels, Facebook Reels, Pinterest video pins and TikTok
  (`Mehungry.Social.video_platforms/0`). TikTok is the one that asks the person
  for settings per post (who can see it, comments, …): they are checked when
  the post is queued and kept on the attempt (`options`).
  """

  import Ecto.Query, warn: false

  alias Mehungry.Accounts
  alias Mehungry.Food
  alias Mehungry.InsightVideo.Video

  alias Mehungry.ObanWorkers.{
    FacebookLinkCommentWorker,
    SocialPostStatsWorker,
    SocialVideoPostWorker
  }

  alias Mehungry.Repo
  alias Mehungry.Social

  alias Mehungry.Social.{
    Facebook,
    Instagram,
    Pinterest,
    PostPreview,
    RecipePosts,
    ShareDialog,
    TikTok,
    VideoPostAttempt
  }

  # A job that has not reported back after this long died with its machine (a
  # deploy, a crash): the attempt's outcome is then unknown, not "still posting".
  @stale_after_minutes 20

  @doc """
  Queues `recipe`'s video `video_id` to be posted to `platform` for `user`.
  Returns `{:ok, [attempt]}` — one per destination — or, before anything is
  queued, `{:error, reason}`: `:video_posting_disabled`, `:not_owner`,
  `:private_recipe`, `:platform_disabled`, `:not_connected`, `:no_target`
  (Facebook: none of the person's Pages chosen), or `:already_posting` (the
  same video post to one of the destinations is still on its way).

  `opts[:text]` is the author's edited text (nil: the generated caption);
  `opts[:target_ids]` the chosen Facebook Pages or the Pinterest board (with
  its name in `opts[:target_name]`); Instagram and TikTok post as the account
  in use.

  TikTok also takes `opts[:tiktok]`, the person's choices for this post
  (`Mehungry.Social.TikTok.PostSettings.validate/2`), checked against what the
  account allows right now. That adds `:no_privacy_level`,
  `:invalid_privacy_level`, `:disclosure_incomplete`,
  `:branded_content_private`, `:video_too_long`, and TikTok's own refusals as
  `{:tiktok, code, message}` (the account may not post today, …).
  """
  def queue(user, recipe, platform, video_id, opts \\ []) do
    with :ok <- allowed(user, platform),
         :ok <- Social.check_share(user, recipe, platform),
         {:ok, targets} <- targets(platform, user, opts),
         :ok <- not_already_posting(user, recipe, platform, targets),
         {:ok, options} <- options(platform, user, opts) do
      text = PostPreview.final_text(recipe, platform, opts[:text])

      Repo.transaction(fn ->
        Enum.map(targets, fn target ->
          attempt =
            %VideoPostAttempt{}
            |> VideoPostAttempt.changeset(%{
              user_id: user.id,
              recipe_id: recipe.id,
              video_id: video_id,
              platform: platform,
              target_id: target.id,
              target_name: target.name,
              text: text,
              options: options,
              status: "pending"
            })
            |> Repo.insert!()

          %{attempt_id: attempt.id} |> SocialVideoPostWorker.new() |> Oban.insert!()
          attempt
        end)
      end)
    end
  end

  defp allowed(user, platform) do
    if platform in Social.video_platforms() and Social.video_posting_enabled?(user),
      do: :ok,
      else: {:error, :video_posting_disabled}
  end

  # Instagram posts as the account in use, like an image post.
  defp targets("instagram", user, _opts) do
    token = user.instagram_token || %{}

    if Instagram.Token.connected?(token) do
      name = if token["username"], do: "@" <> token["username"], else: "Instagram"
      {:ok, [%{id: token["user_id"] && to_string(token["user_id"]), name: name}]}
    else
      {:error, :not_connected}
    end
  end

  # Only the person's own stored Pages: an id that is not theirs selects nothing.
  defp targets("facebook", user, opts) do
    ids = opts |> Keyword.get(:target_ids, []) |> List.wrap() |> Enum.map(&to_string/1)

    case Enum.filter(facebook_pages(user), &(&1["id"] in ids)) do
      [] -> {:error, :no_target}
      pages -> {:ok, Enum.map(pages, &%{id: &1["id"], name: &1["name"] || "Facebook"})}
    end
  end

  defp targets("pinterest", user, opts) do
    board = opts |> Keyword.get(:target_ids, []) |> List.wrap() |> List.first()

    cond do
      (user.pinterest_token || %{})["access_token"] in [nil, ""] -> {:error, :not_connected}
      board in [nil, ""] -> {:error, :no_target}
      true -> {:ok, [%{id: to_string(board), name: opts[:target_name] || "Pinterest"}]}
    end
  end

  # TikTok posts as the connected account.
  defp targets("tiktok", user, _opts) do
    token = user.tiktok_token || %{}

    if TikTok.Token.connected?(token),
      do: {:ok, [%{id: token["open_id"], name: TikTok.Token.display_name(token)}]},
      else: {:error, :not_connected}
  end

  defp facebook_pages(user) do
    for %{"id" => _} = page <- Map.values(user.facebook_token || %{}), do: page
  end

  # The person's choices for this post, where the network asks for any. TikTok
  # is asked what the account allows now, not what the screen was shown.
  defp options("tiktok", user, opts) do
    with {:ok, creator_info} <- TikTok.creator_info(user) do
      TikTok.PostSettings.validate(opts[:tiktok], creator_info)
    end
  end

  defp options(_platform, _user, _opts), do: {:ok, %{}}

  defp not_already_posting(user, recipe, platform, targets) do
    ids = Enum.map(targets, & &1.id)

    posting? =
      user.id
      |> latest_per_target(recipe.id, platform)
      |> Enum.any?(&(&1.target_id in ids and state(&1) == :posting))

    if posting?, do: {:error, :already_posting}, else: :ok
  end

  @doc """
  The newest attempt to post this recipe's video to each destination on
  `platform` (each Facebook Page; the Instagram account), newest first.
  """
  def latest_per_target(user_id, recipe_id, platform) do
    from(a in VideoPostAttempt,
      where: a.user_id == ^user_id and a.recipe_id == ^recipe_id and a.platform == ^platform,
      order_by: [desc: a.id]
    )
    |> Repo.all()
    |> Enum.uniq_by(& &1.target_id)
  end

  @doc "The newest attempt to post this recipe's video to `platform`, or nil."
  def latest(user_id, recipe_id, platform) do
    Repo.one(
      from(a in VideoPostAttempt,
        where: a.user_id == ^user_id and a.recipe_id == ^recipe_id and a.platform == ^platform,
        order_by: [desc: a.id],
        limit: 1
      )
    )
  end

  @doc """
  A person's video posts that did not (yet) go through, for the posting ledger:
  `%{recipe_id => [%{platform:, state: :posting | :failed | :unknown, name:,
  message:}]}`. One entry per destination, from its newest attempt; a
  destination whose newest attempt was posted has nothing to say. Takes one
  user id or a list (a person and their recipe partners).
  """
  def open_by_recipe(user_id) when is_integer(user_id), do: open_by_recipe([user_id])

  def open_by_recipe(user_ids) when is_list(user_ids) do
    from(a in VideoPostAttempt, where: a.user_id in ^user_ids, order_by: [desc: a.id])
    |> Repo.all()
    |> Enum.uniq_by(&{&1.recipe_id, &1.platform, &1.target_id})
    |> Enum.reject(&(&1.status == "posted"))
    |> Enum.map(
      &%{
        recipe_id: &1.recipe_id,
        platform: &1.platform,
        state: state(&1),
        name: &1.target_name,
        message: &1.error
      }
    )
    |> Enum.group_by(& &1.recipe_id)
  end

  @doc """
  Where an attempt stands: `:posting` (queued or running), `:posted`, `:failed`,
  or `:unknown` — it was running and never reported back, so the post may or
  may not have been made.
  """
  def state(%VideoPostAttempt{status: "posted"}), do: :posted
  def state(%VideoPostAttempt{status: "failed"}), do: :failed

  def state(%VideoPostAttempt{updated_at: updated_at}) do
    age = NaiveDateTime.diff(NaiveDateTime.utc_now(), updated_at, :minute)
    if age >= @stale_after_minutes, do: :unknown, else: :posting
  end

  # ── The job ─────────────────────────────────────────────────────────────

  @doc """
  Makes the post for one queued attempt and writes the outcome onto it. Called
  by `SocialVideoPostWorker`; blocks for as long as the network takes to
  process the video.

  Only a `"pending"` attempt is posted, and it is marked `"posting"` first, so
  an attempt can never be posted twice (a job that died mid-post is not run
  again: the post may already be out).
  """
  def run(attempt_id) do
    with %VideoPostAttempt{status: "pending"} = attempt <- Repo.get(VideoPostAttempt, attempt_id),
         {:ok, attempt} <- save(attempt, %{status: "posting"}) do
      outcome =
        case post(attempt) do
          {:ok, post} -> save(attempt, %{status: "posted", recipe_social_post_id: post.id})
          {:error, reason} -> save(attempt, %{status: "failed", error: error_message(reason)})
        end

      RecipePosts.broadcast_updated(attempt.user_id)
      outcome
    else
      _not_pending -> :ok
    end
  end

  defp post(attempt) do
    user = Accounts.get_user!(attempt.user_id)
    recipe = Food.get_recipe_no_caching!(attempt.recipe_id)

    with :ok <- allowed(user, attempt.platform),
         :ok <- Social.check_share(user, recipe, attempt.platform),
         %Video{} = video <- Repo.get(Video, attempt.video_id) || {:error, :no_video},
         video_url when is_binary(video_url) <-
           Social.video_url(video, attempt.platform) || {:error, :no_video},
         {:ok, posted} <- post_to(attempt, user, recipe, video_url),
         {:ok, post} <-
           RecipePosts.record(%{
             user_id: user.id,
             recipe_id: recipe.id,
             platform: attempt.platform,
             media_type: "video",
             remote_id: to_string(posted.remote_id),
             target_id: posted.target_id || attempt.target_id,
             target_name: posted.target_name || attempt.target_name,
             permalink: posted[:permalink]
           }) do
      SocialPostStatsWorker.enqueue(user.id)
      {:ok, post}
    end
  rescue
    # A crash must still leave the attempt with an outcome, not "posting" forever.
    error -> {:error, Exception.message(error)}
  end

  # The Page is looked up again now: it may have been disconnected since the
  # post was queued. The `post_id` is what reactions and insights hang off.
  defp post_to(%{platform: "facebook"} = attempt, user, recipe, video_url) do
    with %{} = page <-
           Enum.find(facebook_pages(user), &(&1["id"] == attempt.target_id)) ||
             {:error, :not_connected},
         description = attempt.text || Facebook.caption(recipe),
         {:ok, posted} <- Facebook.post_reel(page, video_url, description) do
      # A Reel goes on processing after it is published; comment once it settles.
      FacebookLinkCommentWorker.enqueue(
        user.id,
        page["id"],
        posted.post_id || posted.video_id,
        recipe.id,
        delay: 120
      )

      {:ok,
       %{
         remote_id: posted.post_id || posted.video_id,
         target_id: page["id"],
         target_name: page["name"]
       }}
    end
  end

  defp post_to(%{platform: "pinterest"} = attempt, user, recipe, video_url) do
    with {:ok, pin} <-
           Pinterest.create_video_pin(user, recipe, attempt.target_id, video_url,
             description: attempt.text
           ),
         id when id not in [nil, ""] <- pin["id"] || {:error, :no_post_id} do
      {:ok, %{remote_id: id, target_id: attempt.target_id, target_name: attempt.target_name}}
    end
  end

  defp post_to(%{platform: "instagram", text: text}, user, recipe, video_url) do
    with {:ok, posted} <- Instagram.post_reel(user, recipe, video_url, caption: text) do
      {:ok,
       %{
         remote_id: posted.media_id,
         target_id: posted[:account_id],
         target_name: posted[:username] && "@" <> posted[:username]
       }}
    end
  end

  # A post only the person can see has no public id; TikTok's id for the
  # publishing itself stands in for it, and there is no link to give.
  defp post_to(%{platform: "tiktok"} = attempt, user, recipe, video_url) do
    post_info =
      TikTok.PostSettings.post_info(attempt.options, attempt.text || TikTok.caption(recipe))

    with {:ok, posted} <- TikTok.post_video(user, video_url, post_info) do
      username = (user.tiktok_token || %{})["username"]

      permalink =
        if posted.post_id && username,
          do: "https://www.tiktok.com/@#{username}/video/#{posted.post_id}"

      {:ok,
       %{
         remote_id: posted.post_id || posted.publish_id,
         target_id: attempt.target_id,
         target_name: attempt.target_name,
         permalink: permalink
       }}
    end
  end

  defp error_message(:tiktok_still_processing),
    do:
      "TikTok was still processing the video after several minutes. It may still appear: check your TikTok profile before posting again."

  defp error_message(:video_too_large), do: "The video file is too large to post."

  defp error_message(:media_not_ready),
    do: "The network was still processing the video after several minutes. Post it again."

  defp error_message({:video_download, _status}),
    do: "The video file could not be read from storage. Make a new video and post again."

  defp error_message({:media_failed, _status}),
    do: "The network could not use this video. Make a new video and post again."

  defp error_message(:no_video_id), do: "Facebook did not accept the video upload. Post it again."

  defp error_message(:not_connected),
    do: "This account is no longer connected. Reconnect it in your profile settings."

  defp error_message(:no_video), do: "The video no longer exists. Make a new one and post again."
  defp error_message(:not_owner), do: "You can only post your own recipes."

  defp error_message(:private_recipe),
    do: "This recipe is private. Make it public before posting it."

  defp error_message(reason) when reason in [:platform_disabled, :video_posting_disabled],
    do: "Posting videos to this network is currently unavailable."

  defp error_message(reason), do: ShareDialog.error_message(reason)

  defp save(attempt, attrs), do: attempt |> VideoPostAttempt.changeset(attrs) |> Repo.update()
end
