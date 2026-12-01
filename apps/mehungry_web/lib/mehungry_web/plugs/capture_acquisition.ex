defmodule MehungryWeb.Plugs.CaptureAcquisition do
  @moduledoc """
  Remembers the first campaign-tagged landing in the session so sign-up can
  record which ad/campaign brought the user in (`Mehungry.Accounts.Acquisition`).

  Only GET requests that carry a UTM parameter or an ad click id
  (`gclid`/`gbraid`/`wbraid`/`fbclid`) are captured, and only once per session
  (first touch wins — later tagged visits don't overwrite it). Untagged visits
  store nothing. Values are length-capped so a crafted URL can't bloat the
  session cookie.

  `UserAuth.log_in_user/3` renews (clears) the session, so the OAuth callback
  must read `get/1` *before* logging the user in.
  """

  import Plug.Conn

  @session_key "acquisition"
  @tracked ~w(utm_source utm_medium utm_campaign utm_term utm_content gclid gbraid wbraid fbclid)
  @max_len 150

  def init(opts), do: opts

  def call(%Plug.Conn{method: "GET"} = conn, _opts) do
    conn = fetch_query_params(conn)
    tagged = tagged_params(conn.query_params)

    if map_size(tagged) > 0 and is_nil(get_session(conn, @session_key)) do
      data =
        tagged
        |> infer_source()
        |> Map.put("landing_path", truncate(conn.request_path))
        |> Map.put("referrer_host", referrer_host(conn))
        |> Map.put(
          "first_seen_at",
          DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
        )
        |> Map.reject(fn {_k, v} -> is_nil(v) end)

      put_session(conn, @session_key, data)
    else
      conn
    end
  end

  def call(conn, _opts), do: conn

  @doc "The stashed acquisition map for this session, or nil."
  def get(conn), do: get_session(conn, @session_key)

  @doc """
  Writes the stashed acquisition (if any) for a freshly created `user`. Ad click
  ids are kept only when the visitor accepted cookies. Returns `conn`
  unchanged; must run before `UserAuth.log_in_user/3` (which clears the
  session). Never blocks sign-up.
  """
  def record_signup(conn, user, method) do
    Mehungry.Accounts.record_signup_acquisition(user, method, get(conn),
      consent: conn.assigns[:cookie_consent] == :accepted
    )

    conn
  end

  defp tagged_params(params) do
    Enum.reduce(@tracked, %{}, fn key, acc ->
      case params[key] do
        value when is_binary(value) ->
          case String.trim(value) do
            "" -> acc
            trimmed -> Map.put(acc, key, truncate(trimmed))
          end

        _ ->
          acc
      end
    end)
  end

  # Google Ads auto-tagging adds only a click id, no UTM labels — infer the
  # source so the click still counts as Google Ads even when the click id itself
  # is later dropped for lack of cookie consent. fbclid is added to *every*
  # Facebook/Instagram outbound link (organic too), so it sets only the source.
  defp infer_source(%{"utm_source" => _} = tagged), do: tagged

  defp infer_source(tagged) do
    cond do
      Enum.any?(~w(gclid gbraid wbraid), &Map.has_key?(tagged, &1)) ->
        Map.merge(tagged, %{"utm_source" => "google", "utm_medium" => "cpc"})

      Map.has_key?(tagged, "fbclid") ->
        Map.put(tagged, "utm_source", "facebook")

      true ->
        tagged
    end
  end

  defp referrer_host(conn) do
    with [ref | _] <- get_req_header(conn, "referer"),
         %URI{host: host} when is_binary(host) <- URI.parse(ref),
         false <- host == conn.host do
      truncate(host)
    else
      _ -> nil
    end
  end

  defp truncate(value), do: String.slice(value, 0, @max_len)
end
