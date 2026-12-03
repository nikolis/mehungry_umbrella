defmodule Mehungry.InsightVideo.ClientStub do
  @moduledoc """
  Test stub for the insight-video render client (`:insight_video_client` seam).
  Tests control it through app config keys:

    * `:insight_video_stub_result` — what `render/1` returns (default
      `{:ok, "mp4-bytes"}`).
    * `:insight_video_stub_reachable` — `:ok` (default) or `{:error, reason}`.

  The last card it was asked to render is kept under `:insight_video_stub_last_card`
  (the tests using it run `async: false`).
  """

  @behaviour Mehungry.InsightVideo.ClientBehaviour

  @impl true
  def render(card) do
    Application.put_env(:mehungry, :insight_video_stub_last_card, card)
    Application.get_env(:mehungry, :insight_video_stub_result, {:ok, "mp4-bytes"})
  end

  @doc "The last card passed to `render/1`, or `nil`."
  def last_card, do: Application.get_env(:mehungry, :insight_video_stub_last_card)

  @impl true
  def reachable?, do: Application.get_env(:mehungry, :insight_video_stub_reachable, :ok)
end
