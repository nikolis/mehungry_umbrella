defmodule MehungryWeb.Api.V1.SocialShareController do
  @moduledoc """
  Posting one's own recipe to Facebook, Instagram or Pinterest (spec §21) — the
  mobile counterpart of the web share dialog
  (`MehungryWeb.SocialMediaPostComponent`).

  Everything the dialog knows and does is `Mehungry.Social.ShareDialog`, the
  same module the web dialog calls; these actions only translate HTTP to it and
  serialize the answer.
  """
  use MehungryWeb, :controller

  import MehungryWeb.Api.V1.JSON.Helpers

  alias Mehungry.Food
  alias Mehungry.RateLimit
  alias Mehungry.Social
  alias Mehungry.Social.RecipePosts
  alias Mehungry.Social.ShareDialog
  alias MehungryWeb.Api.V1.SocialShareJSON

  action_fallback MehungryWeb.Api.V1.FallbackController

  @doc """
  Everything needed to open the dialog: the connection state, the destinations,
  the image options and the post as it will be sent.
  """
  def show(conn, %{"id" => id, "platform" => platform}) do
    user = conn.assigns.current_user

    with {:ok, recipe} <- shareable_recipe(id, user, platform) do
      targets = ShareDialog.targets(user, platform)
      preview = ShareDialog.preview(recipe, platform)
      json(conn, SocialShareJSON.show(platform, targets, preview))
    end
  end

  @doc """
  The post as it will be sent with this image and this text — called again
  after the author picks the other image or edits the text.
  """
  def preview(conn, %{"id" => id, "platform" => platform} = params) do
    user = conn.assigns.current_user

    with {:ok, recipe} <- shareable_recipe(id, user, platform) do
      preview =
        ShareDialog.preview(recipe, platform, image: image(params), text: text(params))

      json(conn, data(SocialShareJSON.preview(preview)))
    end
  end

  # A person posts a recipe a handful of times; this stops a looping client
  # from flooding their Pages (and our network quotas).
  @post_limit 10
  @post_window_ms 60_000

  @doc """
  Posts the recipe and answers with how each destination went. It waits for the
  networks, so it can take several seconds. 200 means the attempt was made: a
  destination that failed is a result with `ok: false`, not an HTTP error.
  """
  def create(conn, %{"id" => id, "platform" => platform} = params) do
    user = conn.assigns.current_user

    opts = [
      target_ids: target_ids(params),
      target_name: string(params["target_name"]),
      image: image(params),
      text: text(params)
    ]

    with {:ok, recipe} <- shareable_recipe(id, user, platform),
         :ok <- RateLimit.hit("social_share:#{user.id}", @post_limit, @post_window_ms),
         {:ok, results} <- ShareDialog.post(user, recipe, platform, opts) do
      json(conn, SocialShareJSON.results(platform, results))
    end
  end

  @doc "Creates a Pinterest board and answers with it as a destination."
  def create_board(conn, params) do
    user = conn.assigns.current_user
    attrs = Map.take(params, ~w(name description privacy))

    with :ok <- enabled("pinterest", user),
         :ok <- connected(user.pinterest_token),
         :ok <- board_name(attrs["name"]),
         {:ok, target} <- new_board(user, attrs) do
      conn |> put_status(:created) |> json(data(SocialShareJSON.target(target)))
    end
  end

  @doc """
  Switches the Instagram account the caller posts as to the one linked to the
  Facebook Page `page_id` (a target id from `show/2`). Saved on the connection.
  """
  def select_instagram_account(conn, params) do
    user = conn.assigns.current_user

    with :ok <- enabled("instagram", user),
         {:ok, page_id} <- page_id(params),
         {:ok, user} <- ShareDialog.select_instagram_account(user, page_id) do
      json(conn, data(%{selected: ShareDialog.targets(user, "instagram").selected}))
    end
  end

  @doc """
  Where the caller's recipes were already posted: per recipe, the latest post on
  each network, plus the networks that are on for them and whether an account is
  connected. `recipes` is empty with `enabled: false` while post tracking is not on for
  the caller (`Social.post_tracking_enabled?/1`, the web ledger's rollout).
  """
  def posts(conn, _params) do
    user = conn.assigns.current_user

    # The networks that are on for the caller, with whether an account is stored.
    platforms =
      for platform <- platforms(), Social.platform_enabled?(platform, user) do
        %{platform: platform, connected: ShareDialog.account_connected?(user, platform)}
      end

    # Includes the caller's recipe partners' posts — the same shared Created
    # list as the web ledger (Mehungry.Accounts.RecipePartners).
    by_recipe =
      if Social.post_tracking_enabled?(user),
        do:
          user.id
          |> Mehungry.Accounts.RecipePartners.shared_user_ids()
          |> RecipePosts.latest_by_recipe()

    json(conn, SocialShareJSON.posts(platforms, by_recipe))
  end

  # ── helpers ────────────────────────────────────────────────────────────

  # The caller's own, public recipe on a network that is on for them — the rule
  # `Mehungry.Social.share_recipe/4` enforces when posting, applied up front so
  # the dialog never opens on something that would be refused. A recipe the
  # caller may not even see is a 404, like everywhere else.
  defp shareable_recipe(id, user, platform) do
    with :ok <- known_platform(platform),
         {:ok, recipe} <- fetch_recipe(id),
         :ok <- visible(recipe, user),
         :ok <- own(recipe, user),
         :ok <- public(recipe),
         :ok <- enabled(platform, user) do
      {:ok, recipe}
    end
  end

  defp known_platform(platform),
    do: if(platform in platforms(), do: :ok, else: {:error, :not_found})

  # The app posts images. A network that takes the video only (TikTok) is
  # posted to from the web, so these endpoints do not know it.
  defp platforms, do: ShareDialog.platforms() -- Social.video_only_platforms()

  # Un-localized, like the web dialog: the post is built from the recipe as its
  # author wrote it.
  defp fetch_recipe(id) do
    case Food.get_recipe!(id) do
      nil -> {:error, :not_found}
      recipe -> {:ok, recipe}
    end
  rescue
    Ecto.NoResultsError -> {:error, :not_found}
    ArgumentError -> {:error, :not_found}
  end

  defp visible(recipe, user),
    do: if(Food.can_view_recipe?(recipe, user), do: :ok, else: {:error, :not_found})

  # The author or one of their recipe partners (Accounts.RecipePartners).
  defp own(recipe, user),
    do:
      if(Mehungry.Accounts.RecipePartners.partner?(recipe.user_id, user),
        do: :ok,
        else: {:error, :forbidden}
      )

  defp public(%{private: true}), do: {:error, :private_recipe}
  defp public(_recipe), do: :ok

  defp enabled(platform, user),
    do: if(Social.platform_enabled?(platform, user), do: :ok, else: {:error, :platform_disabled})

  defp image(%{"image" => "cover"}), do: :cover
  defp image(%{"image" => "graphic"}), do: :graphic
  defp image(_params), do: :auto

  defp text(%{"text" => text}) when is_binary(text), do: text
  defp text(_params), do: nil

  defp target_ids(%{"target_ids" => ids}) when is_list(ids),
    do: ids |> Enum.filter(&(is_binary(&1) or is_integer(&1))) |> Enum.map(&to_string/1)

  defp target_ids(_params), do: []

  defp string(value) when is_binary(value) and value != "", do: value
  defp string(_value), do: nil

  defp connected(token) when is_map(token) and map_size(token) > 0, do: :ok
  defp connected(_token), do: {:error, :not_connected}

  defp board_name(name) when is_binary(name) do
    if String.trim(name) == "", do: {:error, :name_required}, else: :ok
  end

  defp board_name(_name), do: {:error, :name_required}

  # Pinterest's refusal is logged where the call is made; the client gets a
  # retryable 502.
  defp new_board(user, attrs) do
    case ShareDialog.create_board(user, attrs) do
      {:ok, %{id: id} = target} when is_binary(id) -> {:ok, target}
      _failed -> {:error, :upstream_error}
    end
  end

  defp page_id(%{"page_id" => page_id}) when is_binary(page_id) and page_id != "",
    do: {:ok, page_id}

  defp page_id(_params), do: {:error, :no_linked_instagram_account}
end
