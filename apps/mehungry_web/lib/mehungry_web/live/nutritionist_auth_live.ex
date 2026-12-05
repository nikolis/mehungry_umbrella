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
            # The nutritionist's timezone, assigned once for the whole workspace:
            # every stored UTC time is shown on this wall clock
            # (`MehungryWeb.LocalTime`).
            |> assign_new(:tz, fn ->
              Mehungry.Time.tz(Mehungry.Professionals.get_professional_profile(user.id))
            end)
            # The current path, for the sidebar's active entry and the phone
            # top bar's title (`MehungryWeb.NutritionistNav`).
            |> assign(:nav_path, nil)
            |> attach_hook(:nav_path, :handle_params, fn _params, url, socket ->
              {:cont, assign(socket, :nav_path, URI.parse(url).path)}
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

  defp not_pro_message(user_id) do
    if Mehungry.Professionals.get_professional_profile(user_id) do
      gettext(
        "Your Pro subscription has ended. Your public profile is hidden and clients can't book you until you renew — your clients and records are kept."
      )
    else
      gettext("The nutritionist workspace is part of Pro. Start Pro to open it.")
    end
  end

  def on_mount(_, _params, %{}, socket) do
    {:halt, redirect(socket, to: "/users/log_in")}
  end
end
