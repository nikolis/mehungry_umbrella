defmodule MehungryWeb.NutritionistRedirectController do
  @moduledoc """
  Permanent redirects for retired nutritionist workspace URLs.

  `/nutritionist/conditions[/:id[/food/:species_id]]` showed condition pages
  that no menu linked to; Research covers the same conditions (worklist P2-02).
  """
  use MehungryWeb, :controller

  def conditions(conn, %{"id" => id}) do
    case Integer.parse(id) do
      {id, ""} -> moved(conn, "/nutritionist/research/#{id}")
      _ -> moved(conn, "/nutritionist/research")
    end
  end

  def conditions(conn, _params), do: moved(conn, "/nutritionist/research")

  defp moved(conn, to), do: conn |> put_status(:moved_permanently) |> redirect(to: to)
end
