defmodule MehungryWeb.ExtensionConnectController do
  @moduledoc """
  The website half of connecting the **research browser extension**
  (`MehungryWeb.Api.ExtensionAuth`).

  The extension opens `GET /extension/connect?redirect_uri=…&code_challenge=…&state=…`
  in the nutritionist's own browser (`chrome.identity.launchWebAuthFlow`), so
  whoever is logged in here — by password, Google or Facebook — is who gets
  connected; someone not logged in goes through the normal login first. The page
  asks once; agreeing (`POST`, CSRF-protected) sends the browser back to the
  extension with a short-lived code. Nothing is connected by merely opening the
  link.
  """
  use MehungryWeb, :controller

  alias Mehungry.Subscriptions
  alias MehungryWeb.Api.ExtensionAuth

  plug :put_view, MehungryWeb.ExtensionConnectHTML

  def new(conn, params) do
    case request(params) do
      {:ok, request} ->
        render(conn, :new,
          page_title: gettext("Connect the research extension"),
          request: request,
          nutritionist?: Subscriptions.nutritionist?(conn.assigns.current_user.id)
        )

      :error ->
        conn |> put_status(:bad_request) |> render(:invalid, page_title: gettext("Connect"))
    end
  end

  def create(conn, params) do
    user = conn.assigns.current_user

    with {:ok, request} <- request(params),
         true <- Subscriptions.nutritionist?(user.id) do
      code = ExtensionAuth.sign_code(user, request.code_challenge)
      query = URI.encode_query(%{"code" => code, "state" => request.state})
      redirect(conn, external: request.redirect_uri <> "?" <> query)
    else
      _ -> conn |> put_status(:bad_request) |> render(:invalid, page_title: gettext("Connect"))
    end
  end

  # A connect request is only honoured for an extension we know, with a PKCE
  # challenge; anything else is shown the "open it from the extension" page.
  defp request(params) do
    with {:ok, redirect_uri} <- ExtensionAuth.allowed_redirect(params["redirect_uri"]),
         challenge = params["code_challenge"],
         true <- ExtensionAuth.valid_challenge?(challenge),
         state when is_binary(state) and byte_size(state) <= 200 <- params["state"] || "" do
      {:ok, %{redirect_uri: redirect_uri, code_challenge: challenge, state: state}}
    else
      _ -> :error
    end
  end
end
