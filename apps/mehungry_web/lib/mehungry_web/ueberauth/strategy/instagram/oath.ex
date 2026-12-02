defmodule Ueberauth.Strategy.Instagram.OAuth do
  @moduledoc """
  OAuth2 for Instagram.

  Add `client_id` and `client_secret` to your configuration:

  config :ueberauth, Ueberauth.Strategy.Instagram.OAuth,
    client_id: System.get_env("INSTAGRAM_APP_ID"),
    client_secret: System.get_env("INSTAGRAM_APP_SECRET")
  """
  use OAuth2.Strategy

  @defaults [
    strategy: __MODULE__,
    site: "https://graph.instagram.com",
    authorize_url: "https://www.instagram.com/oauth/authorize",
    token_url: "https://api.instagram.com/oauth/access_token"
  ]

  @doc """
  Construct a client for requests to Instagram.

  This will be setup automatically for you in `Ueberauth.Strategy.Instagram`.
  These options are only useful for usage outside the normal callback phase
  of Ueberauth.
  """
  def client(opts \\ []) do
    config = Application.get_env(:ueberauth, Ueberauth.Strategy.Instagram.OAuth)

    opts =
      @defaults
      |> Keyword.merge(config)
      |> Keyword.merge(opts)

    # Without a JSON serializer OAuth2 leaves the token response as a raw
    # string and stores the whole body as the "access token".
    opts
    |> OAuth2.Client.new()
    |> OAuth2.Client.put_serializer("application/json", Jason)
  end

  @doc """
  Provides the authorize url for the request phase of Ueberauth.
  No need to call this usually.
  """
  def authorize_url!(params \\ [], opts \\ []) do
    opts
    |> client
    |> OAuth2.Client.authorize_url!(params)
  end

  @doc """
  Exchanges the authorization code for a short-lived token.

  Returns `{:ok, %OAuth2.AccessToken{}}` (normalized, see `normalize_token/1`)
  or `{:error, {type, message}}` — never raises on an Instagram error response.
  """
  def get_token(params, opts) do
    case opts |> client() |> OAuth2.Client.get_token(params) do
      {:ok, %{token: token}} ->
        {:ok, normalize_token(token)}

      {:error, %OAuth2.Response{body: body, status_code: status}} ->
        {:error, error_from_body(body, status)}

      {:error, %OAuth2.Error{reason: reason}} ->
        {:error, {"transport_error", inspect(reason)}}
    end
  end

  @doc """
  Normalizes the token Instagram returned into a flat shape: `access_token` on
  the struct, everything else (`user_id`, `permissions`, error fields) in
  `other_params`.

  Instagram's documented response wraps the fields in a `data` list
  (`{"data": [{"access_token": …, "user_id": …}]}`) while the live endpoint has
  also been seen answering flat, and a body that reached us undecoded is a JSON
  string — all three are accepted.
  """
  def normalize_token(%OAuth2.AccessToken{} = token) do
    payload =
      token
      |> raw_payload()
      |> unwrap_data()

    {access_token, other} = Map.pop(payload, "access_token")
    %OAuth2.AccessToken{token | access_token: access_token, other_params: other}
  end

  defp raw_payload(%OAuth2.AccessToken{access_token: "{" <> _ = json} = token) do
    case Jason.decode(json) do
      {:ok, %{} = decoded} -> decoded
      _ -> flat_payload(token)
    end
  end

  defp raw_payload(token), do: flat_payload(token)

  defp flat_payload(%OAuth2.AccessToken{access_token: nil, other_params: other}), do: other

  defp flat_payload(%OAuth2.AccessToken{access_token: access_token, other_params: other}),
    do: Map.put(other, "access_token", access_token)

  defp unwrap_data(%{"data" => [%{} = inner | _]}), do: inner
  defp unwrap_data(payload), do: payload

  defp error_from_body(%{} = body, status) do
    type = body["error_type"] || get_in(body, ["error", "type"]) || "http_#{status}"

    message =
      body["error_message"] || get_in(body, ["error", "message"]) || inspect(body)

    {to_string(type), to_string(message)}
  end

  defp error_from_body(body, status), do: {"http_#{status}", inspect(body)}

  # Strategy Callbacks

  def authorize_url(client, params) do
    OAuth2.Strategy.AuthCode.authorize_url(client, params)
  end

  def get_token(client, params, headers) do
    params =
      params
      |> Keyword.put(:client_secret, client.client_secret)

    client
    |> put_header("Accept", "application/json")
    |> OAuth2.Strategy.AuthCode.get_token(params, headers)
  end
end
