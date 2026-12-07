defmodule Mehungry.ObanWorkers.FacebookLinkCommentWorker do
  @moduledoc """
  Puts the recipe's link in the first comment under a Facebook post of it, as
  the Page — where Facebook shows it as a full preview card (picture, title,
  description from the page's Open Graph tags). A photo post never shows a
  card for a link in its own text, so the post text points to the comment
  instead (`Mehungry.Social.RecipeCaption`).

  Enqueued after every Facebook post of a recipe: the share dialog's photo
  posts (`Mehungry.Social.share_recipe/4`), its Reels
  (`Mehungry.Social.VideoPosts`) and the AI bot's posts
  (`Mehungry.Social.Publisher`).

  A comment's link sometimes shows no card, or one without the picture. Why,
  and what this job does about it:

    * Facebook has not read the page yet — it reads a new URL and fetches its
      image in the background, after the comment is up. So the job first asks
      Facebook to read the URL now (`Facebook.scrape_url/2`), and comments only
      after that. When that reading comes back without the picture yet, the job
      waits a minute and asks again (up to `@image_waits` times), then comments
      anyway.
    * The page cannot be read — a private recipe's page is not public, so a
      private (or deleted) recipe gets no comment.
    * The post is not ready — a Reel is still processing for a while after it is
      published, so Reels are commented on later (`enqueue/5`'s `:delay`), and a
      failed comment is retried.

  One job per post (unique on the post id). A Page disconnected meanwhile, or
  whose token has expired, cancels the job: retrying cannot help.
  """
  use Oban.Worker, queue: :default, max_attempts: 5, unique: [period: 3600, keys: [:post_id]]

  require Logger

  alias Mehungry.Accounts.User
  alias Mehungry.Food.Recipe
  alias Mehungry.Repo
  alias Mehungry.Social.{Facebook, RecipeCaption, RecipeFacts}

  # A photo post is ready at once; the delay only lets it settle.
  @default_delay_seconds 20
  @image_waits 2
  @image_wait_seconds 60

  @doc """
  Queues the comment for the post `post_id` on the Page `page_id`, which
  `user_id`'s Facebook connection holds. Options:

    * `:language` — the post language (as `RecipeFacts.language/2` takes it)
    * `:delay` — seconds to wait first (default #{@default_delay_seconds})
  """
  def enqueue(user_id, page_id, post_id, recipe_id, opts \\ []) do
    %{
      "user_id" => user_id,
      "page_id" => to_string(page_id),
      "post_id" => to_string(post_id),
      "recipe_id" => recipe_id,
      "language" => opts[:language] && to_string(opts[:language])
    }
    |> new(schedule_in: Keyword.get(opts, :delay, @default_delay_seconds))
    |> Oban.insert()
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: args} = job) do
    with {:ok, page} <- page(args["user_id"], args["page_id"]),
         {:ok, recipe} <- public_recipe(args["recipe_id"]),
         language = [language: args["language"]],
         url when is_binary(url) <-
           RecipeFacts.url(recipe, :facebook, RecipeFacts.language(recipe, language)),
         message = RecipeCaption.link_comment(recipe, language),
         :ok <- read_first(page, url, job) do
      comment(page, args["post_id"], message)
    else
      nil -> {:cancel, :no_public_url}
      {:snooze, _seconds} = snooze -> snooze
      {:cancel, _reason} = cancel -> cancel
    end
  end

  defp page(user_id, page_id) do
    with %User{} = user <- Repo.get(User, user_id),
         %{} = page <-
           Enum.find(
             Map.values(user.facebook_token || %{}),
             &(is_map(&1) and &1["id"] == page_id)
           ) do
      {:ok, page}
    else
      _ -> {:cancel, :page_not_connected}
    end
  end

  defp public_recipe(recipe_id) do
    case Repo.get(Recipe, recipe_id) do
      %Recipe{private: true} -> {:cancel, :private_recipe}
      %Recipe{} = recipe -> {:ok, recipe}
      nil -> {:cancel, :recipe_deleted}
    end
  end

  # `job.attempt` counts the waits too (a snooze is an attempt in Oban).
  defp read_first(page, url, job) do
    case Facebook.scrape_url(page, url) do
      {:ok, %{image?: false}} when job.attempt <= @image_waits ->
        {:snooze, @image_wait_seconds}

      {:ok, _read} ->
        :ok

      # Reading first only improves the card; the comment goes up regardless.
      {:error, reason} ->
        Logger.warning("[FacebookLinkComment] reading #{url} failed: #{inspect(reason)}")
        :ok
    end
  end

  defp comment(page, post_id, message) do
    case Facebook.comment(page, post_id, message) do
      {:ok, _comment_id} ->
        :ok

      {:error, {:http_error, _status, body} = reason} ->
        if Facebook.invalid_token?(body), do: {:cancel, :token_expired}, else: {:error, reason}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
