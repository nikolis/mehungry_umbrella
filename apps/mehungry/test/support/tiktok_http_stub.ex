defmodule Mehungry.Social.TikTokHttpStub do
  @moduledoc """
  Test stand-in for the TikTok HTTP client (wired via the `:tiktok_http_client`
  config key in `config/test.exs`) so tests never hit the network. Implements
  the `HTTPoison` calls `Mehungry.Social.TikTok` makes — `get/2`, `post/3,4`,
  `put/4` — returning `HTTPoison`-shaped results.

  Tests control responses through app config, keyed by `:get` / `:post` / `:put`:

      Application.put_env(:mehungry, :tiktok_http_stub,
        post: fn url, _body, _headers ->
          {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(%{…})}}
        end
      )
      on_exit(fn -> Application.delete_env(:mehungry, :tiktok_http_stub) end)

  With nothing set, every call answers TikTok's "ok" with no data.
  """

  @ok ~s({"data":{},"error":{"code":"ok","message":"","log_id":"test"}})

  def get(url, headers \\ []) do
    call(:get, [url, headers], {:ok, %HTTPoison.Response{status_code: 200, body: ""}})
  end

  # Request options (timeouts) are not part of what tests stub.
  def post(url, body, headers, _opts), do: post(url, body, headers)

  def post(url, body, headers \\ []) do
    call(:post, [url, body, headers], {:ok, %HTTPoison.Response{status_code: 200, body: @ok}})
  end

  def put(url, body, headers, _opts \\ []) do
    call(:put, [url, body, headers], {:ok, %HTTPoison.Response{status_code: 201, body: ""}})
  end

  defp call(fun_name, args, default) do
    case Application.get_env(:mehungry, :tiktok_http_stub, [])[fun_name] do
      nil -> default
      fun -> apply(fun, args)
    end
  end
end
