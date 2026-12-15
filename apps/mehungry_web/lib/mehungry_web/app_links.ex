defmodule MehungryWeb.AppLinks do
  @moduledoc """
  Web-side "get the app" links: `Mehungry.AppLinks` with the source fixed to
  `"web"` and the language taken from the current Gettext locale.
  """

  @doc """
  The Google Play listing URL for one `placement` (e.g. `"landing"`,
  `"mobile_strip"`), in the current Gettext locale unless `locale` is given.
  """
  def android_url(placement, locale \\ nil) when is_binary(placement) do
    Mehungry.AppLinks.android_url(
      "web",
      placement,
      locale || Gettext.get_locale(MehungryWeb.Gettext)
    )
  end

  @doc "The App Store listing URL for one `placement`, as `android_url/2`."
  def ios_url(placement, locale \\ nil) when is_binary(placement) do
    Mehungry.AppLinks.ios_url(
      "web",
      placement,
      locale || Gettext.get_locale(MehungryWeb.Gettext)
    )
  end
end
