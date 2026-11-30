defmodule MehungryWeb.ImageUrls do
  @moduledoc """
  Resized image URLs for `<img src>` / `srcset`, served by Supabase Storage's
  image-transformation endpoint.

  Uploaded photos are stored at full size (phone originals up to ~3000px,
  200 KB–3 MB) and used to be sent to every card as-is, which made the Largest
  Contentful Paint on `/home` and recipe pages 12–17 s on a slow phone. Supabase
  can resize on the fly: `…/storage/v1/object/public/<bucket>/<key>` becomes
  `…/storage/v1/render/image/public/<bucket>/<key>?width=W&resize=contain`,
  which keeps the aspect ratio, never upscales, and returns WebP to browsers
  that accept it (a 1536px JPEG → 13 KB at 400px instead of 230 KB).

  Only our own Supabase public URLs are rewritten. Anything else — remote
  origins, OAuth avatars, `/images/*` statics, signed URLs, URLs that already
  carry a query — is returned unchanged, so callers can pass any `image_url`.

  Note that Supabase bills transformations per distinct origin image per month
  (beyond the plan's included quota), not per request; the rendered variants
  are CDN-cached.

  Can be switched off with `config :mehungry_web, :image_transforms, false`.
  """

  @object_segment "/storage/v1/object/public/"
  @render_segment "/storage/v1/render/image/public/"
  @quality 75

  @doc """
  A URL for `url` resized to `width` CSS pixels wide (aspect ratio kept), or
  `url` unchanged when it isn't one of our transformable storage URLs.
  """
  def resized(url, width) when is_binary(url) and is_integer(width) and width > 0 do
    if transformable?(url) do
      String.replace(url, @object_segment, @render_segment, global: false) <>
        "?width=#{width}&resize=contain&quality=#{@quality}"
    else
      url
    end
  end

  def resized(url, _width), do: url

  @doc """
  A `srcset` string offering `url` at each of `widths`, or `nil` (so HEEx omits
  the attribute) when the URL can't be resized.
  """
  def srcset(url, widths) when is_binary(url) and is_list(widths) do
    if transformable?(url) do
      Enum.map_join(widths, ", ", fn w -> "#{resized(url, w)} #{w}w" end)
    end
  end

  def srcset(_url, _widths), do: nil

  @doc "Whether `url` is a Supabase public object URL we can resize."
  def transformable?(url) when is_binary(url) do
    Application.get_env(:mehungry_web, :image_transforms, true) and
      String.starts_with?(url, "https://") and
      String.contains?(url, ".supabase.co" <> @object_segment) and
      not String.contains?(url, "?")
  end

  def transformable?(_), do: false
end
