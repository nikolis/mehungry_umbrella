defmodule Mehungry.Social.TikTok.PostSettings do
  @moduledoc """
  What a person chooses for one TikTok post, and the rules TikTok sets for it.

  TikTok requires that the person picks these themselves, every time, with
  nothing chosen for them (its "Content Sharing Guidelines"):

    * who can see the post — one of the levels the account allows
      (`privacy_level_options` of `Mehungry.Social.TikTok.creator_info/1`);
    * whether to allow comments, duets and stitches — each off unless turned on,
      and not available where the account has it switched off;
    * whether the post is commercial: promoting the person's own brand
      (`your_brand`), someone else's (`branded_content`), or both. Branded
      content cannot be posted as "Only me".

  `validate/2` checks what came from the screen against what the account allows
  and returns the settings in the form kept on the queued attempt
  (`social_video_post_attempts.options`); `post_info/2` turns that into TikTok's
  request. Pure: no database, no HTTP.
  """

  @labels %{
    "PUBLIC_TO_EVERYONE" => "Everyone",
    "MUTUAL_FOLLOW_FRIENDS" => "Friends",
    "FOLLOWER_OF_CREATOR" => "Followers",
    "SELF_ONLY" => "Only me"
  }

  # A creator whose TikTok limit is below this cannot post the insight video
  # (it is never much shorter: the plain take is 6 s without recipe scenes,
  # usually 15–30 s with them).
  @video_seconds 9

  @doc "A privacy level in words: `\"SELF_ONLY\"` → `\"Only me\"`."
  def privacy_label(level), do: Map.get(@labels, level, level)

  @doc """
  Checks the person's choices (`input`, string or atom keys: `privacy_level`,
  `allow_comment`, `allow_duet`, `allow_stitch`, `disclose`, `your_brand`,
  `branded_content`) against the account's `creator_info`.

  `{:ok, settings}` — string keys, ready to store — or `{:error, reason}`:
  `:no_privacy_level` (none chosen), `:invalid_privacy_level` (not one the
  account allows), `:disclosure_incomplete` (commercial content switched on
  with neither kind ticked), `:branded_content_private` (branded content as
  "Only me"), `:video_too_long` (the account may not post a video this long).

  An interaction the account has switched off is stored as not allowed,
  whatever was sent.
  """
  def validate(input, creator_info) do
    input = input || %{}
    disclose? = flag(input, :disclose)

    choices = %{
      level: input |> value(:privacy_level) |> to_string() |> String.trim(),
      disclose?: disclose?,
      your_brand?: disclose? and flag(input, :your_brand),
      branded?: disclose? and flag(input, :branded_content)
    }

    case refusal(choices, creator_info) do
      nil -> {:ok, settings(choices, input, creator_info)}
      reason -> {:error, reason}
    end
  end

  defp refusal(choices, creator_info) do
    cond do
      choices.level == "" ->
        :no_privacy_level

      choices.level not in (creator_info["privacy_level_options"] || []) ->
        :invalid_privacy_level

      choices.disclose? and not (choices.your_brand? or choices.branded?) ->
        :disclosure_incomplete

      choices.branded? and choices.level == "SELF_ONLY" ->
        :branded_content_private

      too_long?(creator_info["max_video_post_duration_sec"]) ->
        :video_too_long

      true ->
        nil
    end
  end

  defp settings(choices, input, creator_info) do
    allowed? = fn key, disabled -> flag(input, key) and creator_info[disabled] != true end

    %{
      "privacy_level" => choices.level,
      "allow_comment" => allowed?.(:allow_comment, "comment_disabled"),
      "allow_duet" => allowed?.(:allow_duet, "duet_disabled"),
      "allow_stitch" => allowed?.(:allow_stitch, "stitch_disabled"),
      "your_brand" => choices.your_brand?,
      "branded_content" => choices.branded?
    }
  end

  @doc "TikTok's `post_info` for stored `settings` and the post's `text`."
  def post_info(settings, text) do
    settings = settings || %{}

    %{
      title: text || "",
      privacy_level: settings["privacy_level"],
      disable_comment: settings["allow_comment"] != true,
      disable_duet: settings["allow_duet"] != true,
      disable_stitch: settings["allow_stitch"] != true,
      brand_organic_toggle: settings["your_brand"] == true,
      brand_content_toggle: settings["branded_content"] == true,
      video_cover_timestamp_ms: Mehungry.InsightVideo.cover_ms()
    }
  end

  defp too_long?(max) when is_integer(max), do: max < @video_seconds
  defp too_long?(_max), do: false

  defp flag(input, key), do: value(input, key) in [true, "true", "on", "1"]

  defp value(input, key), do: Map.get(input, key) || Map.get(input, Atom.to_string(key))
end
