defmodule Mehungry.Social.PostPreview do
  @moduledoc """
  What a recipe post will look like on a network, before it is sent.

  One struct for every network, so one preview UI serves them all:

      %PostPreview{
        platform: "pinterest",
        image_url: "https://…/cover.jpg",
        title: "Greek Salad",          # networks with a separate title only
        text: "A fresh summer salad…", # caption / description, already cut to the limit
        link: "https://www.m3hungry.com/en/browse/42?utm_source=pinterest…", # networks with a separate link only
        length: 412,                   # characters in `text`
        limit: 800                     # the network's limit, nil when it has none
      }

  **The rule:** every field comes from the function that builds the real post
  (`Facebook.caption/1`, `Instagram.Caption.build/1`, `Pinterest.pin_content/1`).
  Never rebuild the text here — a preview that can differ from the post is worse
  than none. A new network adds one `build/2` clause over its own builder.

  ## Edited text

  The author may rewrite `text` before posting. `final_text/3` is the one rule
  for what an edited text becomes on the way out — trimmed, with the source
  credit of an imported recipe put back if it was removed
  (`RecipeCredit.required_text/1`), and cut to the network's limit.
  `Mehungry.Social.share_recipe/4` applies it to `opts[:text]`, and `put_text/3`
  applies it to a preview, so the dialog shows what an edit will really send.

  Pure: no database, no HTTP, no ownership check (it performs nothing). Pass the
  recipe as it will be posted — same preloads, and `image_url` already set to the
  chosen image (`Mehungry.Food.recipe_with_share_image/2`).
  """

  alias Mehungry.Social.{Facebook, Instagram, Pinterest, RecipeCredit, TikTok}

  defstruct [:platform, :image_url, :title, :text, :link, :length, :limit]

  @type t :: %__MODULE__{
          platform: String.t(),
          image_url: String.t() | nil,
          title: String.t() | nil,
          text: String.t(),
          link: String.t() | nil,
          length: non_neg_integer(),
          limit: pos_integer() | nil
        }

  @doc "Builds the preview of `recipe` on `platform` (`\"facebook\"`, `\"instagram\"`, `\"pinterest\"`, `\"tiktok\"`)."
  @spec build(struct(), String.t() | atom()) :: t()
  def build(recipe, platform) when is_atom(platform), do: build(recipe, Atom.to_string(platform))

  def build(recipe, "facebook") do
    new(recipe, "facebook", text: Facebook.caption(recipe))
  end

  def build(recipe, "instagram") do
    new(recipe, "instagram",
      text: Instagram.Caption.build(recipe),
      limit: limit("instagram")
    )
  end

  def build(recipe, "pinterest") do
    pin = Pinterest.pin_content(recipe)

    new(recipe, "pinterest",
      title: pin.title,
      text: pin.description,
      link: pin.link,
      limit: limit("pinterest")
    )
  end

  # TikTok takes the video only; `image_url` is the cover, shown until it plays.
  def build(recipe, "tiktok") do
    new(recipe, "tiktok", text: TikTok.caption(recipe), limit: limit("tiktok"))
  end

  @doc "The network's limit on the post text in characters, or nil when it has none."
  def limit("instagram"), do: Instagram.Caption.max_length()
  def limit("pinterest"), do: Pinterest.description_max()
  def limit("tiktok"), do: TikTok.caption_max()
  def limit(_platform), do: nil

  @doc """
  What an author's edited `text` is sent as on `platform`, or nil when there is
  no edit (nil or blank — the generated text is used).
  """
  @spec final_text(struct(), String.t() | atom(), String.t() | nil) :: String.t() | nil
  def final_text(recipe, platform, text) when is_binary(text) do
    case String.trim(text) do
      "" ->
        nil

      trimmed ->
        trimmed |> keep_credit(RecipeCredit.required_text(recipe), limit(to_string(platform)))
    end
  end

  def final_text(_recipe, _platform, _text), do: nil

  @doc """
  The preview with the author's edited `text` as it will be sent
  (`final_text/3`); unchanged when there is no edit.
  """
  @spec put_text(t(), struct(), String.t() | nil) :: t()
  def put_text(%__MODULE__{} = preview, recipe, text) do
    case final_text(recipe, preview.platform, text) do
      nil -> preview
      final -> %{preview | text: final, length: String.length(final)}
    end
  end

  # The credit is appended when any of its lines is missing; the body gives way
  # to it when the two do not fit the limit together.
  defp keep_credit(text, nil, limit), do: cut(text, limit)

  defp keep_credit(text, credit, limit) do
    if credit |> String.split("\n") |> Enum.all?(&String.contains?(text, &1)) do
      cut(text, limit)
    else
      suffix = "\n\n" <> credit

      case limit do
        nil -> text <> suffix
        limit -> cut(text, max(limit - String.length(suffix), 0)) <> suffix
      end
    end
  end

  defp cut(text, nil), do: text

  defp cut(text, limit) do
    if String.length(text) <= limit,
      do: text,
      else: text |> String.slice(0, max(limit - 1, 0)) |> String.trim_trailing() |> Kernel.<>("…")
  end

  defp new(recipe, platform, fields) do
    text = Keyword.fetch!(fields, :text)

    struct!(
      __MODULE__,
      [platform: platform, image_url: recipe.image_url, length: String.length(text)] ++ fields
    )
  end
end
