defmodule Mehungry.Social.FacebookHttpStub do
  @moduledoc """
  Test stand-in for the Facebook HTTP client (wired via the
  `:facebook_http_client` config key in `config/test.exs`) so tests never hit
  the network. Implements the `HTTPoison.get/3` and `HTTPoison.post/4` surface
  that `Mehungry.Social.Facebook` uses, returning `HTTPoison`-shaped results.

  By default a Page check succeeds and a post is accepted. Tests control
  responses through app config, keyed by `:get` / `:post`:

      Application.put_env(:mehungry, :facebook_http_stub,
        post: fn _url, _body, _headers, opts ->
          send(test_pid, {:posted, opts[:params]})
          {:ok, %HTTPoison.Response{status_code: 200, body: ~s({"post_id":"1_2"})}}
        end
      )
      on_exit(fn -> Application.delete_env(:mehungry, :facebook_http_stub) end)
  """

  @doc "A Graph API error body for an access token that is no longer valid."
  def invalid_token_body do
    Jason.encode!(%{
      "error" => %{
        "message" => "Error validating access token: Session has expired.",
        "type" => "OAuthException",
        "code" => 190
      }
    })
  end

  def get(url, headers \\ [], opts \\ []) do
    call(
      :get,
      [url, headers, opts],
      {:ok, %HTTPoison.Response{status_code: 200, body: ~s({"id":"1"})}}
    )
  end

  def post(url, body, headers \\ [], opts \\ []) do
    default_id = "#{System.unique_integer([:positive])}"

    call(
      :post,
      [url, body, headers, opts],
      {:ok,
       %HTTPoison.Response{
         status_code: 200,
         body: Jason.encode!(%{"id" => default_id, "post_id" => "page_" <> default_id})
       }}
    )
  end

  defp call(fun_name, args, default) do
    case Application.get_env(:mehungry, :facebook_http_stub, [])[fun_name] do
      nil -> default
      fun -> apply(fun, args)
    end
  end
end
