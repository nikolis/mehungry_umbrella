defmodule MehungryWeb.NutritionistWaitlistController do
  use MehungryWeb, :controller

  alias Mehungry.NutritionistWaitlist

  @doc """
  One-click removal from the nutritionist waitlist (the link in the
  confirmation email). A plain controller, not a LiveView, so it runs exactly
  once and works without JavaScript — mirrors `TrialController.unsubscribe/2`.
  """
  def remove(conn, %{"token" => token}) do
    case NutritionistWaitlist.remove_by_token(token) do
      nil ->
        conn
        |> put_flash(:error, gettext("This link is invalid or your request was already removed."))
        |> redirect(to: "/nutritionists")

      _email ->
        conn
        |> put_flash(:info, gettext("Your request and its details have been deleted."))
        |> redirect(to: "/nutritionists")
    end
  end
end
