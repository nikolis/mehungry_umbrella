defmodule Mehungry.Social.ShareDialog do
  @moduledoc """
  What the "post my recipe" dialog needs, for every client that shows one: the
  web dialog (`MehungryWeb.SocialMediaPostComponent`) and the mobile app's
  `/api/v1` endpoints call the same functions here, so they cannot drift.

  The dialog has four questions, and each is one function:

    * `targets/2` — where can this person post on a network, and is the
      connection still good?
    * `preview/3` — what will the post look like with this image and this text?
    * `post/4` — send it, and say how it went per destination.
    * `create_board/2`, `select_instagram_account/2` — the two things a person
      can change from inside the dialog.

  Nothing here decides *whether* a person may post a recipe; that stays in
  `Mehungry.Social.share_recipe/4`, which `post/4` calls.
  """

  alias Mehungry.Food
  alias Mehungry.InsightVideo
  alias Mehungry.Social
  alias Mehungry.Social.Facebook
  alias Mehungry.Social.Instagram
  alias Mehungry.Social.Pinterest
  alias Mehungry.Social.PostPreview
  alias Mehungry.Social.RecipeCredit
  alias Mehungry.Social.TikTok
  alias Mehungry.Social.VideoPosts

  @platforms ~w(facebook instagram pinterest tiktok)

  @typedoc "One selectable destination: a Facebook Page, an Instagram account or a Pinterest board."
  @type target :: %{
          id: String.t(),
          name: String.t(),
          meta: String.t() | nil,
          thumb: String.t() | nil
        }

  @typedoc """
  `:ok`, `:not_connected` (no account for this network) or `:expired` (there is
  one, but the network no longer accepts it — the person has to reconnect).
  """
  @type connection :: :ok | :not_connected | :expired

  @typedoc """
  How one destination's post went. `message` is nil when it was posted. A video
  post is only queued when `post/4` returns, and carries `pending: true`.
  """
  @type result :: %{
          required(:name) => String.t(),
          required(:ok) => boolean(),
          required(:message) => String.t() | nil,
          optional(:pending) => boolean()
        }

  @doc """
  The networks a recipe can be posted to. TikTok takes the video only
  (`Mehungry.Social.video_only_platforms/0`): `post/4` refuses an image there.
  """
  def platforms, do: @platforms

  @doc """
  How many destinations a post takes: Facebook posts to several Pages at once
  (`:multi`); the others take one (`:single`).
  """
  def mode("facebook"), do: :multi
  def mode(_platform), do: :single

  @doc """
  Whether `user` has an account stored for `platform`. This reads only what is
  saved — it does not ask the network, so an expired connection still counts
  (`targets/2` finds that out). For lists that show "connect" next to a network.
  """
  def account_connected?(nil, _platform), do: false
  def account_connected?(user, "facebook"), do: facebook_pages(user) != []

  def account_connected?(user, "instagram"),
    do: Instagram.Token.connected?(user.instagram_token || %{})

  def account_connected?(user, "pinterest"),
    do: is_binary(Map.get(user.pinterest_token || %{}, "access_token"))

  def account_connected?(user, "tiktok"),
    do: is_binary(Map.get(user.tiktok_token || %{}, "access_token"))

  def account_connected?(_user, _platform), do: false

  # ── Destinations ─────────────────────────────────────────────────────────

  @doc """
  Where `user` can post on `platform`:

      %{connection: :ok, mode: :multi, selected: ["1"],
        targets: [%{id: "1", name: "M3hungry", meta: "Food Hall · @m3hungryapp", thumb: nil}]}

  `selected` is what to preselect: the Facebook Page when there is only one,
  the Instagram account in use, no Pinterest board.

  This asks the network: Facebook is asked whether each stored Page token still
  works, Pinterest for the board list. Call it once when the dialog opens, not
  on every render.
  """
  @spec targets(map() | nil, String.t()) :: %{
          connection: connection(),
          mode: :single | :multi,
          targets: [target()],
          selected: [String.t()]
        }
  def targets(user, platform) do
    {connection, targets, selected} = load(platform, user)
    %{connection: connection, mode: mode(platform), targets: targets, selected: selected}
  end

  defp load(_platform, nil), do: {:not_connected, [], []}

  defp load("facebook", user) do
    case facebook_pages(user) do
      [] ->
        {:not_connected, [], []}

      pages ->
        case pages |> usable_pages() |> sort_pages() do
          [] -> {:expired, [], []}
          [only] -> {:ok, [page_target(only)], [only["id"]]}
          several -> {:ok, Enum.map(several, &page_target/1), []}
        end
    end
  end

  defp load("instagram", user) do
    token = user.instagram_token || %{}

    if Instagram.Token.connected?(token) do
      targets =
        case Instagram.linked_accounts(user) do
          # Connected without a Page list to choose from: the one stored account.
          [] ->
            [%{id: "current", name: instagram_name(token["username"]), meta: nil, thumb: nil}]

          accounts ->
            Enum.map(accounts, fn account ->
              %{
                id: account.page_id,
                name: instagram_name(account.username, account.page_name),
                meta: account.username && account.page_name,
                thumb: nil
              }
            end)
        end

      current = token["facebook_page_id"]

      selected =
        cond do
          Enum.any?(targets, &(&1.id == current)) -> [current]
          match?([_], targets) -> [hd(targets).id]
          true -> []
        end

      {:ok, targets, selected}
    else
      {:not_connected, [], []}
    end
  end

  defp load("pinterest", user) do
    if is_map(user.pinterest_token) and map_size(user.pinterest_token) > 0 do
      # An API/auth failure ("reconnect") is not an empty board list ("create
      # your first board").
      case Pinterest.get_boards(user) do
        {:ok, boards} -> {:ok, Enum.map(boards, &board_target/1), []}
        {:error, :not_connected} -> {:not_connected, [], []}
        {:error, _reason} -> {:expired, [], []}
      end
    else
      {:not_connected, [], []}
    end
  end

  # Read from what is stored; TikTok itself is asked by `post_settings/2`.
  defp load("tiktok", user) do
    token = user.tiktok_token || %{}

    cond do
      TikTok.Token.connected?(token) ->
        id = token["open_id"] || "current"
        target = %{id: id, name: TikTok.Token.display_name(token), meta: nil, thumb: nil}
        {:ok, [target], [id]}

      is_binary(token["access_token"]) ->
        {:expired, [], []}

      true ->
        {:not_connected, [], []}
    end
  end

  defp load(_platform, _user), do: {:not_connected, [], []}

  # ── Settings a network asks for per post ─────────────────────────────────

  @doc """
  What the posting screen has to show and ask for on a network that wants the
  person to choose settings for each post — TikTok — or nil for the others:

      {:ok, %{nickname: "M3hungry", username: "m3hungry", avatar: "https://…",
              privacy_options: [%{value: "SELF_ONLY", label: "Only me"}, …],
              comment_disabled: false, duet_disabled: false, stitch_disabled: false,
              audited: false}}

  `audited` is `config :mehungry, :tiktok_audited`: until TikTok has approved
  the app, it only takes posts as "Only me" from private accounts, and the
  screen says so.

  `{:error, :expired}` when TikTok no longer accepts the connection, and
  `{:error, message}` when the account cannot post right now (its daily limit,
  …) — in words to show.

  This asks TikTok: call it once when the dialog opens.
  """
  def post_settings(%{} = user, "tiktok") do
    case TikTok.creator_info(user) do
      {:ok, info} ->
        {:ok,
         %{
           nickname: info["creator_nickname"] || info["creator_username"] || "TikTok",
           username: info["creator_username"],
           avatar: info["creator_avatar_url"],
           privacy_options:
             for level <- info["privacy_level_options"] || [] do
               %{value: level, label: TikTok.PostSettings.privacy_label(level)}
             end,
           comment_disabled: info["comment_disabled"] == true,
           duet_disabled: info["duet_disabled"] == true,
           stitch_disabled: info["stitch_disabled"] == true,
           audited: Application.get_env(:mehungry, :tiktok_audited, false) == true
         }}

      {:error, :not_connected} ->
        {:error, :expired}

      {:error, {:tiktok, code, _message}}
      when code in ["access_token_invalid", "scope_not_authorized"] ->
        {:error, :expired}

      {:error, reason} ->
        {:error, message(reason)}
    end
  end

  def post_settings(_user, _platform), do: nil

  # The Pages stored on the person's Facebook connection; each map carries the
  # Page's own access token, which never leaves the server.
  defp facebook_pages(user) do
    (user.facebook_token || %{})
    |> Map.values()
    |> Enum.filter(&(is_map(&1) and is_binary(&1["id"])))
  end

  # The Pages whose token Facebook still accepts, asked at the same time. A
  # check that does not come back counts as usable (see `Facebook.page_connection/1`).
  defp usable_pages(pages) do
    pages
    |> Task.async_stream(&Facebook.page_connection/1,
      max_concurrency: length(pages),
      timeout: 6_000,
      on_timeout: :kill_task
    )
    |> Enum.zip(pages)
    |> Enum.reject(&match?({{:ok, :expired}, _page}, &1))
    |> Enum.map(fn {_status, page} -> page end)
  end

  defp sort_pages(pages), do: Enum.sort_by(pages, &String.downcase(&1["name"] || "Facebook Page"))

  defp page_target(page) do
    %{id: page["id"], name: page["name"] || "Facebook Page", meta: page_meta(page), thumb: nil}
  end

  defp page_meta(page) do
    [page["category"], instagram_handle(get_in(page, ["instagram_business_account", "username"]))]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> "Facebook Page"
      parts -> Enum.join(parts, " · ")
    end
  end

  defp instagram_handle(username) when is_binary(username) and username != "", do: "@" <> username
  defp instagram_handle(_username), do: nil

  defp instagram_name(username, fallback \\ "Your Instagram account"),
    do: instagram_handle(username) || fallback || "Your Instagram account"

  defp board_target(board) do
    %{
      id: board["id"],
      name: board["name"] || "Board",
      meta: board_meta(board),
      thumb: board_cover(board)
    }
  end

  defp board_meta(board) do
    pins =
      case board["pin_count"] do
        1 -> "1 pin"
        count when is_integer(count) -> "#{count} pins"
        _ -> nil
      end

    privacy =
      case board["privacy"] do
        "SECRET" -> "Secret"
        "PROTECTED" -> "Protected"
        _ -> "Public"
      end

    [pins, privacy] |> Enum.reject(&is_nil/1) |> Enum.join(" · ")
  end

  defp board_cover(board) do
    case board["media"] do
      %{"image_cover_url" => url} when is_binary(url) and url != "" -> url
      _ -> nil
    end
  end

  @doc """
  Creates a Pinterest board for `user` and returns it as a destination.

  Use the returned target instead of calling `targets/2` again: Pinterest's own
  board list often leaves a new board out for a short while.
  """
  @spec create_board(map(), map()) :: {:ok, target()} | {:error, term()}
  def create_board(user, params) do
    with {:ok, board} <- Pinterest.create_board(user, params) do
      {:ok, board_target(board)}
    end
  end

  @doc """
  Switches the Instagram account `user` posts as to the one linked to the
  Facebook Page `page_id` (a target id from `targets/2`). The account in use is
  a setting on the person's connection, so this is saved, not a choice for one
  post. `"current"` — the single stored account — changes nothing.
  """
  @spec select_instagram_account(map(), String.t()) :: {:ok, map()} | {:error, term()}
  def select_instagram_account(user, "current"), do: {:ok, user}

  def select_instagram_account(user, page_id),
    do: Instagram.connect_from_facebook_pages(user, page_id)

  # ── Preview ──────────────────────────────────────────────────────────────

  @doc """
  The post as it will be sent, for the dialog to show:

      %{images: %{cover: url, graphic: url, graphic_current?: true, default: :graphic},
        image: :graphic,          # the choice in effect
        image_url: "https://…",   # nil when the recipe has no photo
        generated_text: "…",      # what is posted when the author changes nothing
        preview: %PostPreview{},  # with the author's text applied
        edited?: false,
        credit_note: nil}

  Options: `:image` — `:cover`, `:graphic` or `:auto` (default: the recipe's
  own default); `:text` — the author's text, nil when they have not changed it.
  """
  def preview(recipe, platform, opts \\ []) do
    images = Food.share_image_options(recipe)
    choice = image_choice(opts[:image], images)
    generated = Social.preview_recipe(recipe, platform)

    recipe
    |> apply_edit(generated, opts[:text])
    |> Map.merge(%{
      images: images,
      image: choice,
      image_url: Food.share_image_url(recipe, images, choice),
      generated_text: generated.text
    })
  end

  defp image_choice(choice, _images) when choice in [:cover, :graphic], do: choice
  defp image_choice(_auto, images), do: images.default

  @doc """
  Applies the author's `draft` to the `generated` preview the way posting will:

      %{preview: %PostPreview{}, edited?: true, credit_note: "Source: …"}

  `edited?` is false — and the generated preview is returned untouched — when
  the draft is nil or identical to the generated text. `credit_note` is the
  source credit of an imported recipe when the author removed it: posting puts
  it back at the end, and the dialog says so beforehand.
  """
  @spec apply_edit(map(), PostPreview.t(), String.t() | nil) :: %{
          preview: PostPreview.t(),
          edited?: boolean(),
          credit_note: String.t() | nil
        }
  def apply_edit(recipe, %PostPreview{} = generated, draft) do
    if edited?(generated, draft) do
      shown = PostPreview.put_text(generated, recipe, draft)
      %{preview: shown, edited?: true, credit_note: credit_note(recipe, shown, draft)}
    else
      %{preview: generated, edited?: false, credit_note: nil}
    end
  end

  @doc "Whether `draft` is a change to the generated preview's text."
  def edited?(%PostPreview{text: generated}, draft) when is_binary(draft), do: draft != generated
  def edited?(_generated, _draft), do: false

  defp credit_note(recipe, shown, draft) do
    credit = RecipeCredit.required_text(recipe)

    if is_binary(credit) and shown.text != String.trim(draft) and
         String.ends_with?(shown.text, credit),
       do: credit
  end

  # ── Video ────────────────────────────────────────────────────────────────

  @doc """
  The recipe's insight video as a third thing to post beside the cover and the
  graphic — `%{id: video_id, url: mp4_url, headline: "…"}` — or nil when there
  is nothing to offer: the network takes images only, video posting is not on
  for this person (`Social.video_posting_enabled?/1`), or the recipe has no
  video made from its current cover. `url` is the file this network gets
  (`Social.video_url/2`): TikTok's is the one without the m3hungry mark, and a
  video made before that version existed is not offered there.
  """
  def video_option(user, recipe, platform) do
    with true <- platform in Social.video_platforms(),
         true <- Social.video_posting_enabled?(user),
         %{id: id, headline: headline} = video <- InsightVideo.current_video(recipe),
         url when is_binary(url) <- Social.video_url(video, platform) do
      %{id: id, url: url, headline: headline}
    else
      _ -> nil
    end
  end

  @doc """
  What became of the last video post of `recipe` to `platform`, for the dialog
  to say when it is opened again — nil when there was none or it went through:

      %{state: :posting | :failed | :unknown, name: "…" | nil, message: "…" | nil}

  `:unknown`: the post was being made and never reported back. With several
  destinations (Facebook Pages) it is the one most worth knowing about: still
  posting, else interrupted, else failed. `name` is that destination.
  """
  def video_status(%{id: user_id}, %{id: recipe_id}, platform) do
    user_id
    |> VideoPosts.latest_per_target(recipe_id, platform)
    |> Enum.map(&{VideoPosts.state(&1), &1})
    |> Enum.reject(fn {state, _attempt} -> state == :posted end)
    |> Enum.min_by(
      fn {state, _} -> Enum.find_index([:posting, :unknown, :failed], &(&1 == state)) end,
      fn -> nil end
    )
    |> case do
      {state, attempt} -> %{state: state, name: attempt.target_name, message: attempt.error}
      nil -> nil
    end
  end

  def video_status(_user, _recipe, _platform), do: nil

  # ── Posting ──────────────────────────────────────────────────────────────

  @doc """
  Posts `recipe` to `platform` for `user` and reports each destination:

      {:ok, [%{name: "M3hungry", ok: true, message: nil},
             %{name: "M3hungry Gr", ok: false, message: "(#200) The user must be …"}]}

  `{:ok, _}` means the attempt was made; look at each result for the outcome.

  Options:

    * `:target_ids` — the chosen destinations, ids from `targets/2`: Facebook
      Pages (one or more) or the Pinterest board (one). Instagram posts to the
      account in use and takes none.
    * `:target_name` — the Pinterest board's name, kept with the post record.
    * `:image` — `:cover`, `:graphic` or `:auto` (default); or `:video`, the
      recipe's insight video (`video_option/3`). A video post is **queued**, not
      made: each result comes back `ok: true, pending: true`, and the outcome is
      read later (`video_status/3`, and the post ledger once it is out).
    * `:text` — the author's text. Leave it out, or pass the generated text
      back unchanged, and the generated post is sent.
    * `:with_video` — `true` to also queue the insight video as a Reel with the
      photo post (`:image` `:cover` / `:graphic`), on Facebook and Instagram
      (`photo_and_video_platforms/0`): one result list holding both, and a
      refusal of one half is a failed row (`"Photo post"` / `"Reel"`) beside
      the other's results.

  Errors, before anything is sent: `:no_target` (nothing chosen, or a Page that
  is not the person's), `:no_image` (the recipe has no photo — every network
  posts one), `:no_text` (the author's text is blank), and
  `Mehungry.Social.share_recipe/4`'s `:not_owner`, `:private_recipe` and
  `:platform_disabled`. For a video also `:no_video` (none to post),
  `:not_connected` and `:already_posting` (the same video post is still on its
  way). TikTok: `:video_only` for anything but `image: :video`, and what
  `Mehungry.Social.VideoPosts.queue/5` says about `:tiktok`.

    * `:tiktok` — the person's choices for a TikTok post (who can see it,
      comments / duet / stitch, commercial content), from `post_settings/2`'s
      screen: see `Mehungry.Social.TikTok.PostSettings`.
  """
  @spec post(map(), map(), String.t(), keyword()) :: {:ok, [result()]} | {:error, term()}
  def post(user, recipe, platform, opts \\ []) do
    cond do
      opts[:image] == :video -> post_video(user, recipe, platform, opts)
      platform in Social.video_only_platforms() -> {:error, :video_only}
      opts[:with_video] == true -> post_photo_and_video(user, recipe, platform, opts)
      true -> post_image(user, recipe, platform, opts)
    end
  end

  @doc """
  The networks where one action can post both the photo (cover or graphic) and
  the insight video as a Reel (`post/4`'s `with_video: true`).
  """
  def photo_and_video_platforms, do: ["facebook", "instagram"]

  # Photo post + Reel in one go, to the same destinations with the same text.
  # Each half reports on its own: one failing does not hide the other. Only
  # when both are refused up front is the whole post refused.
  defp post_photo_and_video(user, recipe, platform, opts) do
    if platform in photo_and_video_platforms() do
      photo = post_image(user, recipe, platform, opts)
      video = post_video(user, recipe, platform, opts)

      case {photo, video} do
        {{:error, reason}, {:error, _}} ->
          {:error, reason}

        _ ->
          {:ok, half_rows(photo, "Photo post") ++ half_rows(video, "Reel")}
      end
    else
      post_image(user, recipe, platform, opts)
    end
  end

  defp half_rows({:ok, results}, _label), do: results

  defp half_rows({:error, reason}, label),
    do: [%{name: label, ok: false, pending: false, message: message(reason)}]

  defp post_video(user, recipe, platform, opts) do
    with %{id: video_id} <- video_option(user, recipe, platform) || {:error, :no_video},
         {:ok, text_opts} <- text_opts(recipe, platform, opts[:text]),
         {:ok, attempts} <-
           VideoPosts.queue(
             user,
             recipe,
             platform,
             video_id,
             text_opts ++
               [
                 target_ids: opts[:target_ids],
                 target_name: opts[:target_name],
                 tiktok: opts[:tiktok]
               ]
           ) do
      {:ok,
       Enum.map(attempts, fn attempt ->
         %{name: attempt.target_name || platform, ok: true, pending: true, message: nil}
       end)}
    end
  end

  defp post_image(user, recipe, platform, opts) do
    image = if opts[:image] in [:cover, :graphic], do: opts[:image], else: :auto
    recipe = Food.recipe_with_share_image(recipe, image)

    with {:ok, target_opts} <- target_opts(platform, user, opts),
         :ok <- require_image(recipe),
         {:ok, text_opts} <- text_opts(recipe, platform, opts[:text]) do
      case Social.share_recipe(user, recipe, platform, target_opts ++ text_opts) do
        {:error, reason} -> {:error, reason}
        outcomes -> {:ok, Enum.map(outcomes, &result/1)}
      end
    end
  end

  # What `Mehungry.Social.share_recipe/4` needs to reach the chosen destinations.
  defp target_opts("facebook", user, opts) do
    ids = opts |> Keyword.get(:target_ids, []) |> List.wrap() |> Enum.map(&to_string/1)

    # Looked up among the person's own stored Pages, in the order they were
    # chosen: an id that is not theirs selects nothing.
    case Enum.filter(sort_pages(facebook_pages(user)), &(&1["id"] in ids)) do
      [] -> {:error, :no_target}
      pages -> {:ok, [pages: pages]}
    end
  end

  defp target_opts("pinterest", _user, opts) do
    case opts |> Keyword.get(:target_ids, []) |> List.wrap() do
      [board_id | _] when board_id not in [nil, ""] ->
        {:ok, [board_id: to_string(board_id), board_name: opts[:target_name]]}

      _none ->
        {:error, :no_target}
    end
  end

  defp target_opts(_platform, _user, _opts), do: {:ok, []}

  defp require_image(%{image_url: url}) when is_binary(url) and url != "", do: :ok
  defp require_image(_recipe), do: {:error, :no_image}

  # An untouched text is not sent at all, so the network client builds it as
  # always; an edited one goes through `Social.share_recipe/4`'s `:text`.
  defp text_opts(recipe, platform, text) do
    cond do
      not edited?(Social.preview_recipe(recipe, platform), text) -> {:ok, []}
      String.trim(text) == "" -> {:error, :no_text}
      true -> {:ok, [text: text]}
    end
  end

  @doc """
  Turns one of `Mehungry.Social.share_recipe/4`'s `{name, outcome}` pairs into
  a `t:result/0` a person can read.
  """
  @spec result({String.t(), {:ok, term()} | {:error, term()}}) :: result()
  def result({name, {:ok, _post}}), do: %{name: name, ok: true, message: nil}
  def result({name, {:error, reason}}), do: %{name: name, ok: false, message: message(reason)}

  @doc "A posting error in words a person can read (the `message` of a failed `t:result/0`)."
  def error_message(reason), do: message(reason)

  # A network's own error body: say "reconnect" when the token is dead,
  # otherwise the network's message.
  defp message({:http_error, _status, %{} = body}),
    do: message({:http_error, 0, Jason.encode!(body)})

  defp message({:http_error, _status, body}) when is_binary(body) do
    if Facebook.invalid_token?(body) do
      "The connection to this account has expired. Reconnect it in your profile settings, then post again."
    else
      case Jason.decode(body) do
        {:ok, %{} = decoded} ->
          get_in(decoded, ["error", "message"]) || decoded["message"] || body

        _ ->
          body
      end
    end
  end

  defp message({:tiktok, code, text}), do: TikTok.error_message(code, text)

  defp message(:no_privacy_level), do: "Choose who can see the post first."

  defp message(:invalid_privacy_level),
    do: "This TikTok account cannot post with that privacy setting. Choose another."

  defp message(:disclosure_incomplete),
    do: "Say whether the post promotes your own brand, someone else's, or both."

  defp message(:branded_content_private),
    do: "Branded content cannot be posted as \"Only me\". Choose who can see the post."

  defp message(:video_too_long), do: "This TikTok account cannot post a video this long."
  defp message(:video_only), do: "TikTok takes the video only."

  defp message(:media_not_ready),
    do: "Instagram is still preparing the image. Wait a moment and post again."

  defp message({:media_failed, _status}),
    do: "Instagram could not use this image. Try the other image, or post again."

  defp message(reason) when reason in [:token_stale, :not_connected],
    do:
      "The connection to this account has expired. Reconnect it in your profile settings, then post again."

  defp message({:transport_error, _reason}),
    do:
      "The network did not answer, so the post may or may not have been made. Check there before posting again."

  defp message(:no_video),
    do: "This recipe has no video made from its current photo. Make the video first."

  defp message(:already_posting),
    do: "This video is already being posted. Give it a few minutes before posting it again."

  defp message(:video_posting_disabled), do: "Posting videos is currently unavailable."
  defp message(:no_image), do: "This recipe has no photo. Add one before posting."

  defp message(reason) when is_binary(reason), do: reason
  defp message(reason), do: inspect(reason)
end
