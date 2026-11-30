defmodule MehungryWeb.ImageUrlsTest do
  use ExUnit.Case, async: true

  alias MehungryWeb.ImageUrls

  @url "https://abc.supabase.co/storage/v1/object/public/media/recipe_images/255.jpg"

  test "rewrites our Supabase public URLs to the resize endpoint" do
    assert ImageUrls.resized(@url, 400) ==
             "https://abc.supabase.co/storage/v1/render/image/public/media/recipe_images/255.jpg" <>
               "?width=400&resize=contain&quality=75"
  end

  test "builds a srcset with one candidate per width" do
    srcset = ImageUrls.srcset(@url, [400, 800])
    assert [a, b] = String.split(srcset, ", ")
    assert a =~ ~r/width=400.* 400w$/
    assert b =~ ~r/width=800.* 800w$/
  end

  test "leaves every other URL alone" do
    for url <- [
          "https://lh3.googleusercontent.com/a/xyz=s96-c",
          "/images/og-default.png",
          @url <> "?token=signed",
          "https://abc.supabase.co/storage/v1/object/sign/private/x.jpg",
          "recipe_images/tmp/x.jpg"
        ] do
      assert ImageUrls.resized(url, 400) == url
      assert ImageUrls.srcset(url, [400]) == nil
    end

    assert ImageUrls.resized(nil, 400) == nil
    assert ImageUrls.srcset(nil, [400]) == nil
  end
end
