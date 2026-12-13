defmodule MehungryWeb.NutritionistAuthLive do
  import Phoenix.LiveView

  use MehungryWeb, :live_view

  alias Mehungry.Accounts
  alias Mehungry.Subscriptions

  def on_mount(_, _params, %{"user_token" => user_token}, socket) do
    socket =
      assign_new(socket, :current_user, fn ->
        Accounts.get_user_by_session_token(user_token)
      end)

    case socket.assigns.current_user do
      nil ->
        {:halt, redirect(socket, to: "/users/log_in")}

      user ->
        if Subscriptions.nutritionist?(user.id) do
          socket =
            assign_new(socket, :current_language, fn ->
              Accounts.get_user_language(user.id)
            end)
            # The professional profile, read once for the workspace (Today's
            # setup steps read it too), and their timezone: every stored UTC
            # time is shown on this wall clock (`MehungryWeb.LocalTime`).
            |> assign_new(:professional_profile, fn ->
              Mehungry.Professionals.get_professional_profile(user.id)
            end)
            |> then(fn s ->
              assign_new(s, :tz, fn -> Mehungry.Time.tz(s.assigns.professional_profile) end)
            end)
            # The sidebar / tab-bar counts, read once per page (and again on a
            # patch to another path) rather than by each of the two nav
            # components as it renders. Not live otherwise (worklist debt C5).
            |> assign(:nav_badges, nav_badges(user.id))
            # The current path, for the sidebar's active entry and the phone
            # top bar's title (`MehungryWeb.NutritionistNav`).
            |> assign(:nav_path, nil)
            |> attach_hook(:nav_path, :handle_params, fn _params, url, socket ->
              path = URI.parse(url).path

              # A patch to another path (a dialog, a tab) re-counts the badges,
              # as the nav components did when they counted on render; the
              # first path after mount keeps the count just read.
              socket =
                case socket.assigns.nav_path do
                  prev when prev in [nil, path] -> socket
                  _ -> assign(socket, :nav_badges, nav_badges(user.id))
                end

              {:cont, assign(socket, :nav_path, path)}
            end)

          {:cont, socket}
        else
          # Straight to the Pro plan rather than the consumer home: someone
          # whose subscription lapsed is told what that means for their
          # practice (P1-08); everyone else that the workspace is Pro.
          {:halt,
           socket
           |> Phoenix.LiveView.put_flash(:error, not_pro_message(user.id))
           |> redirect(to: "/upgrade?plan=pro")}
        end
    end
  end

  def on_mount(_, _params, %{}, socket) do
    {:halt, redirect(socket, to: "/users/log_in")}
  end

  defp nav_badges(user_id) do
    %{
      unread: Mehungry.Professionals.count_unread_messages_for(user_id),
      pending: Mehungry.Professionals.count_pending_requests(user_id)
    }
  end

  defp not_pro_message(user_id) do
    if Mehungry.Professionals.get_professional_profile(user_id) do
      gettext(
        "Your Pro subscription has ended. Your public profile is hidden and clients can't book you until you renew — your clients and records are kept."
      )
    else
      gettext("The nutritionist workspace is part of Pro. Start Pro to open it.")
    end
  end
end
