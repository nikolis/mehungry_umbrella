defmodule MehungryWeb.LlmsController do
  @moduledoc """
  Serves `/llms.txt`: what M3Hungry is and does, as Markdown, for AI assistants
  that fetch it. The text is `MehungryWeb.ProductFacts.llms_txt/0` — the same
  facts as the `/features` page, so the two cannot disagree. See
  `docs/growth/ai_assistants.md`.
  """
  use MehungryWeb, :controller

  def index(conn, _params) do
    conn
    |> put_resp_content_type("text/plain")
    |> put_resp_header("cache-control", "public, max-age=3600")
    |> send_resp(200, MehungryWeb.ProductFacts.llms_txt())
  end
end
