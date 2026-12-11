defmodule MehungryWeb.HomePageController do
  @moduledoc """
  The single funnel for the site root (`/`) and the bare locale roots
  (`/en`, `/el`).

  Every target is a locale-prefixed, canonical URL, so crawlers and visitors
  never pass through the unprefixed `/welcome` duplicate. These are `302`s on
  purpose: where `/` sends you depends on who you are (anonymous → landing,
  consumer → home feed, nutritionist → practice workspace) and on your
  language, so a permanent redirect would be cached wrongly.
  """
  use MehungryWeb, :controller

  alias MehungryWeb.Locale

  # `/` — language comes from session → profile → Accept-Language → default
  # (already resolved into `conn.assigns.locale` by the SetLocale plug).
  def home(conn, _params) do
    locale = conn.assigns[:locale] || Locale.default()

    conn =
      if is_nil(conn.assigns[:current_user]) and get_session(conn, "locale_selected") != true and
           get_session(conn, "locale_from_browser") != true do
        # First visit, no language chosen yet: the locale above is only a guess
        # (usually from Accept-Language), so let the landing page offer the
        # language chooser even though its URL carries a `/:locale` prefix.
        put_session(conn, "offer_language_choice", true)
      else
        conn
      end

    redirect(conn, to: target(conn, locale))
  end

  # `/en`, `/el` — an explicit language root. Used to 404; now it lands on the
  # same place `/` would, in the language the URL names.
  def locale_root(conn, _params) do
    locale = conn.assigns.root_locale

    Gettext.put_locale(MehungryWeb.Gettext, locale)

    conn
    |> put_session("locale", locale)
    |> redirect(to: target(conn, locale))
  end

  defp target(conn, locale) do
    case conn.assigns[:current_user] do
      nil ->
        "/#{locale}/welcome"

      user ->
        # The product is nutritionist-led: a pro lands in their practice
        # workspace, everyone else on the consumer home feed. This is the single
        # funnel point for every signed-in redirect (password login, OAuth, and
        # bookmarks all resolve `/` here), so `user_return_to` deep links are
        # already honored upstream in UserAuth.log_in_user before we get here.
        if Mehungry.Subscriptions.nutritionist?(user.id) do
          "/nutritionist"
        else
          "/#{locale}/home"
        end
    end
  end
end
