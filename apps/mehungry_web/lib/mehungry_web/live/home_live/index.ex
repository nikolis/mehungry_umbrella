defmodule MehungryWeb.HomeLive.Index do
  use MehungryWeb, :live_view
  use MehungryWeb.Presence, :user_tracking

  use MehungryWeb.LiveHelpers, :hook_for_update_recipe_details_component

  embed_templates("components/*")
  @per_page 10

  alias Mehungry.Accounts
  alias Mehungry.Posts
  alias Mehungry.Users
  alias Mehungry.Food

  @impl true
  def mount(_params, session, socket) do
    socket = assign(socket, :share_return_to, ~p"/home")

    user =
      case is_nil(session["user_token"]) do
        true ->
          nil

        false ->
          Accounts.get_user_by_session_token(session["user_token"])
      end

    {user_profile, user_follows, user_recipes} = Accounts.get_user_essentials(user)

    language =
      socket.assigns[:current_language] || (user_profile && user_profile.language_preference)

    all_posts_all =
      Mehungry.Posts.list_posts(user)
      # Keep recipe posts (which must have a recipe reference) and reference-less
      # weekly-plan cards; drop only broken rows.
      |> Enum.filter(fn x ->
        !is_nil(x) and (x.type_ == "WEEKLY_PLAN" or !is_nil(x.reference))
      end)
      |> Posts.localize_for_language(language)

    # Diet mode from the user's saved profile rules: when set, the feed is
    # filtered to posts whose recipe carries the #vegan/#vegetarian tag.
    diet_mode = Accounts.diet_mode(user)
    all_posts = filter_by_diet(all_posts_all, diet_mode)

    current_user_follows = Enum.map(user_follows, fn x -> x.follow_id end)

    recipe_counts_by_user =
      all_posts
      |> Enum.map(& &1.user_id)
      |> Enum.uniq()
      |> Food.count_recipes_created_by_user_ids()

    first_page = Enum.take(all_posts, @per_page)

    # Subscribe only to the posts actually rendered (the first page). Further
    # pages subscribe as they are streamed in on "load-more". This keeps live
    # vote updates for what the user can see without opening one PubSub
    # subscription per post in the candidate window.
    subscribe_to_posts(first_page)

    # Warm the recipe cache for the visible feed in the background so that when
    # the user clicks a card, `apply_action(:show_recipe)` hits `:recipes_cache`
    # instead of paying the cold DB read + preloads. Connected mount only (the
    # static render shouldn't spawn work), off the LiveView process so it never
    # blocks rendering or the user's own click event.
    if connected?(socket) do
      prefetch_recipe_cache(first_page)
    end

    {:ok,
     socket
     |> assign(:user, user)
     |> assign(:all_posts, all_posts)
     |> assign(:all_posts_all, all_posts_all)
     |> assign(:diet_mode, diet_mode)
     |> assign(:diet_mode_available, diet_mode)
     |> assign(:displayed_post_ids, MapSet.new(first_page, & &1.id))
     |> stream(:posts, first_page)
     |> assign(:page, 1)
     |> assign(:posts_exhausted, length(all_posts) <= @per_page)
     |> assign(:user_profile, user_profile)
     |> assign(:current_user_follows, current_user_follows)
     |> assign(:current_user_recipes, user_recipes)
     |> assign(:recipe_counts_by_user, recipe_counts_by_user)
     |> assign(:must_be_loged_in, nil)
     # True when a recipe URL was the landing page: the recipe modal then renders
     # open in the server HTML. Reset once the feed itself is shown.
     |> assign(:recipe_landing, socket.assigns.live_action == :show_recipe)
     |> assign(:page_title, "Browse Recipes")}
  end

  @impl true
  def handle_event("load-more", _params, socket) do
    %{all_posts: all_posts, page: page, displayed_post_ids: displayed_post_ids} = socket.assigns
    next_page = page + 1
    new_page_items = Enum.slice(all_posts, page * @per_page, @per_page)
    total_displayed = min(next_page * @per_page, length(all_posts))

    # Subscribe to the newly revealed posts so their vote counts stay live too.
    subscribe_to_posts(new_page_items)

    {:noreply,
     socket
     |> stream(:posts, new_page_items)
     |> assign(
       :displayed_post_ids,
       MapSet.union(displayed_post_ids, MapSet.new(new_page_items, & &1.id))
     )
     |> assign(:page, next_page)
     |> assign(:posts_exhausted, total_displayed >= length(all_posts))}
  end

  @impl true
  def handle_event("keep_browsing", _thing, socket) do
    {:noreply, assign(socket, :must_be_loged_in, nil)}
  end

  # Toggle the diet-mode filter on the feed, re-filter, and reset the stream to
  # the first page of the (un)filtered posts.
  def handle_event("toggle_diet_mode", _params, socket) do
    new_mode = if socket.assigns.diet_mode, do: nil, else: socket.assigns.diet_mode_available
    all_posts = filter_by_diet(socket.assigns.all_posts_all, new_mode)
    first_page = Enum.take(all_posts, @per_page)
    subscribe_to_posts(first_page)

    {:noreply,
     socket
     |> assign(:diet_mode, new_mode)
     |> assign(:all_posts, all_posts)
     |> assign(:displayed_post_ids, MapSet.new(first_page, & &1.id))
     |> stream(:posts, first_page, reset: true)
     |> assign(:page, 1)
     |> assign(:posts_exhausted, length(all_posts) <= @per_page)}
  end

  def handle_event("react", %{"type_" => type, "id" => post_id}, socket) do
    case is_nil(socket.assigns.user) do
      true ->
        {:noreply, assign(socket, :must_be_loged_in, 1)}

      false ->
        case type do
          "upvote" ->
            Posts.upvote_post(post_id, socket.assigns.user.id)

          "downvote" ->
            Posts.downvote_post(post_id, socket.assigns.user.id)
        end

        {:noreply, socket}
    end
  end

  defp apply_action(socket, :index, _params) do
    maybe_track_user(%{}, socket)

    assign(socket, :recipe_landing, false)
  end

  defp apply_action(
         socket,
         :share_social_media,
         %{"id" => id, "social_media" => social_media} = params
       ) do
    maybe_track_user(%{}, socket)
    user = socket.assigns[:user]
    socket = assign(socket, :share_return_to, share_return_path(params))

    cond do
      not Mehungry.Social.platform_enabled?(social_media, user) ->
        socket
        |> put_flash(:error, "Sharing to #{social_media} is currently unavailable.")
        |> push_patch(to: ~p"/home")

      true ->
        recipe = Food.get_recipe!(id, get_user_language(socket))

        # People post only their own recipes (also enforced where the post is
        # made: Mehungry.Social.share_recipe/4).
        cond do
          is_nil(user) or recipe.user_id != user.id ->
            socket
            |> put_flash(:error, gettext("You can only post your own recipes."))
            |> push_patch(to: ~p"/home")

          recipe.private == true ->
            socket
            |> put_flash(
              :error,
              gettext("This recipe is private. Make it public before posting it.")
            )
            |> push_patch(to: ~p"/home")

          true ->
            Posts.subscribe_to_recipe(%{recipe_id: recipe.id})

            socket
            |> assign(:recipe, recipe)
            |> assign(:social_media, social_media)
        end
    end
  end

  defp apply_action(socket, :show_recipe, %{"id" => id}) do
    maybe_track_user(%{}, socket)

    recipe =
      Food.get_recipe!(
        id |> String.split("#") |> List.first() |> String.to_integer(),
        get_user_language(socket)
      )

    # A private recipe is a 404 for everyone it isn't visible to.
    if not is_nil(recipe) and not Food.can_view_recipe?(recipe, socket.assigns.user) do
      raise Ecto.NoResultsError, queryable: Mehungry.Food.Recipe
    end

    if !is_nil(recipe) do
      Posts.subscribe_to_recipe(%{recipe_id: recipe.id})

      user = socket.assigns.user

      user_recipes =
        case is_nil(user) do
          true ->
            []

          false ->
            Users.list_user_saved_recipe_ids(user)
        end

      socket
      |> MehungryWeb.RecipeSeo.assign(recipe)
      |> assign(:recipe, recipe)
      |> assign(:current_user_recipes, user_recipes)
    else
      socket |> put_flash(:error, "Recipe not found") |> push_navigate(to: "/home")
    end
  end

  defp get_user_language(socket) do
    # URL locale (RestoreLocale) wins; profile preference is the fallback.
    profile = Map.get(socket.assigns, :user_profile)
    socket.assigns[:current_language] || (profile && profile.language_preference)
  end

  defp subscribe_to_posts(posts) do
    Enum.each(posts, fn post -> Posts.subscribe_to_post(%{post_id: post.id}) end)
  end

  # Fire-and-forget warm of `:recipes_cache` for the recipes referenced by the
  # given posts. `Food.get_recipe!/1` populates the cache as a side effect, so
  # a later click resolves from cache. Runs under the app Task supervisor and is
  # deliberately unlinked from the LiveView — a failed prefetch must never take
  # the feed down, and slow DB reads must not block the socket.
  defp prefetch_recipe_cache(posts) do
    recipe_ids =
      posts
      |> Enum.map(& &1.reference_id)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    Task.Supervisor.start_child(Mehungry.TaskSupervisor, fn ->
      Enum.each(recipe_ids, fn id -> Food.get_recipe!(id) end)
    end)
  end

  @impl true
  def handle_params(params, uri, socket) do
    socket = assign(socket, :path, uri)
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  @impl true
  def handle_info({MehungryWeb.Onboarding.FormComponent, "profile-saved"}, socket) do
    user_profile = Accounts.get_user_profile_by_user_id(socket.assigns.user.id)

    {:noreply,
     socket
     |> assign(:user_profile, user_profile)}
  end

  # Where the share dialog goes when it closes: back to the profile's Created
  # tab when it was opened from there, else the feed.
  defp share_return_path(%{"return_to" => "profile"}), do: ~p"/profile?tab=created"
  defp share_return_path(_params), do: ~p"/home"

  defp leave_share(socket) do
    case socket.assigns[:share_return_to] do
      "/home" <> _ = path -> push_patch(socket, to: path)
      nil -> push_patch(socket, to: ~p"/home")
      path -> push_navigate(socket, to: path)
    end
  end

  @impl true
  def handle_info(
        {MehungryWeb.SocialMediaPostComponent, %{post_result: results} = _parameters},
        socket
      ) do
    results =
      Enum.map(results, fn
        # Successful posts carry no body; decoding nil would crash the
        # LiveView and swallow the result screen.
        {name, status, nil} ->
          {name, status, nil}

        {name, status, body} ->
          message =
            case Jason.decode(body) do
              {:ok, decoded} -> get_in(decoded, ["error", "message"]) || body
              {:error, _} -> body
            end

          {name, status, message}
      end)

    send_update(MehungryWeb.SocialMediaPostComponent, %{
      state: :result,
      results: results,
      id: "recipe_social_media_component"
    })

    {:noreply, socket}
  end

  @impl true
  def handle_info({MehungryWeb.SocialMediaPostComponent, :close}, socket) do
    {:noreply, leave_share(socket)}
  end

  @impl true
  def handle_info(%{new_vote: vote, type_: _type_}, socket) do
    post = Posts.get_post!(vote.post_id)

    update_post = fn list ->
      Enum.map(list, fn x -> if x.id == post.id, do: post, else: x end)
    end

    socket = assign(socket, :all_posts, update_post.(socket.assigns.all_posts))

    socket =
      if MapSet.member?(socket.assigns.displayed_post_ids, post.id) do
        stream_insert(socket, :posts, post)
      else
        socket
      end

    {:noreply, socket}
  end

  # Difficulty is stored as an integer (1/2/3); tolerate legacy string values.
  # Returns {localized label, tailwind dot color} for the card eyebrow — mirrors
  # the same helper on RecipeDetailsComponent so the feed card and detail page
  # read difficulty identically.
  defp difficulty_label(d) when d in [1, "1", "Easy"], do: {gettext("Easy"), "bg-green-500"}
  defp difficulty_label(d) when d in [2, "2", "Medium"], do: {gettext("Medium"), "bg-yellow-500"}
  defp difficulty_label(d) when d in [3, "3", "Hard"], do: {gettext("Hard"), "bg-red-500"}
  defp difficulty_label(_), do: {gettext("Easy"), "bg-green-500"}

  # Keeps only posts whose referenced recipe carries the diet-mode hashtag.
  defp filter_by_diet(posts, nil), do: posts

  defp filter_by_diet(posts, mode) do
    tag = Atom.to_string(mode)
    # Weekly-plan cards aren't recipes, so diet-mode can't classify them — always
    # keep them in the feed.
    Enum.filter(posts, fn post ->
      post.type_ == "WEEKLY_PLAN" or (post.reference && recipe_has_tag?(post.reference, tag))
    end)
  end

  defp recipe_has_tag?(%{recipe_hashtags: recipe_hashtags}, tag) when is_list(recipe_hashtags) do
    Enum.any?(recipe_hashtags, fn rh -> match?(%{title: ^tag}, rh.hashtag) end)
  end

  defp recipe_has_tag?(_recipe, _tag), do: false
end
