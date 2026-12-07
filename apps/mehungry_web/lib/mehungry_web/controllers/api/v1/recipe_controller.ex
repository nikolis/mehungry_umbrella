defmodule MehungryWeb.Api.V1.RecipeController do
  @moduledoc """
  Recipe detail + owner CRUD (spec §4). Reads delegate to `Food.get_recipe!/1`
  and `Posts.get_recipe_engagement/2`; writes to `Food.{create,update,delete}_recipe`.
  """
  use MehungryWeb, :controller

  alias Mehungry.Accounts
  alias Mehungry.Accounts.UserContent
  alias Mehungry.Food
  alias Mehungry.Posts
  alias Mehungry.Storage
  alias Mehungry.Users
  alias MehungryWeb.Api.V1.BlueprintMatch
  alias MehungryWeb.Api.V1.RecipeJSON

  action_fallback MehungryWeb.Api.V1.FallbackController

  def show(conn, %{"id" => id} = params) do
    user = conn.assigns[:current_user]

    with {:ok, recipe} <- fetch_recipe(id, conn.assigns[:content_locale]),
         :ok <- authorize_view(recipe, user) do
      engagement = Posts.get_recipe_engagement(recipe.id, user && user.id)
      match = blueprint_match(conn, params, recipe)
      json(conn, RecipeJSON.detail(recipe, engagement, viewer_ctx(user, conn, params), match))
    end
  end

  def create(conn, params) do
    user = conn.assigns.current_user

    with {:ok, %{id: id}} <- Food.create_recipe(create_attrs(params, user)) do
      recipe = Food.get_recipe!(id)
      # A private recipe — the author's choice, or one the recipe filter is
      # holding (Food.RecipeQuality) — is not announced to the public feed.
      if recipe.private != true,
        do: MehungryWeb.Api.Broadcaster.recipe_created(%{id: recipe.id, title: recipe.title})

      conn
      |> put_status(:created)
      |> json(
        RecipeJSON.detail(
          recipe,
          Posts.get_recipe_engagement(id, user.id),
          viewer_ctx(user, conn, params)
        )
      )
    end
  end

  def update(conn, %{"id" => id} = params) do
    user = conn.assigns.current_user

    with {:ok, recipe} <- fetch_recipe(id),
         :ok <- authorize_editor(recipe, user),
         {:ok, recipe} <- Food.update_recipe(recipe, update_attrs(params)) do
      json(
        conn,
        RecipeJSON.detail(
          Food.get_recipe!(recipe.id),
          Posts.get_recipe_engagement(recipe.id, user.id),
          viewer_ctx(user, conn, params)
        )
      )
    end
  end

  def delete(conn, %{"id" => id}) do
    user = conn.assigns.current_user

    with {:ok, recipe} <- fetch_recipe(id),
         :ok <- authorize_owner(recipe, user) do
      Food.delete_recipe(recipe.id)
      send_resp(conn, :no_content, "")
    end
  end

  # ── helpers ────────────────────────────────────────────────────────────

  # `Food.get_recipe!/1,2` is Cachex-backed and returns `nil` (rather than
  # raising) for an unknown id, so guard against both. When `locale` is given,
  # the arity-2 form localizes title/description/steps (via `RecipeTranslation`)
  # **and** the ingredient/unit/category names (via `translate_ingredients_to`)
  # — the exact path the web recipe detail uses (`home_live` → `get_recipe!/2`).
  # Mutating actions (update/delete) use the un-localized arity-1 form.
  defp fetch_recipe(id), do: fetch_recipe(id, nil)

  defp fetch_recipe(id, locale) do
    case Food.get_recipe!(id, locale) do
      nil -> {:error, :not_found}
      recipe -> {:ok, recipe}
    end
  rescue
    Ecto.NoResultsError -> {:error, :not_found}
    ArgumentError -> {:error, :not_found}
  end

  # The same visibility rule as the web recipe pages (`Food.can_view_recipe?/2`):
  # a private recipe is a 404 unless it is the viewer's own, the viewer is the
  # admin, or it is on the viewer's calendar.
  defp authorize_view(recipe, user) do
    if Food.can_view_recipe?(recipe, user), do: :ok, else: {:error, :not_found}
  end

  defp authorize_owner(recipe, user) do
    if user && user.id == recipe.user_id, do: :ok, else: {:error, :forbidden}
  end

  # Editing is also open to the author's recipe partners (Accounts.RecipePartners),
  # as on the web editor; deleting stays author-only (`authorize_owner/2`).
  defp authorize_editor(recipe, user) do
    if Mehungry.Accounts.RecipePartners.partner?(recipe.user_id, user),
      do: :ok,
      else: {:error, :forbidden}
  end

  defp create_attrs(params, user) do
    params
    |> Map.take(~w(title description servings difficulty cousine private original_url
                   preperation_time_lower_limit preperation_time_upper_limit
                   cooking_time_lower_limit cooking_time_upper_limit
                   recipe_ingredients steps image_url))
    |> Map.put("user_id", user.id)
    |> Map.put("language_name", recipe_language(user))
    |> put_image_from_upload(params)
  end

  defp update_attrs(params) do
    params
    |> Map.take(~w(title description servings difficulty cousine private original_url
                   preperation_time_lower_limit preperation_time_upper_limit
                   cooking_time_lower_limit cooking_time_upper_limit
                   recipe_ingredients steps image_url))
    |> put_image_from_upload(params)
  end

  # image_upload_id is the storage object key returned by the presign/upload step
  # (spec §11). The recipe's `image_url` column must hold a fully-qualified URL so
  # clients can render it directly — storing the bare key makes the <img> fail to
  # load (the "image uploaded but never shows up" bug). Resolve the key to its
  # public URL. A client that already passes a full URL is honored as-is.
  defp put_image_from_upload(attrs, %{"image_upload_id" => key})
       when is_binary(key) and key != "" do
    Map.put_new(attrs, "image_url", upload_key_to_url(key))
  end

  defp put_image_from_upload(attrs, _params), do: attrs

  defp upload_key_to_url("http" <> _ = url), do: url
  defp upload_key_to_url(key), do: Storage.public_url(key)

  # Only a fallback: `Food.create_recipe/1` sets the source language from the
  # text itself (title, description, steps — `Mehungry.Languages.Detection`), for
  # this API and the web form alike. This profile-language tag is what is stored
  # when the text is too short to judge.
  defp recipe_language(user) do
    case Accounts.get_user_language(user.id) do
      lang when lang not in [nil, "en"] -> lang
      _ -> "En"
    end
  end

  # Optional `?blueprint_slug=` enrichment: how this recipe lines up with the
  # blueprint's compound/nutrient targets (`nil` when no/unknown slug).
  defp blueprint_match(conn, params, recipe) do
    blueprint = BlueprintMatch.blueprint(conn, params)
    reports = BlueprintMatch.recipe_reports(blueprint, [recipe])
    BlueprintMatch.block(blueprint, reports, recipe.id)
  end

  # `:locale` is threaded into the ctx so `RecipeJSON.detail/4` can localize the
  # nutrient display names (spec §Language) — same labels as the web accordion.
  # `content_locale` is resolved once per request by `SetLocale`.
  @doc false
  # Also used by RecipeAdaptController to render the saved copy the same way.
  def viewer_ctx(user, conn, _params) do
    user
    |> base_ctx()
    |> Map.put(:locale, conn.assigns[:content_locale])
    |> Map.put(:user, user)
  end

  defp base_ctx(nil), do: %{saved_recipe_ids: [], follow_ids: []}

  defp base_ctx(user) do
    %{
      saved_recipe_ids: UserContent.list_user_saved_recipe_ids(user),
      follow_ids: Users.list_user_follows(user) |> Enum.map(& &1.follow_id)
    }
  end
end
