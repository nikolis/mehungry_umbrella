defmodule MehungryWeb.Api.ExtensionAuth do
  @moduledoc """
  Sign-in for the **research browser extension** (`extension/`, see
  `docs/features/professionals/research_extension.md`).

  The extension never sees a password. It opens the website's connect page
  (`MehungryWeb.ExtensionConnectController`) with a PKCE challenge; the
  logged-in nutritionist agrees there and the browser is sent back to the
  extension with a short-lived **code** (`sign_code/2`). The extension swaps the
  code plus its PKCE verifier (`exchange/2`) for a bearer token of its own
  context (`Accounts.generate_extension_token/1`), which opens
  `/api/v1/extension/*` and nothing else.
  """

  alias Mehungry.Accounts

  @code_salt "browser extension connect"
  @code_max_age 120

  # ── Bearer token ────────────────────────────────────────────────────────────

  @doc "Mints the extension's bearer token for `user`."
  def mint(user) do
    user |> Accounts.generate_extension_token() |> Base.url_encode64(padding: false)
  end

  @doc "Verifies an extension bearer token: `{:ok, user}` or `:error`."
  def verify(bearer) when is_binary(bearer) do
    with {:ok, raw} <- Base.url_decode64(bearer, padding: false),
         %Accounts.User{} = user <- Accounts.get_user_by_extension_token(raw) do
      {:ok, user}
    else
      _ -> :error
    end
  end

  def verify(_), do: :error

  @doc "Revokes an extension bearer token. Always `:ok`."
  def revoke(bearer) when is_binary(bearer) do
    case Base.url_decode64(bearer, padding: false) do
      {:ok, raw} -> Accounts.delete_extension_token(raw)
      :error -> :ok
    end
  end

  def revoke(_), do: :ok

  # ── Connect: where the browser may be sent back to ──────────────────────────

  @doc """
  The redirect address of a connect request, when it is one of ours:
  `https://<extension id>.chromiumapp.org/…` (the address Chrome gives an
  extension for `chrome.identity.launchWebAuthFlow`) with the id listed in
  `config :mehungry_web, :browser_extension_ids`. `{:ok, uri} | :error`.
  """
  def allowed_redirect(redirect_uri) when is_binary(redirect_uri) do
    with %URI{scheme: "https", host: host, userinfo: nil, query: nil, fragment: nil} <-
           URI.parse(redirect_uri),
         [_, id] <- Regex.run(~r/^([a-p]{32})\.chromiumapp\.org$/, host || ""),
         true <- id in extension_ids() do
      {:ok, redirect_uri}
    else
      _ -> :error
    end
  end

  def allowed_redirect(_), do: :error

  defp extension_ids, do: Application.get_env(:mehungry_web, :browser_extension_ids, [])

  @doc "A PKCE S256 challenge: 43 base64url characters."
  def valid_challenge?(challenge) when is_binary(challenge),
    do: Regex.match?(~r/^[A-Za-z0-9_-]{43}$/, challenge)

  def valid_challenge?(_), do: false

  # ── Connect: the one-time code ──────────────────────────────────────────────

  @doc "The code the browser carries back to the extension (valid #{@code_max_age} s)."
  def sign_code(user, challenge) do
    Phoenix.Token.sign(MehungryWeb.Endpoint, @code_salt, %{"u" => user.id, "c" => challenge})
  end

  @doc """
  Swap a code and its PKCE verifier for a bearer token.
  `{:ok, token, user} | {:error, :unauthorized}`.
  """
  def exchange(code, verifier) when is_binary(code) and is_binary(verifier) do
    with {:ok, %{"u" => user_id, "c" => challenge}} <-
           Phoenix.Token.verify(MehungryWeb.Endpoint, @code_salt, code, max_age: @code_max_age),
         true <- Plug.Crypto.secure_compare(challenge_for(verifier), challenge),
         %Accounts.User{} = user <- Accounts.get_user(user_id) do
      {:ok, mint(user), user}
    else
      _ -> {:error, :unauthorized}
    end
  end

  def exchange(_code, _verifier), do: {:error, :unauthorized}

  @doc false
  def challenge_for(verifier),
    do: Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false)
end

defmodule MehungryWeb.Api.ExtensionAuthPlug do
  @moduledoc """
  Requires a valid research-browser-extension bearer token. On success assigns
  `:current_user`; otherwise halts with `401`. A mobile/web session token is
  **not** accepted here, and an extension token is not accepted by
  `MehungryWeb.Api.AuthPlug`.
  """
  import Plug.Conn

  alias MehungryWeb.Api.{AuthPlug, ExtensionAuth}

  def init(opts), do: opts

  def call(conn, _opts) do
    case ExtensionAuth.verify(AuthPlug.bearer_token(conn)) do
      {:ok, user} ->
        assign(conn, :current_user, user)

      :error ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(401, Jason.encode!(%{errors: %{detail: "unauthorized"}}))
        |> halt()
    end
  end
end
