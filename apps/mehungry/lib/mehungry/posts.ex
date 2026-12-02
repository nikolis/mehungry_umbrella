defmodule Mehungry.Posts do
  alias Mehungry.Posts.CommentVote

  @moduledoc """
  The Posts context.
  """

  import Ecto.Query, warn: false

  alias Mehungry.Repo
  alias Mehungry.Food.Recipe
  alias Mehungry.Posts.Post
  alias Mehungry.Users
  alias Mehungry.Accounts.User

  @doc """
  Returns the list of posts.

  ## Examples

      iex> list_posts()
      [%Post{}, ...]

  """
  @doc """
  Preloads the vote associations a feed card needs (`:upvotes`/`:downvotes` on
  each post) for a *page* of posts, so the mobile feed can report
  `likes_count`/`liked_by_me` without a per-card query. Comments are already
  preloaded on `post.reference` by `list_posts/1`.
  """
  def preload_engagement(posts), do: Repo.preload(posts, [:upvotes, :downvotes])

  @doc """
  Engagement summary for a single recipe (mobile recipe-detail view):
  `%{likes_count, comments_count, liked_by_me}`. Comments hang off the recipe;
  votes hang off the recipe's post(s). `user_id` may be `nil` (logged-out).
  """
  def get_recipe_engagement(recipe_id, user_id \\ nil) do
    post_ids = Repo.all(from(p in Post, where: p.reference_id == ^recipe_id, select: p.id))

    comments_count =
      Repo.aggregate(from(c in Mehungry.Posts.Comment, where: c.recipe_id == ^recipe_id), :count)

    likes_count =
      if post_ids == [] do
        0
      else
        Repo.aggregate(
          from(u in Mehungry.Posts.PostUpvote, where: u.post_id in ^post_ids),
          :count
        )
      end

    liked_by_me =
      is_integer(user_id) and post_ids != [] and
        Repo.exists?(
          from(u in Mehungry.Posts.PostUpvote,
            where: u.post_id in ^post_ids and u.user_id == ^user_id
          )
        )

    %{likes_count: likes_count, comments_count: comments_count, liked_by_me: liked_by_me}
  end

  @doc """
  Likes a recipe for the mobile API (`POST /recipes/:id/like`). Ensures a single
  upvote on the recipe's primary post exists (idempotent — unlike the toggling
  `upvote_post/2`). Returns `{:ok, engagement}` or `{:error, :not_found}` when
  the recipe has no post yet.
  """
  def like_recipe(recipe_id, user_id) do
    case primary_post_for_recipe(recipe_id) do
      %Post{} = post ->
        if get_upvote_from(user_id, post.id) == [], do: upvote_post(post.id, user_id)
        {:ok, get_recipe_engagement(recipe_id, user_id)}

      nil ->
        {:error, :not_found}
    end
  end

  @doc "Unlikes a recipe (`DELETE /recipes/:id/like`)."
  def unlike_recipe(recipe_id, user_id) do
    case primary_post_for_recipe(recipe_id) do
      %Post{} = post ->
        delete_upvotes(user_id, post.id)
        {:ok, get_recipe_engagement(recipe_id, user_id)}

      nil ->
        {:error, :not_found}
    end
  end

  defp primary_post_for_recipe(recipe_id) do
    Repo.one(from(p in Post, where: p.reference_id == ^recipe_id, order_by: [asc: p.id], limit: 1))
  end

  def count_user_posts(nil), do: nil

  def count_user_posts(user_id) do
    from(p in Post,
      where: p.user_id == ^user_id,
      select: count(p.id)
    )
    |> Repo.one()
  end

  # The feed grades and re-ranks candidate posts in Elixir, so it can't order in
  # SQL. Instead of loading the whole table on every mount, we cap the candidate
  # set to the most recent N posts and rank within that window. This keeps mount
  # cost (query, preload, grading, socket memory) constant regardless of how many
  # posts exist. Only the fields the feed card actually renders are preloaded.
  @feed_candidate_window 200

  # The feed is public: a post about a private recipe never enters it (the post
  # row stays, so it shows again once the recipe is made public).
  defp without_private_recipes(query) do
    from(p in query,
      left_join: r in assoc(p, :reference),
      where: is_nil(r.id) or coalesce(r.private, false) == false
    )
  end

  def list_posts(nil) do
    now = NaiveDateTime.utc_now()
    ai_emails = ai_bot_emails()
    penalty = ai_content_penalty()

    from(p in Post, order_by: [desc: p.inserted_at, desc: p.id], limit: @feed_candidate_window)
    |> without_private_recipes()
    |> Repo.all()
    |> Repo.preload([
      :user,
      :published_meal_plan,
      # Post-level engagement, used by WEEKLY_PLAN cards (recipe posts count
      # their likes/comments through `reference` instead). Empty for recipe posts.
      :upvotes,
      :comments,
      reference: [
        :user_recipes,
        :user,
        :comments,
        recipe_hashtags: [:hashtag]
      ]
    ])
    # Even the anonymous feed favors human content: rank by recency, minus the
    # AI penalty for bot-authored posts (see list_posts/1 for %User{}).
    |> Enum.map(fn x ->
      recency_hours = NaiveDateTime.diff(now, x.inserted_at, :second) / 3600.0
      recency_score = :math.exp(-recency_hours / 96.0) * 3.0
      score = if ai_post?(x, ai_emails), do: recency_score - penalty, else: recency_score
      {x, score}
    end)
    |> Enum.sort_by(fn {_x, score} -> score end, :desc)
    |> Enum.map(fn {x, _score} -> x end)
  end

  def list_posts(%User{} = user) do
    now = NaiveDateTime.utc_now()
    ai_emails = ai_bot_emails()
    penalty = ai_content_penalty()
    user_pref_table = Users.calculate_user_pref_table(user)
    follow_ids = Users.list_user_follows(user) |> Enum.map(& &1.follow_id)
    blocked_ids = Mehungry.Moderation.blocked_ids(user)

    from(p in Post,
      # Posts by users this viewer blocked never enter the candidate window.
      where: p.user_id not in ^blocked_ids,
      order_by: [desc: p.inserted_at, desc: p.id],
      limit: @feed_candidate_window
    )
    |> without_private_recipes()
    |> Repo.all()
    |> Repo.preload([
      :user,
      :published_meal_plan,
      # Post-level engagement, used by WEEKLY_PLAN cards (recipe posts count
      # their likes/comments through `reference` instead). Empty for recipe posts.
      :upvotes,
      :comments,
      reference: [
        :user,
        :user_recipes,
        # Feed card only counts comments; the :user preload is dropped here (it is
        # loaded on the recipe-detail view, not the feed).
        :comments,
        recipe_hashtags: [:hashtag],
        recipe_ingredients: [ingredient: [:category]]
      ]
    ])
    |> Enum.map(fn x ->
      grading_score = feed_grading_score(x, user_pref_table, follow_ids)
      recency_hours = NaiveDateTime.diff(now, x.inserted_at, :second) / 3600.0
      decay = :math.exp(-recency_hours / 96.0)
      # Both the freshness term AND the affinity (grading) term decay with age.
      # Grading used to be permanent, so a well-graded recipe (follow/preference
      # bonus, up to 5+) stayed pinned above fresh content forever — a month-old
      # recipe would out-rank a brand-new meal-plan post whose baseline grading is
      # 1.0. Time-weighting grading means affinity only breaks ties among roughly
      # contemporary posts; stale posts sink regardless of how well they grade, so
      # new posts (recipes or meal plans alike) can surface at the top.
      base = decay * 3.0 + grading_score * decay
      score = if ai_post?(x, ai_emails), do: base - penalty, else: base
      {x, score}
    end)
    |> Enum.sort_by(fn {_x, score} -> score end, :desc)
    |> Enum.map(fn {x, _score} -> x end)
  end

  # Grading score that a post contributes to its feed rank. Recipe posts are
  # graded on the recipe's ingredient categories against the user's preferences
  # (plus a follow bonus). Reference-less posts like WEEKLY_PLAN cards have no
  # recipe to grade, so they'd otherwise always score 0 and sink below every
  # recipe of the same age. Instead give them the same neutral baseline a recipe
  # with no matching preference rule gets (1.0) and the same follow bonus keyed
  # on the post's author — so a meal-plan post ranks alongside recipes and can
  # surface at the top of the feed.
  defp feed_grading_score(%Post{type_: "WEEKLY_PLAN"} = post, _user_pref_table, follow_ids) do
    if post.user_id in follow_ids, do: 1.0 + 4, else: 1.0
  end

  defp feed_grading_score(post, user_pref_table, follow_ids) do
    Users.calculate_recipe_grading(post.reference, user_pref_table, follow_ids)
  end

  defp ai_bot_emails, do: Application.get_env(:mehungry, :ai_bot_emails, [])
  defp ai_content_penalty, do: Application.get_env(:mehungry, :ai_content_penalty, 3.0)

  # A post is AI-generated when its author is one of the configured bot accounts.
  # Both `post.user` and `post.reference.user` are preloaded in list_posts/1.
  defp ai_post?(post, ai_emails) do
    u = post.user
    u != nil and (u.email in ai_emails or u.canonical_email in ai_emails)
  end

  # For each recipe, prefer the post whose language_name matches the user's language.
  # Falls back to the first post for that recipe (original language) if no translation post exists.
  # Also applies recipe_translations to post.reference so the recipe title is in the user's language.
  def localize_for_language(posts, nil), do: posts

  def localize_for_language(posts, language_name) do
    # Pick best post per dedup key, preserving score-based order. Recipe posts
    # dedup by `reference_id` (so per-language variants of one recipe collapse to
    # the best match); reference-less posts (e.g. WEEKLY_PLAN cards) dedup by their
    # own id so they stay distinct instead of all collapsing under `nil`.
    selected_by_key =
      posts
      |> Enum.group_by(&localize_key/1)
      |> Map.new(fn {key, group} ->
        best = Enum.find(group, List.first(group), &(&1.language_name == language_name))
        {key, best}
      end)

    selected =
      posts
      |> Enum.uniq_by(&localize_key/1)
      |> Enum.map(&Map.get(selected_by_key, localize_key(&1)))
      |> Enum.reject(&is_nil/1)

    recipe_ids = selected |> Enum.map(& &1.reference_id) |> Enum.reject(&is_nil/1)
    translations = Mehungry.Food.load_recipe_translations_map(recipe_ids, language_name)

    Enum.map(selected, fn post ->
      case {post.reference, Map.get(translations, post.reference_id)} do
        {nil, _} ->
          post

        {_, nil} ->
          post

        {ref, translation} ->
          %{post | reference: Mehungry.Food.apply_recipe_translation(ref, translation)}
      end
    end)
  end

  # Dedup key for feed localization: recipe posts collapse per recipe; a
  # reference-less post keeps its own identity.
  defp localize_key(%{reference_id: ref_id}) when not is_nil(ref_id), do: {:ref, ref_id}
  defp localize_key(%{id: id}), do: {:post, id}

  @doc """
  Gets a single post.

  Raises `Ecto.NoResultsError` if the Post does not exist.

  ## Examples

  iex> get_post!(123)
  %Post{}

  iex> get_post!(456)
  ** (Ecto.NoResultsError)

  """

  #      comments: [:user, votes: [:user], comment_answers: [:user, votes: [:user]]]

  def get_post!(id) do
    Repo.get!(Post, id)
    |> Repo.preload([
      :user,
      :published_meal_plan,
      :upvotes,
      :downvotes,
      # WEEKLY_PLAN posts carry their own comments (recipe posts use reference).
      comments: [:user],
      reference: [
        :user,
        :user_recipes,
        [recipe_hashtags: [:hashtag]],
        recipe_ingredients: [:ingredient],
        comments: [:user]
      ]
    ])
  end

  def subscribe_to_recipe(%{recipe_id: recipe_id}) do
    Phoenix.PubSub.subscribe(Mehungry.PubSub, "recipe:" <> to_string(recipe_id))
  end

  defp broadcast_change({:ok, comment}) do
    Phoenix.PubSub.broadcast(Mehungry.PubSub, "recipe:" <> to_string(comment.recipe_id), %{
      new_comment: comment
    })

    {:ok, comment}
  end

  def subscribe_to_post(%{post_id: post_id}) do
    Phoenix.PubSub.subscribe(Mehungry.PubSub, "post:" <> to_string(post_id))
  end

  defp broadcast_vote({:ok, vote}, type_) do
    Phoenix.PubSub.broadcast(Mehungry.PubSub, "post:" <> to_string(vote.post_id), %{
      new_vote: vote,
      type_: type_
    })

    {:ok, vote}
  end

  defp broadcast_comment_vote({:ok, comment}, type_) do
    Phoenix.PubSub.broadcast(Mehungry.PubSub, "recipe:" <> to_string(comment.recipe_id), %{
      new_comment_vote: comment,
      type_: type_
    })

    {:ok, comment}
  end

  @doc """
  Creates a post.

  ## Examples

  iex> create_post(%{field: value})
  {:ok, %Post{}}

  iex> create_post(%{field: bad_value})
  {:error, %Ecto.Changeset{}}

  """
  def create_post(%Recipe{} = recipe) do
    attrs =
      %{
        reference_id: recipe.id,
        md_media_url: recipe.image_url,
        user_id: recipe.user_id,
        title: recipe.title,
        type_: "RECIPE"
      }

    %Post{}
    |> Post.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Creates a `WEEKLY_PLAN` feed post from a generated `WeeklyPlanGraphic`. The card
  image is the post media, so it renders in the home feed like any other post
  (likes/share), and the post carries the author + caption. `title` defaults from
  the graphic's week/goal but can be overridden.
  """
  def create_weekly_plan_post(%Mehungry.Food.WeeklyPlanGraphic{} = graphic, title, opts \\ []) do
    plan_id = opts[:published_meal_plan_id]

    # One feed post per published plan: re-posting the same week replaces the old
    # card so the feed never shows two posts for the same dates (the published
    # plan itself is upserted in `PublishedPlans.publish_week/3`).
    if plan_id do
      Repo.delete_all(
        from(p in Post, where: p.type_ == "WEEKLY_PLAN" and p.published_meal_plan_id == ^plan_id)
      )
    end

    attrs = %{
      type_: "WEEKLY_PLAN",
      user_id: graphic.user_id,
      weekly_plan_graphic_id: graphic.id,
      # Links the feed post to the full, crawlable plan snapshot so clicking it
      # opens `/meal-plans/:slug` (the day-by-day details) instead of the raw
      # card image. Optional: older posts / a failed publish fall back to the
      # photo in the feed card.
      published_meal_plan_id: opts[:published_meal_plan_id],
      title: title,
      md_media_url: graphic.image_url,
      description: graphic.caption,
      language_name: graphic.locale
    }

    %Post{}
    |> Post.changeset(attrs)
    |> Repo.insert()
  end

  def create_post_for_translation(%Recipe{} = recipe, translation) do
    attrs = %{
      reference_id: recipe.id,
      md_media_url: recipe.image_url,
      user_id: recipe.user_id,
      title: translation.title,
      language_name: translation.language_name,
      type_: "RECIPE"
    }

    %Post{}
    |> Post.changeset(attrs)
    |> Repo.insert()
  end

  def post_exists_for?(recipe_id, nil) do
    from(p in Post, where: p.reference_id == ^recipe_id and is_nil(p.language_name))
    |> Repo.exists?()
  end

  def post_exists_for?(recipe_id, language_name) do
    from(p in Post, where: p.reference_id == ^recipe_id and p.language_name == ^language_name)
    |> Repo.exists?()
  end

  @doc """
  Keeps a recipe's feed post media in sync with the recipe's own image.

  `md_media_url` is a snapshot of `recipe.image_url` taken when the post is first
  created, so it drifts whenever the recipe's image later changes. This reconciles
  both directions idempotently:

    * backfills the post for a recipe that never got one (e.g. created without an
      image — a post requires `md_media_url`, so it couldn't be made then), and
    * repoints every existing `RECIPE` post for the recipe (all language variants)
      at the recipe's current image.

  No-ops while the recipe has no image. Safe to call on every create/update.
  """
  def sync_recipe_post_media(%Recipe{image_url: image_url}) when image_url in [nil, ""], do: :ok

  def sync_recipe_post_media(%Recipe{} = recipe) do
    unless post_exists_for?(recipe.id, nil) do
      create_post(recipe)
    end

    from(p in Post,
      where:
        p.reference_id == ^recipe.id and p.type_ == "RECIPE" and
          p.md_media_url != ^recipe.image_url
    )
    |> Repo.update_all(
      set: [md_media_url: recipe.image_url, updated_at: NaiveDateTime.utc_now(:second)]
    )

    :ok
  end

  @doc """
  Updates a post.

  ## Examples

      iex> update_post(post, %{field: new_value})
      {:ok, %Post{}}

      iex> update_post(post, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_post(%Post{} = post, attrs) do
    post
    |> Post.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a post.

  ## Examples

      iex> delete_post(post)
      {:ok, %Post{}}

      iex> delete_post(post)
      {:error, %Ecto.Changeset{}}

  """
  def delete_post(%Post{} = post) do
    Repo.delete(post)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking post changes.

  ## Examples

      iex> change_post(post)
      %Ecto.Changeset{data: %Post{}}

  """
  def change_post(%Post{} = post, attrs \\ %{}) do
    Post.changeset(post, attrs)
  end

  alias Mehungry.Posts.Comment

  @doc """
  Returns the list of comments.

  ## Examples

      iex> list_comments()
      [%Comment{}, ...]

  """
  def list_comments do
    Repo.all(Comment)
  end

  def count_user_comments(nil), do: nil

  def count_user_comments(user_id) do
    from(c in Comment,
      where: c.user_id == ^user_id,
      select: count(c.id)
    )
    |> Repo.one()
  end

  @doc """
  Gets a single comment.

  Raises `Ecto.NoResultsError` if the Comment does not exist.

  ## Examples

      iex> get_comment!(123)
      %Comment{}

      iex> get_comment!(456)
      ** (Ecto.NoResultsError)

  """
  def get_comment!(id) do
    Repo.get!(Comment, id)
    |> Repo.preload([:user, comment_answers: [:user, votes: [:user]], votes: [:user]])
  end

  @doc """
  Creates a comment.

  ## Examples

      iex> create_comment(%{field: value})
      {:ok, %Comment{}}

      iex> create_comment(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_comment(attrs \\ %{}) do
    result =
      %Comment{}
      |> Comment.changeset(attrs)
      |> Repo.insert()

    case result do
      {:ok, comment} ->
        broadcast_change(result)
        notify_recipe_author(comment)
        result

      {:error, _} ->
        result
    end
  end

  # Notify a recipe's author that someone commented (any client — LiveView, REST,
  # channel — reaches this one function). No-op for post comments and for
  # self-comments (suppressed in `Notifications.create/3`).
  defp notify_recipe_author(%{recipe_id: nil}), do: :ok

  defp notify_recipe_author(%{recipe_id: recipe_id, user_id: actor_id, text: text}) do
    case Repo.get(Recipe, recipe_id) do
      %Recipe{user_id: author_id, title: title} when not is_nil(author_id) ->
        Mehungry.Notifications.emit(author_id, "comment",
          actor_id: actor_id,
          subject_type: "recipe",
          subject_id: recipe_id,
          data: %{recipe_title: title, preview: preview(text)}
        )

      _ ->
        :ok
    end
  end

  # Notify a comment's author that someone replied. The deep-link points at the
  # recipe the comment lives on (answers surface inside the recipe detail).
  defp notify_comment_author(%{recipe_id: recipe_id, user_id: author_id}, answer)
       when not is_nil(recipe_id) do
    Mehungry.Notifications.emit(author_id, "comment_answer",
      actor_id: answer.user_id,
      subject_type: "recipe",
      subject_id: recipe_id,
      data: %{preview: preview(answer.text)}
    )
  end

  defp notify_comment_author(_comment, _answer), do: :ok

  defp preview(text) when is_binary(text), do: String.slice(text, 0, 140)
  defp preview(_), do: nil

  @doc """
  Creates a comment attached to a post (e.g. a WEEKLY_PLAN meal-plan post) and
  broadcasts it on the post's topic so the feed card and the plan details page
  update live. Mirrors `create_comment/1` but keyed on `post_id` rather than a
  recipe.
  """
  def create_post_comment(attrs) do
    result =
      %Comment{}
      |> Comment.changeset(attrs)
      |> Repo.insert()

    case result do
      {:ok, comment} ->
        comment = Repo.preload(comment, :user)

        # Broadcast on a comments-only topic — NOT the shared "post:<id>" topic the
        # home feed subscribes to. The feed's injected `%{new_comment}` handler
        # assumes a recipe-keyed comment and would crash on a post comment's nil
        # recipe_id. Only the plan details page listens here.
        Phoenix.PubSub.broadcast(
          Mehungry.PubSub,
          post_comments_topic(comment.post_id),
          %{new_comment: comment}
        )

        {:ok, comment}

      {:error, _} ->
        result
    end
  end

  @doc "Subscribe to a post's comment stream (the plan details page)."
  def subscribe_to_post_comments(post_id) do
    Phoenix.PubSub.subscribe(Mehungry.PubSub, post_comments_topic(post_id))
  end

  defp post_comments_topic(post_id), do: "post:" <> to_string(post_id) <> ":comments"

  @doc "Comments on a post, oldest first, with their authors preloaded."
  def list_post_comments(post_id) do
    from(c in Comment, where: c.post_id == ^post_id, order_by: [asc: c.inserted_at, asc: c.id])
    |> Repo.all()
    |> Repo.preload(:user)
  end

  @doc """
  The WEEKLY_PLAN feed post for a published meal plan (there is at most one — see
  `create_weekly_plan_post/3`), preloaded with its author, likes and comments.
  Returns `nil` for plans published before the feed-post link existed.
  """
  def get_weekly_plan_post_for_plan(plan_id) do
    from(p in Post,
      where: p.type_ == "WEEKLY_PLAN" and p.published_meal_plan_id == ^plan_id,
      limit: 1
    )
    |> Repo.one()
    |> case do
      nil -> nil
      post -> Repo.preload(post, [:user, :upvotes, comments: [:user]])
    end
  end

  @doc """
  Updates a comment.

  ## Examples

      iex> update_comment(comment, %{field: new_value})
      {:ok, %Comment{}}

      iex> update_comment(comment, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_comment(%Comment{} = comment, attrs) do
    comment
    |> Comment.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a comment.

  ## Examples

      iex> delete_comment(comment)
      {:ok, %Comment{}}

      iex> delete_comment(comment)
      {:error, %Ecto.Changeset{}}

  """
  def delete_comment(%Comment{} = comment) do
    Repo.delete(comment)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking comment changes.

  ## Examples

      iex> change_comment(comment)
      %Ecto.Changeset{data: %Comment{}}

  """
  def change_comment(%Comment{} = comment, attrs \\ %{}) do
    Comment.changeset(comment, attrs)
  end

  alias Mehungry.Posts.CommentAnswer

  @doc """
  Returns the list of comment_answers.

  ## Examples

      iex> list_comment_answers()
      [%CommentAnswer{}, ...]

  """
  def list_comment_answers do
    Repo.all(CommentAnswer)
  end

  @doc """
  Gets a single comment_answer.

  Raises `Ecto.NoResultsError` if the Comment answer does not exist.

  ## Examples

      iex> get_comment_answer!(123)
      %CommentAnswer{}

      iex> get_comment_answer!(456)
      ** (Ecto.NoResultsError)

  """
  def get_comment_answer!(id), do: Repo.get!(CommentAnswer, id)

  @doc """
  Creates a comment_answer.

  ## Examples

      iex> create_comment_answer(%{field: value})
      {:ok, %CommentAnswer{}}

      iex> create_comment_answer(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_comment_answer(attrs \\ %{}) do
    result =
      %CommentAnswer{}
      |> CommentAnswer.changeset(attrs)
      |> Repo.insert()

    case result do
      {:ok, comment_answer} ->
        comment = get_comment!(comment_answer.comment_id)
        broadcast_change({:ok, comment})
        notify_comment_author(comment, comment_answer)
        result

      {:error, _} ->
        result
    end
  end

  @doc """
  Updates a comment_answer.

  ## Examples

      iex> update_comment_answer(comment_answer, %{field: new_value})
      {:ok, %CommentAnswer{}}

      iex> update_comment_answer(comment_answer, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_comment_answer(%CommentAnswer{} = comment_answer, attrs) do
    comment_answer
    |> CommentAnswer.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a comment_answer.

  ## Examples

      iex> delete_comment_answer(comment_answer)
      {:ok, %CommentAnswer{}}

      iex> delete_comment_answer(comment_answer)
      {:error, %Ecto.Changeset{}}

  """
  def delete_comment_answer(%CommentAnswer{} = comment_answer) do
    Repo.delete(comment_answer)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking comment_answer changes.

  ## Examples

      iex> change_comment_answer(comment_answer)
      %Ecto.Changeset{data: %CommentAnswer{}}

  """
  def change_comment_answer(%CommentAnswer{} = comment_answer, attrs \\ %{}) do
    CommentAnswer.changeset(comment_answer, attrs)
  end

  alias Mehungry.Posts.PostUpvote

  @doc """
  Returns the list of post_upvotes.

  ## Examples

      iex> list_post_upvotes()
      [%PostUpvote{}, ...]

  """
  def list_post_upvotes do
    Repo.all(PostUpvote)
  end

  @doc """
  Gets a single post_upvote.

  Raises `Ecto.NoResultsError` if the Post upvote does not exist.

  ## Examples

      iex> get_post_upvote!(123)
      %PostUpvote{}

      iex> get_post_upvote!(456)
      ** (Ecto.NoResultsError)

  """
  def get_post_upvote!(id), do: Repo.get!(PostUpvote, id)

  @doc """
  Creates a post_upvote.

  ## Examples

      iex> create_post_upvote(%{field: value})
      {:ok, %PostUpvote{}}

      iex> create_post_upvote(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_post_upvote(attrs \\ %{}) do
    %PostUpvote{}
    |> PostUpvote.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a post_upvote.

  ## Examples

      iex> update_post_upvote(post_upvote, %{field: new_value})
      {:ok, %PostUpvote{}}

      iex> update_post_upvote(post_upvote, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_post_upvote(%PostUpvote{} = post_upvote, attrs) do
    post_upvote
    |> PostUpvote.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a post_upvote.

  ## Examples

      iex> delete_post_upvote(post_upvote)
      {:ok, %PostUpvote{}}

      iex> delete_post_upvote(post_upvote)
      {:error, %Ecto.Changeset{}}

  """
  def delete_post_upvote(%PostUpvote{} = post_upvote) do
    Repo.delete(post_upvote)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking post_upvote changes.

  ## Examples

      iex> change_post_upvote(post_upvote)
      %Ecto.Changeset{data: %PostUpvote{}}

  """
  def change_post_upvote(%PostUpvote{} = post_upvote, attrs \\ %{}) do
    PostUpvote.changeset(post_upvote, attrs)
  end

  alias Mehungry.Posts.PostDownvote

  @doc """
  Returns the list of post_downvotes.

  ## Examples

      iex> list_post_downvotes()
      [%PostDownvote{}, ...]

  """
  def list_post_downvotes do
    Repo.all(PostDownvote)
  end

  @doc """
  Gets a single post_downvote.

  Raises `Ecto.NoResultsError` if the Post downvote does not exist.

  ## Examples

      iex> get_post_downvote!(123)
      %PostDownvote{}

      iex> get_post_downvote!(456)
      ** (Ecto.NoResultsError)

  """
  def get_post_downvote!(id), do: Repo.get!(PostDownvote, id)

  @doc """
  Creates a post_downvote.

  ## Examples

      iex> create_post_downvote(%{field: value})
      {:ok, %PostDownvote{}}

      iex> create_post_downvote(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_post_downvote(attrs \\ %{}) do
    %PostDownvote{}
    |> PostDownvote.changeset(attrs)
    |> Repo.insert()
  end

  def downvote_post(post_id, user_id) do
    downvote = get_downvote_from(user_id, post_id)
    upvote = get_upvote_from(user_id, post_id)

    if upvote do
      delete_upvotes(user_id, post_id)
    end

    if not Enum.empty?(downvote) do
      delete_downvotes(user_id, post_id)
      broadcast_vote({:ok, %{post_id: post_id}}, "downvote")
      :already_downvoted
    else
      result =
        %PostDownvote{}
        |> PostDownvote.changeset(%{user_id: user_id, post_id: post_id})
        |> Repo.insert()

      broadcast_vote(result, "downvote")
    end
  end

  def get_comment_votes_for_user(user_id, comment_id) do
    from(c in CommentVote,
      where: c.user_id == ^user_id and c.comment_id == ^comment_id
    )
    |> Repo.one()
  end

  def vote_comment(comment_id, user_id, reaction) do
    vote = get_comment_votes_for_user(user_id, comment_id)
    comment = get_comment!(comment_id)

    get_positive = fn a ->
      case a do
        "true" ->
          true

        "false" ->
          false
      end
    end

    if not is_nil(vote) and vote.positive != reaction do
      update_comment_vote(vote, %{positive: get_positive.(reaction)})
      broadcast_comment_vote({:ok, comment}, "vote")
    else
      %CommentVote{}
      |> CommentVote.changeset(%{user_id: user_id, comment_id: comment_id, positive: reaction})
      |> Repo.insert()

      broadcast_comment_vote({:ok, comment}, "vote")
    end
  end

  def upvote_post(post_id, user_id) do
    downvote = get_downvote_from(user_id, post_id)
    upvote = get_upvote_from(user_id, post_id)

    if downvote do
      delete_downvotes(user_id, post_id)
    end

    if not Enum.empty?(upvote) do
      delete_upvotes(user_id, post_id)
      broadcast_vote({:ok, %{post_id: post_id}}, "downvote")

      :already_downvoted
    else
      result =
        %PostUpvote{}
        |> PostUpvote.changeset(%{user_id: user_id, post_id: post_id})
        |> Repo.insert()

      broadcast_vote(result, "upvote")
    end
  end

  def delete_upvotes(user_id, post_id) do
    from(upvote in PostUpvote,
      where: upvote.user_id == ^user_id and upvote.post_id == ^post_id
    )
    |> Repo.delete_all()
  end

  def delete_downvotes(user_id, post_id) do
    from(downvote in PostDownvote,
      where: downvote.user_id == ^user_id and downvote.post_id == ^post_id
    )
    |> Repo.delete_all()
  end

  def get_downvote_from(user_id, post_id) do
    from(downvote in PostDownvote,
      where: downvote.user_id == ^user_id and downvote.post_id == ^post_id
    )
    |> Repo.all()
  end

  def get_upvote_from(user_id, post_id) do
    from(upvote in PostUpvote,
      where: upvote.user_id == ^user_id and upvote.post_id == ^post_id
    )
    |> Repo.all()
  end

  @doc """
  Updates a post_downvote.

  ## Examples

      iex> update_post_downvote(post_downvote, %{field: new_value})
      {:ok, %PostDownvote{}}

      iex> update_post_downvote(post_downvote, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_post_downvote(%PostDownvote{} = post_downvote, attrs) do
    post_downvote
    |> PostDownvote.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a post_downvote.

  ## Examples

      iex> delete_post_downvote(post_downvote)
      {:ok, %PostDownvote{}}

      iex> delete_post_downvote(post_downvote)
      {:error, %Ecto.Changeset{}}

  """
  def delete_post_downvote(%PostDownvote{} = post_downvote) do
    Repo.delete(post_downvote)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking post_downvote changes.

  ## Examples

      iex> change_post_downvote(post_downvote)
      %Ecto.Changeset{data: %PostDownvote{}}

  """
  def change_post_downvote(%PostDownvote{} = post_downvote, attrs \\ %{}) do
    PostDownvote.changeset(post_downvote, attrs)
  end

  alias Mehungry.Posts.CommentVote

  @doc """
  Returns the list of comment_votes.

  ## Examples

      iex> list_comment_votes()
      [%CommentVote{}, ...]

  """
  def list_comment_votes do
    Repo.all(CommentVote)
  end

  @doc """
  Gets a single comment_vote.

  Raises `Ecto.NoResultsError` if the Comment vote does not exist.

  ## Examples

      iex> get_comment_vote!(123)
      %CommentVote{}

      iex> get_comment_vote!(456)
      ** (Ecto.NoResultsError)

  """
  def get_comment_vote!(id), do: Repo.get!(CommentVote, id)

  @doc """
  Creates a comment_vote.

  ## Examples

      iex> create_comment_vote(%{field: value})
      {:ok, %CommentVote{}}

      iex> create_comment_vote(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_comment_vote(attrs \\ %{}) do
    %CommentVote{}
    |> CommentVote.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a comment_vote.

  ## Examples

      iex> update_comment_vote(comment_vote, %{field: new_value})
      {:ok, %CommentVote{}}

      iex> update_comment_vote(comment_vote, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_comment_vote(%CommentVote{} = comment_vote, attrs) do
    comment_vote
    |> CommentVote.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a comment_vote.

  ## Examples

      iex> delete_comment_vote(comment_vote)
      {:ok, %CommentVote{}}

      iex> delete_comment_vote(comment_vote)
      {:error, %Ecto.Changeset{}}

  """
  def delete_comment_vote(%CommentVote{} = comment_vote) do
    Repo.delete(comment_vote)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking comment_vote changes.

  ## Examples

      iex> change_comment_vote(comment_vote)
      %Ecto.Changeset{data: %CommentVote{}}

  """
  def change_comment_vote(%CommentVote{} = comment_vote, attrs \\ %{}) do
    CommentVote.changeset(comment_vote, attrs)
  end

  alias Mehungry.Posts.CommentAnswerVote

  @doc """
  Returns the list of comment_answer_votes.

  ## Examples

      iex> list_comment_answer_votes()
      [%CommentAnswerVote{}, ...]

  """
  def list_comment_answer_votes do
    Repo.all(CommentAnswerVote)
  end

  @doc """
  Gets a single comment_answer_vote.

  Raises `Ecto.NoResultsError` if the Comment answer vote does not exist.

  ## Examples

      iex> get_comment_answer_vote!(123)
      %CommentAnswerVote{}

      iex> get_comment_answer_vote!(456)
      ** (Ecto.NoResultsError)

  """
  def get_comment_answer_vote!(id), do: Repo.get!(CommentAnswerVote, id)

  @doc """
  Creates a comment_answer_vote.

  ## Examples

      iex> create_comment_answer_vote(%{field: value})
      {:ok, %CommentAnswerVote{}}

      iex> create_comment_answer_vote(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_comment_answer_vote(attrs \\ %{}) do
    %CommentAnswerVote{}
    |> CommentAnswerVote.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a comment_answer_vote.

  ## Examples

      iex> update_comment_answer_vote(comment_answer_vote, %{field: new_value})
      {:ok, %CommentAnswerVote{}}

      iex> update_comment_answer_vote(comment_answer_vote, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_comment_answer_vote(%CommentAnswerVote{} = comment_answer_vote, attrs) do
    comment_answer_vote
    |> CommentAnswerVote.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a comment_answer_vote.

  ## Examples

      iex> delete_comment_answer_vote(comment_answer_vote)
      {:ok, %CommentAnswerVote{}}

      iex> delete_comment_answer_vote(comment_answer_vote)
      {:error, %Ecto.Changeset{}}

  """
  def delete_comment_answer_vote(%CommentAnswerVote{} = comment_answer_vote) do
    Repo.delete(comment_answer_vote)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking comment_answer_vote changes.

  ## Examples

      iex> change_comment_answer_vote(comment_answer_vote)
      %Ecto.Changeset{data: %CommentAnswerVote{}}

  """
  def change_comment_answer_vote(%CommentAnswerVote{} = comment_answer_vote, attrs \\ %{}) do
    CommentAnswerVote.changeset(comment_answer_vote, attrs)
  end
end
