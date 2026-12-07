defmodule Mehungry.Social do
  @moduledoc """
  Social publishing platform registry + global enablement flags.

  A platform can be disabled globally (e.g. while the platform app itself is
  broken / under review) via:

      config :mehungry, :social_platforms,
        facebook: true,
        instagram: false,
        pinterest: false

  A platform may also be `:owner_only` — enabled for the owner account
  (`:admin_email`) and its recipe partners (`Mehungry.Accounts.RecipePartners`)
  alone; see `platform_enabled?/2`. `:social_platforms_disabled`
  (a list of platform atoms, set at runtime from `SOCIAL_PLATFORMS_DISABLED`)
  forces platforms off on top of these settings.

  A platform absent from the config defaults to **enabled**, so leaving the key
  unset preserves the previous "all platforms on" behaviour. Disabling a
  platform hides its user-facing share entry points and makes both the bot
  publisher and the user-flow components skip it — no posts are attempted.
  """

  @platforms ["facebook", "instagram", "pinterest"]

  @platform_atoms %{
    "facebook" => :facebook,
    "instagram" => :instagram,
    "pinterest" => :pinterest,
    "tiktok" => :tiktok
  }

  @doc """
  The networks a recipe can be posted to as an image (and, where
  `video_platforms/0` says so, as a video too), enabled or not. TikTok is not
  one of them: it takes the video only (`video_only_platforms/0`).
  """
  def all_platforms, do: @platforms

  @doc "The subset of `all_platforms/0` currently enabled by config."
  def enabled_platforms, do: Enum.filter(@platforms, &platform_enabled?/1)

  @doc """
  Whether `platform` (an atom or string like `"instagram"`) is enabled **for
  everyone**. Unknown platforms are treated as disabled; known platforms default
  to enabled when not present in `:social_platforms` config.

  A platform set to `:owner_only` is not enabled here — it is a private rollout,
  see `platform_enabled?/2`. Use this arity where there is no acting person (the
  bot publisher, anonymous share menus).
  """
  def platform_enabled?(platform), do: setting(platform) == true

  @doc """
  Whether `platform` is enabled for `user`: on for everyone, or `:owner_only`
  and `user` is the owner (`config :mehungry, :admin_email`) or one of the
  owner's recipe partners. `:owner_only` is
  how a platform is tried in production before it is opened up (e.g. Instagram
  ahead of Meta's App Review).
  """
  def platform_enabled?(platform, user) do
    case setting(platform) do
      true -> true
      :owner_only -> owner?(user)
      _ -> false
    end
  end

  @doc """
  Whether `user` gets the post-tracking surface (the redesigned Created tab with
  where each recipe was posted and its statistics). `config :mehungry,
  :social_post_tracking` — `true`, `false` or `:owner_only` (the default while
  Meta's App Review is pending; the owner and their recipe partners).
  """
  def post_tracking_enabled?(user) do
    case Application.get_env(:mehungry, :social_post_tracking, false) do
      true -> true
      :owner_only -> owner?(user)
      _ -> false
    end
  end

  @doc """
  The networks a recipe's insight video can be posted to.
  """
  def video_platforms, do: ["instagram", "facebook", "pinterest", "tiktok"]

  @doc """
  The video networks that take nothing else: there is no image post to them,
  and `share_recipe/4` does not know them.
  """
  def video_only_platforms, do: ["tiktok"]

  @doc """
  The networks that get the video **without the m3hungry mark**
  (`recipe_insight_videos.plain_video_url`): TikTok does not allow an app to
  put its own brand name, logo or link on what it posts.
  """
  def plain_video_platforms, do: ["tiktok"]

  @doc """
  The file of `video` that goes to `platform`, or nil when there is none — a
  video made before the unmarked version existed has nothing for TikTok.
  """
  def video_url(%{} = video, platform) do
    url = if platform in plain_video_platforms(), do: video.plain_video_url, else: video.video_url
    if is_binary(url) and url != "", do: url
  end

  @doc """
  Whether `user` may post a recipe's insight video. `config :mehungry,
  :social_video_posting` — `true`, `false` or `:owner_only` (the default while
  the feature is private).
  """
  def video_posting_enabled?(user) do
    case Application.get_env(:mehungry, :social_video_posting, false) do
      true -> true
      :owner_only -> owner?(user)
      _ -> false
    end
  end

  @doc """
  Whether `user` may post `recipe` to `platform` at all — the rule
  `share_recipe/4` applies, for callers that post by another route (a video is
  posted by a background job): `:ok`, or `{:error, :not_owner | :private_recipe
  | :platform_disabled}`.
  """
  def check_share(user, recipe, platform) do
    cond do
      not may_post?(user, recipe) -> {:error, :not_owner}
      recipe.private == true -> {:error, :private_recipe}
      not platform_enabled?(platform, user) -> {:error, :platform_disabled}
      true -> :ok
    end
  end

  # The author, or one of the author's recipe partners.
  defp may_post?(%{id: user_id} = user, %{user_id: author_id}) when not is_nil(user_id),
    do: Mehungry.Accounts.RecipePartners.partner?(author_id, user)

  defp may_post?(_user, _recipe), do: false

  @doc """
  What posting `recipe` to `platform` would send — a
  `Mehungry.Social.PostPreview` (image, text, link, length and limit), built by
  the same functions that build the post. Performs nothing; show it before
  `share_recipe/4`.
  """
  defdelegate preview_recipe(recipe, platform), to: Mehungry.Social.PostPreview, as: :build

  @doc """
  Posts `recipe` to `platform` for `user` and records each post
  (`Mehungry.Social.RecipePosts`). This is the one entry point for a person
  sharing a recipe, and it holds the rule that **people only post their own
  recipes** — or their recipe partners' (`Mehungry.Accounts.RecipePartners`),
  each partner posting from their own connected accounts.

  Options: `:pages` — the Facebook Page maps (from `user.facebook_token`) to
  post to; `:board_id` / `:board_name` — the Pinterest board; `:text` — the
  author's edited post text, sent as `PostPreview.final_text/3` makes it
  (trimmed, an imported recipe's source credit kept, cut to the network's
  limit). Without it the generated text is posted.

  A private recipe is refused: its link would lead nowhere for everyone else.

  Returns `{:error, :not_owner | :private_recipe | :platform_disabled}`, or one result per target:
  `[{target_name, {:ok, %RecipePost{}} | {:error, reason}}]`.
  """
  def share_recipe(user, recipe, platform, opts \\ [])

  def share_recipe(user, recipe, platform, opts) do
    platform = to_string(platform)

    with :ok <- check_share(user, recipe, platform) do
      text = Mehungry.Social.PostPreview.final_text(recipe, platform, opts[:text])
      results = post_to(platform, user, recipe, Keyword.put(opts, :text, text))

      if Enum.any?(results, &match?({_, {:ok, _}}, &1)) do
        Mehungry.ObanWorkers.SocialPostStatsWorker.enqueue(user.id)
        Mehungry.Social.RecipePosts.broadcast_updated(user.id)
      end

      results
    end
  end

  # Longer than the Facebook client's own connect + receive timeouts, so a Page
  # that hangs is reported by the client, not cut off here.
  @facebook_post_timeout_ms 40_000

  # The Pages are posted to at the same time, so choosing several costs about
  # as long as the slowest one. Results stay in the order the Pages were given.
  defp post_to("facebook", user, recipe, opts) do
    pages = opts[:pages] || []

    pages
    |> Task.async_stream(&post_to_page(user, recipe, &1, opts[:text]),
      max_concurrency: max(length(pages), 1),
      timeout: @facebook_post_timeout_ms,
      on_timeout: :kill_task
    )
    |> Enum.zip(pages)
    |> Enum.map(fn
      {{:ok, result}, page} -> {page_name(page), result}
      {{:exit, reason}, page} -> {page_name(page), {:error, {:transport_error, reason}}}
    end)
  end

  defp post_to("instagram", user, recipe, opts) do
    result =
      with {:ok, %{media_id: media_id} = posted} <-
             Mehungry.Social.Instagram.post_recipe(user, recipe, caption: opts[:text]) do
        name = posted[:username] && "@" <> posted[:username]
        record(user, recipe, "instagram", media_id, posted[:account_id], name)
      end

    [{"Instagram", result}]
  end

  defp post_to("pinterest", user, recipe, opts) do
    result =
      with {:ok, pin} <-
             Mehungry.Social.Pinterest.create_pin(user, recipe, opts[:board_id],
               description: opts[:text]
             ),
           {:ok, pin_id} <- present_id(pin["id"]) do
        record(user, recipe, "pinterest", pin_id, opts[:board_id], opts[:board_name])
      end

    [{"Pinterest", result}]
  end

  defp post_to_page(user, recipe, page, text) do
    with {:ok, response} <-
           Mehungry.Social.Facebook.post_recipe_container(user, recipe, page, caption: text),
         {:ok, remote_id} <- facebook_post_id(response) do
      Mehungry.ObanWorkers.FacebookLinkCommentWorker.enqueue(
        user.id,
        page["id"],
        remote_id,
        recipe.id
      )

      record(user, recipe, "facebook", remote_id, page["id"], page["name"])
    end
  end

  defp page_name(page), do: page["name"] || "Facebook"

  # `/photos` answers `%{"id" => photo_id, "post_id" => "<page>_<post>"}`; the
  # post id is what reactions and insights hang off.
  defp facebook_post_id(%{} = response), do: present_id(response["post_id"] || response["id"])
  defp facebook_post_id(_response), do: {:error, :no_post_id}

  defp present_id(id) when is_binary(id) and id != "", do: {:ok, id}
  defp present_id(id) when is_integer(id), do: {:ok, Integer.to_string(id)}
  defp present_id(_id), do: {:error, :no_post_id}

  defp record(user, recipe, platform, remote_id, target_id, target_name) do
    Mehungry.Social.RecipePosts.record(%{
      user_id: user.id,
      recipe_id: recipe.id,
      platform: platform,
      remote_id: to_string(remote_id),
      target_id: target_id && to_string(target_id),
      target_name: target_name
    })
  end

  defp setting(platform) do
    case Map.get(@platform_atoms, to_string(platform)) do
      nil ->
        false

      key ->
        if key in Application.get_env(:mehungry, :social_platforms_disabled, []) do
          false
        else
          :mehungry
          |> Application.get_env(:social_platforms, [])
          |> Keyword.get(key, true)
        end
    end
  end

  # The owner account (`:admin_email`) and its recipe partners
  # (`Mehungry.Accounts.RecipePartners`, configured by email): every `:owner_only`
  # switch is on for exactly this group.
  defp owner?(user) do
    Mehungry.Accounts.RecipePartners.grouped_with?(
      user,
      Application.get_env(:mehungry, :admin_email)
    )
  end
end
