defmodule Mehungry.Social.Instagram.ClientStub do
  @moduledoc """
  Test stand-in for `Mehungry.Social.Instagram.Client` (wired up via the
  `:instagram_client` config key in `config/test.exs`) so tests never hit the
  network.

  Tests control responses per callback through app config:

      Application.put_env(:mehungry, :instagram_stub,
        exchange_long_lived_token: fn _short -> {:ok, %{"access_token" => "long"}} end
      )
      on_exit(fn -> Application.delete_env(:mehungry, :instagram_stub) end)
  """

  @behaviour Mehungry.Social.Instagram.ClientBehaviour

  @impl true
  def exchange_long_lived_token(short_lived_token),
    do:
      call(:exchange_long_lived_token, [short_lived_token], {
        :ok,
        %{
          "access_token" => "stub-long-lived",
          "token_type" => "bearer",
          "expires_in" => 5_184_000
        }
      })

  @impl true
  def refresh_long_lived_token(access_token),
    do:
      call(:refresh_long_lived_token, [access_token], {
        :ok,
        %{"access_token" => "stub-refreshed", "token_type" => "bearer", "expires_in" => 5_184_000}
      })

  # Defaults to "lookup unavailable" so connect falls back to the OAuth user id.
  @impl true
  def fetch_account(access_token),
    do: call(:fetch_account, [access_token], {:error, {:transport_error, :stubbed}})

  @impl true
  def create_media_container(user_id, access_token, image_url, caption, opts \\ []),
    do:
      call(
        :create_media_container,
        [user_id, access_token, image_url, caption],
        {:ok, "stub-container-id"},
        opts
      )

  @impl true
  def create_reel_container(user_id, access_token, video_url, caption, opts \\ []),
    do:
      call(
        :create_reel_container,
        [user_id, access_token, video_url, caption],
        {:ok, "stub-reel-container-id"},
        opts
      )

  @impl true
  def container_status(access_token, container_id, opts \\ []),
    do: call(:container_status, [access_token, container_id], {:ok, "FINISHED"}, opts)

  @impl true
  def publish_media_container(user_id, access_token, container_id, opts \\ []),
    do:
      call(
        :publish_media_container,
        [user_id, access_token, container_id],
        {:ok, "stub-media-id"},
        opts
      )

  # An override may take the trailing `opts` too (one extra argument).
  defp call(fun_name, args, default, opts \\ []) do
    case Application.get_env(:mehungry, :instagram_stub, [])[fun_name] do
      nil -> default
      fun when is_function(fun, length(args) + 1) -> apply(fun, args ++ [opts])
      fun -> apply(fun, args)
    end
  end
end
