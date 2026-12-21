defmodule MehungryWeb.NutritionistDocumentController do
  @moduledoc """
  Opens a document on a client file (outside review D-1): signs a 10-minute
  link to the private object and redirects to it. The link is signed only
  here, when "Open" is clicked — never while a page renders.

  The document is looked up together with its owner
  (`Professionals.client_attachment_url/2`), so another nutritionist's
  document is answered exactly like a missing one. Like the workspace, it
  needs the nutritionist subscription. Each opening is written to the file's
  access log (once per hour).
  """
  use MehungryWeb, :controller

  alias Mehungry.{Professionals, Subscriptions}

  def show(conn, %{"id" => id}) do
    with_pro(conn, fn user ->
      result =
        case Integer.parse(id) do
          {id, ""} -> Professionals.client_attachment_url(user.id, id)
          _ -> {:error, :not_found}
        end

      case result do
        {:ok, url} ->
          conn
          |> put_resp_header("cache-control", "private, no-store")
          |> redirect(external: url)

        {:error, :not_found} ->
          back(conn, gettext("Document not found."))

        {:error, _reason} ->
          back(conn, gettext("Could not open the document. Try again."))
      end
    end)
  end

  defp back(conn, message) do
    conn
    |> put_flash(:error, message)
    |> redirect(to: "/nutritionist/clients")
  end

  defp with_pro(conn, fun) do
    user = conn.assigns.current_user

    if Subscriptions.nutritionist?(user.id) do
      fun.(user)
    else
      conn
      |> put_flash(
        :error,
        gettext("The nutritionist workspace is part of Pro. Start Pro to open it.")
      )
      |> redirect(to: "/upgrade?plan=pro")
    end
  end
end
