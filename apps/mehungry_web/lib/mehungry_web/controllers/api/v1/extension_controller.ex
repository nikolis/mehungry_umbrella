defmodule MehungryWeb.Api.V1.ExtensionController do
  @moduledoc """
  The research **browser extension**'s API (`/api/v1/extension`, spec §22): keep
  notes on a paper while reading it on PubMed, PMC or a journal's site, anchored
  to a passage of the page.

  Everything is the nutritionist's own research library — the same rows the
  in-app paper page writes (`Professionals.ResearchNotes` / `SavedPapers`), so a
  note made here shows in "My notes", on the paper page and on the client file.
  Signed in with the extension's own token (`MehungryWeb.Api.ExtensionAuth`).
  """
  use MehungryWeb, :controller

  import MehungryWeb.Api.V1.JSON.Helpers

  alias Mehungry.Literature
  alias Mehungry.Professionals.{ResearchNotes, SavedPapers}
  alias Mehungry.RateLimit
  alias MehungryWeb.Api.{AuthPlug, ExtensionAuth}
  alias MehungryWeb.Api.V1.ExtensionJSON

  action_fallback MehungryWeb.Api.V1.FallbackController

  @exchange_limit 10
  @exchange_window_ms 10 * 60 * 1000
  @write_limit 60
  @write_window_ms 60 * 1000

  @doc "POST /extension/token 🔓 — swap the connect code + PKCE verifier for a token."
  def token(conn, params) do
    with :ok <-
           RateLimit.hit("ext_token:" <> client_ip(conn), @exchange_limit, @exchange_window_ms),
         {:ok, token, user} <- ExtensionAuth.exchange(params["code"], params["code_verifier"]) do
      json(conn, data(%{token: token, user: ExtensionJSON.account(user)}))
    end
  end

  @doc "DELETE /extension/token — disconnect this browser."
  def revoke(conn, _params) do
    conn |> AuthPlug.bearer_token() |> ExtensionAuth.revoke()
    send_resp(conn, :no_content, "")
  end

  @doc "GET /extension/me — who the extension is connected as."
  def me(conn, _params) do
    json(conn, data(%{user: ExtensionJSON.account(conn.assigns.current_user)}))
  end

  @doc """
  GET /extension/papers/lookup?pmid=&doi=&pmcid= — the paper open in the tab,
  when we already hold it, and the nutritionist's notes on it. Database only (it
  runs on every page load): a paper we have never seen answers `paper: null`.
  """
  def lookup(conn, params) do
    uid = conn.assigns.current_user.id

    case Literature.find_stored_paper(params) do
      nil ->
        json(conn, data(%{paper: nil, notes: []}))

      study ->
        notes = ResearchNotes.list_for_user_and_study(uid, study.id)

        json(
          conn,
          data(%{
            paper: ExtensionJSON.paper(study, SavedPapers.saved?(uid, study.id)),
            notes: Enum.map(notes, &ExtensionJSON.note/1)
          })
        )
    end
  end

  @doc """
  POST /extension/notes — write a note on the paper open in the tab, with the
  passage it is about. Puts the paper in the registry if needed and saves it to
  the library (writing a note keeps the paper), like the in-app paper page.
  """
  def create_note(conn, params) do
    uid = conn.assigns.current_user.id

    with :ok <- RateLimit.hit("ext_write:#{uid}", @write_limit, @write_window_ms),
         {:ok, study} <- resolve(params["paper"]),
         {:ok, note} <-
           ResearchNotes.create_paper_note(uid, study.id, %{
             body: params["body"],
             quoted_text: params["quote"],
             details:
               ResearchNotes.page_anchor_details(%{
                 page_url: params["page_url"],
                 prefix: params["prefix"],
                 suffix: params["suffix"]
               })
           }) do
      conn
      |> put_status(:created)
      |> json(data(%{paper: ExtensionJSON.paper(study, true), note: ExtensionJSON.note(note)}))
    else
      {:error, :blank} -> {:error, :note_is_empty}
      other -> other
    end
  end

  @doc "PATCH /extension/notes/:id — change a note's text."
  def update_note(conn, %{"id" => id} = params) do
    case ResearchNotes.update_note_body(conn.assigns.current_user.id, id, params["body"]) do
      {:ok, note} -> json(conn, data(%{note: ExtensionJSON.note(note)}))
      {:error, :blank} -> {:error, :note_is_empty}
      other -> other
    end
  end

  @doc "DELETE /extension/notes/:id — delete one of the nutritionist's notes."
  def delete_note(conn, %{"id" => id}) do
    uid = conn.assigns.current_user.id

    case ResearchNotes.get_note(uid, id) do
      nil ->
        {:error, :not_found}

      note ->
        {:ok, _} = ResearchNotes.delete_note(uid, note.id)
        send_resp(conn, :no_content, "")
    end
  end

  @doc "PUT /extension/papers/saved — save the paper open in the tab to the library."
  def save_paper(conn, params) do
    uid = conn.assigns.current_user.id

    with :ok <- RateLimit.hit("ext_write:#{uid}", @write_limit, @write_window_ms),
         {:ok, study} <- resolve(params["paper"]),
         {:ok, _saved} <- SavedPapers.save(uid, study.id) do
      json(conn, data(%{paper: ExtensionJSON.paper(study, true)}))
    end
  end

  @doc "DELETE /extension/papers/:study_id/saved — remove it (the notes stay)."
  def unsave_paper(conn, %{"study_id" => study_id}) do
    case Integer.parse(study_id) do
      {id, ""} ->
        {:ok, _} = SavedPapers.unsave(conn.assigns.current_user.id, id)
        send_resp(conn, :no_content, "")

      _ ->
        {:error, :not_found}
    end
  end

  # PubMed being down is the service's fault, not the request's → 502.
  defp resolve(paper) when is_map(paper) do
    case Literature.resolve_paper(paper) do
      {:ok, study} -> {:ok, study}
      {:error, :unavailable} -> {:error, :upstream_error}
      {:error, :not_found} -> {:error, :not_found}
    end
  end

  defp resolve(_paper), do: {:error, :bad_request}

  defp client_ip(conn) do
    case Plug.Conn.get_req_header(conn, "x-forwarded-for") do
      [value | _] -> value |> String.split(",") |> List.first() |> String.trim()
      [] -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end
end
