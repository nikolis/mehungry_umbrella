defmodule Mehungry.InsightVideo do
  @moduledoc """
  Animated recipe insight videos: the moving version of the insight graphic
  (photo, headline, macro donut, nutrient claims) as a vertical MP4.

  The app does not render anything. It builds a **card** (`card/1`, plain data
  taken from the recipe's own nutrition) and posts it to an external render
  service (`scripts/insight_video/server.mjs`) through the `:insight_video_client`
  seam; the returned MP4 is stored with `Mehungry.Storage` and recorded as a
  `Mehungry.InsightVideo.Video` row. Same shape as the biomed-fact-miner
  integration (`Mehungry.FactMining`).

  `connection/0` resolves the service `{base_url, auth_token}`: the values saved
  on `/professional/recipes` (`Mehungry.Settings`), else the
  `:insight_video_base_url` / `:insight_video_auth_token` config
  (`INSIGHT_VIDEO_BASE_URL` / `INSIGHT_VIDEO_AUTH_TOKEN` env), else
  `http://127.0.0.1:8822`.

  Two triggers: the admin's "Make video" action on `/professional/recipes`, and
  "Make video" on the Created tab's posting ledger for the people video posting
  is on for (`Mehungry.Social.video_posting_enabled?/1` — while `:owner_only`,
  the owner and their recipe partners). See `docs/growth/insight_video.md`.
  """

  import Ecto.Query, warn: false

  alias Mehungry.{Food, Repo, Settings, Storage}
  alias Mehungry.AI.{InsightCaptioner, RecipeInsight}
  alias Mehungry.InsightVideo.Video
  alias Mehungry.ObanWorkers.RecipeInsightVideoWorker
  alias Mehungry.Social.{RecipeCaption, RecipeCredit}

  @default_base_url "http://127.0.0.1:8822"
  @base_url_key "insight_video_base_url"
  @auth_token_key "insight_video_auth_token"

  # A "high in" claim above this share of the daily reference value is treated
  # as a data error and left off the video.
  @max_plausible_percent_nrv 300
  @max_claims 3
  # The render service's limits for the recipe scenes (it answers 422 beyond them).
  @max_ingredients 40
  @max_steps 30
  @max_line_length 800

  # ── connection ──────────────────────────────────────────────────────────────

  @doc "The live `{base_url, auth_token}` of the render service (token `nil` when unset)."
  def connection do
    base_url =
      present(Settings.get(@base_url_key)) ||
        present(Application.get_env(:mehungry, :insight_video_base_url)) || @default_base_url

    auth_token =
      present(Settings.get(@auth_token_key)) ||
        present(Application.get_env(:mehungry, :insight_video_auth_token))

    {String.trim_trailing(base_url, "/"), auth_token}
  end

  @doc """
  Save the service URL and token from the admin form (`"base_url"`,
  `"auth_token"`, `"clear_token"`). A blank URL goes back to the config/env
  default. A blank token keeps the saved one; `"clear_token" => "true"` removes it.
  """
  def update_connection(%{} = params) do
    base_url = params |> Map.get("base_url", "") |> String.trim()
    auth_token = params |> Map.get("auth_token", "") |> String.trim()

    if base_url == "" or valid_url?(base_url) do
      {:ok, _} = Settings.put(@base_url_key, base_url)

      cond do
        params["clear_token"] == "true" -> {:ok, _} = Settings.put(@auth_token_key, "")
        auth_token != "" -> {:ok, _} = Settings.put(@auth_token_key, auth_token)
        true -> :ok
      end

      :ok
    else
      {:error, :invalid_url}
    end
  end

  # The frame networks take as the video's cover (ms): the whole nutrition card
  # is on screen at 3 s and the protein pulse has settled by 3.3 s — before the
  # recipe scenes start (4 s). Tied to the template's timing
  # (scripts/insight_video/template.html: INSIGHTS_PACE, RECIPE_START).
  @cover_ms 3_300

  @doc """
  The moment of the video (ms) used as its cover on Instagram, TikTok and
  Pinterest: the nutrition card, complete.
  """
  def cover_ms, do: @cover_ms

  @doc "The configured render client (`:insight_video_client`), the seam tests stub."
  def client,
    do: Application.get_env(:mehungry, :insight_video_client, Mehungry.InsightVideo.Client)

  @doc "Liveness probe against the render service: `:ok` or `{:error, reason}`."
  def reachable?, do: client().reachable?()

  # ── card ────────────────────────────────────────────────────────────────────

  @doc """
  The data the render service draws for `recipe` (preloaded with `:user`), or
  `{:error, :no_image}` when the recipe has no cover photo.

  Everything is the recipe's own data: per-serving macros from
  `RecipeInsight.macros/1` (the numbers the static graphic shows), "high in"
  claims from `recipes.badges`, and the recipe itself for the video's
  ingredients and method scenes — `ingredients` and `steps` are the lines the
  captions use (`RecipeCaption.ingredient_lines/1` / `step_lines/1`, whole-recipe
  quantities for `servings`). The headline is the one on the recipe's newest
  insight graphic, or the top insight candidate when there is none. When the only
  thing to say is the "balanced" fallback, the recipe title is the headline
  instead, because a "balanced" headline above a lopsided chart reads as wrong.

  `brand: false` asks for the video without the m3hungry mark (logo and name):
  TikTok does not allow an app to put its own branding on what it posts. The
  author's credit stays.
  """
  def card(recipe, opts \\ [])

  def card(%{image_url: url}, _opts) when url in [nil, ""], do: {:error, :no_image}

  def card(recipe, opts) do
    macros = RecipeInsight.macros(recipe)
    candidates = RecipeInsight.candidates(recipe)
    {title, headline} = title_and_headline(recipe, candidates)

    {:ok,
     %{
       recipe_id: recipe.id,
       title: title,
       headline: headline,
       photo: recipe.image_url,
       macros: %{
         calories: round(macros.calories),
         protein_g: Float.round(macros.protein_g / 1, 1),
         carbs_g: Float.round(macros.carbs_g / 1, 1),
         fat_g: Float.round(macros.fat_g / 1, 1)
       },
       standout: standout(candidates),
       claims: claims(recipe),
       credit: RecipeCredit.short(recipe),
       servings: recipe.servings,
       ingredients: recipe |> RecipeCaption.ingredient_lines() |> limit_lines(@max_ingredients),
       steps: recipe |> RecipeCaption.step_lines() |> limit_lines(@max_steps),
       brand: Keyword.get(opts, :brand, true)
     }}
  end

  defp title_and_headline(recipe, candidates) do
    insight =
      case Food.latest_recipe_social_graphic(recipe.id) do
        %{headline: headline, insight_type: type} when is_binary(headline) and headline != "" ->
          %{headline: headline, insight_type: type}

        _ ->
          InsightCaptioner.fallback(recipe, candidates)
      end

    case insight do
      %{insight_type: "balanced"} -> {nil, recipe.title}
      %{headline: headline} -> {recipe.title, headline}
    end
  end

  # The macro whose number pulses: protein, when the recipe is high in it.
  defp standout(candidates) do
    if Enum.any?(candidates, &(&1.headline_hint == "High Protein")), do: "protein"
  end

  defp claims(recipe) do
    (recipe.badges || [])
    |> Enum.filter(fn badge ->
      badge["level"] == "high" and is_number(badge["percent_nrv"]) and
        badge["percent_nrv"] <= @max_plausible_percent_nrv
    end)
    |> Enum.sort_by(& &1["percent_nrv"], :desc)
    |> Enum.take(@max_claims)
    |> Enum.map(&short_nutrient_name(&1["nutrient"]))
  end

  defp limit_lines(lines, max),
    do: lines |> Enum.take(max) |> Enum.map(&String.slice(&1, 0, @max_line_length))

  # "Vitamin B2 (Riboflavin)" → "Vitamin B2"
  defp short_nutrient_name(name),
    do: name |> String.replace(~r/\s*\(.*\)\s*$/, "") |> String.trim()

  # ── generate ────────────────────────────────────────────────────────────────

  @doc """
  Queue a video for a recipe. `{:ok, job}`, or `{:error, changeset}`.
  A recipe that already has a video being made is not queued twice.
  """
  def enqueue(recipe_id) do
    %{recipe_id: recipe_id} |> RecipeInsightVideoWorker.new() |> Oban.insert()
  end

  @doc """
  Build the card, have the service render it, store the MP4 and record it.
  The video is rendered twice, one after the other: with the m3hungry mark
  (`video_url`) and without it (`plain_video_url`, what TikTok is sent). Both
  are rendered before either is stored, so a failure leaves nothing behind.
  Returns `{:ok, %Video{}}` or `{:error, reason}`; `{:error, {:rate_limited, s}}`
  means the service is busy and the caller should try again in `s` seconds.
  """
  def generate(recipe_id) do
    recipe = Food.get_recipe_no_caching!(recipe_id)

    with {:ok, card} <- card(recipe),
         {:ok, mp4} <- client().render(card),
         {:ok, plain_mp4} <- client().render(%{card | brand: false}),
         key = "recipe_insight_videos/#{recipe.id}-#{System.system_time(:second)}",
         {:ok, %{url: url}} <- Storage.put(key <> ".mp4", mp4, content_type: "video/mp4"),
         {:ok, %{url: plain_url}} <-
           Storage.put(key <> "-plain.mp4", plain_mp4, content_type: "video/mp4") do
      %Video{}
      |> Video.changeset(%{
        recipe_id: recipe.id,
        video_url: url,
        plain_video_url: plain_url,
        source_image_url: recipe.image_url,
        headline: card.headline
      })
      |> Repo.insert()
    end
  end

  @doc "The newest video made for a recipe, or `nil`."
  def latest_video(recipe_id) do
    Repo.one(from(v in Video, where: v.recipe_id == ^recipe_id, order_by: [desc: v.id], limit: 1))
  end

  @doc """
  The newest video made from the recipe's **current** cover photo, or `nil`. A
  video made from an earlier cover is not offered for posting: it would go out
  with the old photo.
  """
  def current_video(%{id: recipe_id, image_url: cover}) when is_binary(cover) and cover != "" do
    case latest_video(recipe_id) do
      %Video{source_image_url: ^cover} = video -> video
      _ -> nil
    end
  end

  def current_video(_recipe), do: nil

  @doc """
  The ids of the `recipes` that have a current video (`current_video/1`'s rule:
  the newest video, made from the recipe's present cover) — in one query.
  """
  def current_video_ids(recipes) do
    covers =
      for %{id: id, image_url: url} <- recipes,
          is_binary(url) and url != "",
          into: %{},
          do: {id, url}

    if covers == %{} do
      MapSet.new()
    else
      ids = Map.keys(covers)

      from(v in Video,
        where: v.recipe_id in ^ids,
        distinct: v.recipe_id,
        order_by: [asc: v.recipe_id, desc: v.id],
        select: {v.recipe_id, v.source_image_url}
      )
      |> Repo.all()
      |> Enum.filter(fn {id, source} -> covers[id] == source end)
      |> MapSet.new(fn {id, _source} -> id end)
    end
  end

  @doc """
  The ids among `recipe_ids` whose video is being made right now (a queued,
  waiting or running `RecipeInsightVideoWorker` job).
  """
  def making_ids([]), do: MapSet.new()

  def making_ids(recipe_ids) do
    worker = inspect(RecipeInsightVideoWorker)

    from(j in Oban.Job,
      where: j.worker == ^worker,
      where: j.state in ["available", "scheduled", "executing", "retryable"],
      where: fragment("(?->>'recipe_id')::bigint", j.args) in ^recipe_ids,
      select: fragment("(?->>'recipe_id')::bigint", j.args)
    )
    |> Repo.all()
    |> MapSet.new()
  end

  @doc "PubSub topic the result of a recipe's video job is broadcast on."
  def topic(recipe_id), do: "recipe_insight_video:#{recipe_id}"

  # ── helpers ─────────────────────────────────────────────────────────────────

  defp present(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp present(_value), do: nil

  defp valid_url?(value) do
    case URI.new(value) do
      {:ok, %URI{scheme: scheme, host: host}} when scheme in ["http", "https"] ->
        is_binary(host) and host != ""

      _ ->
        false
    end
  end
end
