defmodule MehungryWeb.Currency do
  @moduledoc """
  Which currency a visitor is shown subscription prices in (and charged in).

  Resolution, first hit wins: an explicit `?currency=gbp|eur` query param (so an
  ad URL or the on-page €/£ switch can force it) → the session → an
  `Accept-Language` header naming the United Kingdom (`en-GB`) → euros. Ireland
  is in the euro area, so `en-IE` stays in euros. Only currencies enabled in
  `Mehungry.Subscriptions.Pricing.currencies/0` are ever returned.

  Used as a plug in the `:browser` pipeline: it assigns `:currency` and writes it
  to the session, where LiveViews read it on mount (`from_session/1`).
  """
  import Plug.Conn
  import Phoenix.Component, only: [sigil_H: 2]

  alias Mehungry.Subscriptions.Pricing

  @session_key "currency"

  def init(opts), do: opts

  def call(conn, _opts) do
    currency = detect(conn)

    conn
    |> Plug.Conn.assign(:currency, currency)
    |> put_session(@session_key, currency)
  end

  @doc "Resolve the currency for this request (see the moduledoc for the order)."
  def detect(%Plug.Conn{} = conn) do
    conn = fetch_query_params(conn)

    from_param = known(conn.query_params["currency"])
    from_session = known(get_session(conn, @session_key))
    from_header = if uk_browser?(conn), do: known("gbp")

    case {from_param, from_session, from_header} do
      {nil, nil, nil} -> Pricing.default_currency()
      {nil, nil, from_header} -> from_header
      {nil, from_session, _} -> from_session
      {from_param, _, _} -> from_param
    end
  end

  @doc "The currency a LiveView should use, from its mount `session` map."
  def from_session(session) when is_map(session),
    do: known(session[@session_key]) || Pricing.default_currency()

  def from_session(_), do: Pricing.default_currency()

  @doc "Currencies to offer in the on-page switch (empty when only one is enabled)."
  def choices do
    case Pricing.currencies() do
      [_only] -> []
      many -> Enum.map(many, &{&1, Pricing.symbol(&1)})
    end
  end

  @doc """
  The €/£ switch shown next to subscription prices. Plain links (a full page
  load), so the choice goes through the plug and into the session. Renders
  nothing while only one currency is enabled.

  Assigns: `current` (the active code), optional `query` (other query params to
  keep, e.g. `%{"plan" => "pro"}`) and `anchor` (e.g. `"pricing"`).
  """
  def switch(assigns) do
    assigns =
      assigns
      |> Map.put_new(:query, %{})
      |> Map.put_new(:anchor, nil)
      |> Map.put(:choices, choices())

    ~H"""
    <p :if={@choices != []} class="text-xs text-parchment-dim" data-role="currency-switch">
      <%= for {{code, symbol}, index} <- Enum.with_index(@choices) do %>
        <span :if={index > 0} aria-hidden="true"> · </span>
        <%= if code == @current do %>
          <span class="font-semibold text-parchment" aria-current="true">
            {symbol} {String.upcase(code)}
          </span>
        <% else %>
          <a
            href={switch_href(code, @query, @anchor)}
            rel="nofollow"
            class="underline hover:text-parchment"
          >
            {symbol} {String.upcase(code)}
          </a>
        <% end %>
      <% end %>
    </p>
    """
  end

  defp switch_href(code, query, anchor) do
    href = "?" <> URI.encode_query(Map.put(query, "currency", code))
    if anchor, do: href <> "#" <> anchor, else: href
  end

  # An enabled currency code, or nil.
  defp known(code) when is_binary(code) do
    code = String.downcase(code)
    if code in Pricing.currencies(), do: code
  end

  defp known(_), do: nil

  # The browser's first-choice language is a United Kingdom locale.
  defp uk_browser?(conn) do
    case get_req_header(conn, "accept-language") do
      [header | _] ->
        header
        |> String.split(",")
        |> List.first()
        |> String.split(";")
        |> List.first()
        |> String.trim()
        |> String.downcase() == "en-gb"

      _ ->
        false
    end
  end
end
