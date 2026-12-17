defmodule MehungryWeb.Api.V1.ExtensionTest do
  @moduledoc "The research browser extension's API (`/api/v1/extension`, spec §22)."
  # Not async: PubMed is stubbed through the app env.
  use MehungryWeb.ConnCase, async: false

  import Mehungry.AccountsFixtures

  alias Mehungry.{Literature, Subscriptions}
  alias Mehungry.Professionals.{ResearchNotes, SavedPapers}
  alias MehungryWeb.Api.ExtensionAuth

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(user.id, %{tier: "pro", status: "active"})

    {:ok, study} =
      Literature.upsert_study(%{
        pmid: 95_001,
        doi: "10.1000/ext.1",
        title: "Olive oil and glucose",
        journal: "Nutrients"
      })

    # Any PubMed call a test did not ask for is a failure.
    Application.put_env(:mehungry, :entrez_http_adapter, fn url, _headers, _opts ->
      flunk("unexpected PubMed call: #{url}")
    end)

    on_exit(fn -> Application.delete_env(:mehungry, :entrez_http_adapter) end)

    %{conn: as_extension(conn, user), user: user, study: study}
  end

  defp as_extension(conn, user) do
    conn
    |> put_req_header("authorization", "Bearer " <> ExtensionAuth.mint(user))
    |> put_req_header("accept", "application/json")
  end

  defp note_params(overrides \\ %{}) do
    Map.merge(
      %{
        "paper" => %{"pmid" => "95001"},
        "body" => "Ask about olive oil at breakfast.",
        "quote" => "olive oil lowered post-prandial glucose",
        "prefix" => "In this trial, ",
        "suffix" => " in adults with",
        "page_url" => "https://pubmed.ncbi.nlm.nih.gov/95001/"
      },
      overrides
    )
  end

  describe "who may call it" do
    test "no token, a mobile token, and a non-nutritionist are turned away", %{user: user} do
      assert build_conn() |> get(~p"/api/v1/extension/me") |> json_response(401)

      assert build_conn()
             |> put_api_token(user)
             |> get(~p"/api/v1/extension/me")
             |> json_response(401)

      assert build_conn()
             |> as_extension(user_fixture())
             |> get(~p"/api/v1/extension/me")
             |> json_response(403)
    end

    test "the extension token opens nothing else", %{conn: conn} do
      assert conn |> get(~p"/api/v1/me/notifications") |> json_response(401)
      assert conn |> get(~p"/api/v1/nutritionist/clients") |> json_response(401)
    end

    test "disconnecting ends the token", %{conn: conn} do
      assert conn |> delete(~p"/api/v1/extension/token") |> response(204)
      assert conn |> get(~p"/api/v1/extension/me") |> json_response(401)
    end
  end

  describe "GET /papers/lookup" do
    test "a paper we do not hold answers null, without asking PubMed", %{conn: conn} do
      assert %{"data" => %{"paper" => nil, "notes" => []}} =
               conn |> get(~p"/api/v1/extension/papers/lookup?pmid=95999") |> json_response(200)

      assert %{"data" => %{"paper" => nil}} =
               conn |> get(~p"/api/v1/extension/papers/lookup") |> json_response(200)
    end

    test "a held paper comes back with the nutritionist's own notes only", %{
      conn: conn,
      user: user,
      study: study
    } do
      {:ok, _} = ResearchNotes.create_paper_note(user.id, study.id, %{body: "mine"})
      {:ok, _} = ResearchNotes.create_paper_note(user_fixture().id, study.id, %{body: "theirs"})

      body =
        conn |> get(~p"/api/v1/extension/papers/lookup?doi=10.1000/EXT.1") |> json_response(200)

      assert %{"paper" => paper, "notes" => [%{"body" => "mine", "kind" => "custom"}]} =
               body["data"]

      assert paper["study_id"] == study.id
      assert paper["pmid"] == 95_001
      assert paper["saved"] == true
      assert paper["app_url"] =~ "/nutritionist/research/papers/#{study.id}"
    end
  end

  describe "notes" do
    test "writing a note saves the passage, its place on the page, and the paper", %{
      conn: conn,
      user: user,
      study: study
    } do
      body = conn |> post(~p"/api/v1/extension/notes", note_params()) |> json_response(201)

      assert %{"paper" => %{"saved" => true}, "note" => note} = body["data"]
      assert note["body"] == "Ask about olive oil at breakfast."
      assert note["quote"] == "olive oil lowered post-prandial glucose"
      assert note["prefix"] == "In this trial,"
      assert note["suffix"] == "in adults with"
      assert note["page_url"] == "https://pubmed.ncbi.nlm.nih.gov/95001/"

      assert SavedPapers.saved?(user.id, study.id)
      assert [stored] = ResearchNotes.list_for_user_and_study(user.id, study.id)
      assert stored.id == note["id"]
      assert stored.details["source"] == "extension"
    end

    test "an empty note, a paper with no identifier and an unknown paper", %{conn: conn} do
      assert conn
             |> post(~p"/api/v1/extension/notes", note_params(%{"body" => " "}))
             |> json_response(422)

      assert conn
             |> post(~p"/api/v1/extension/notes", note_params(%{"paper" => "x"}))
             |> json_response(400)

      assert conn
             |> post(~p"/api/v1/extension/notes", note_params(%{"paper" => %{"doi" => "nope"}}))
             |> json_response(404)
    end

    test "PubMed being down is a 502, and nothing is written", %{conn: conn, user: user} do
      Application.put_env(:mehungry, :entrez_http_adapter, fn _, _, _ ->
        {:error, %HTTPoison.Error{reason: :econnrefused}}
      end)

      assert conn
             |> post(~p"/api/v1/extension/notes", note_params(%{"paper" => %{"pmid" => 95_777}}))
             |> json_response(502)

      assert ResearchNotes.list_for_user(user.id) == []
    end

    test "editing and deleting reach only the nutritionist's own notes", %{
      conn: conn,
      user: user,
      study: study
    } do
      {:ok, mine} = ResearchNotes.create_paper_note(user.id, study.id, %{body: "mine"})
      {:ok, theirs} = ResearchNotes.create_paper_note(user_fixture().id, study.id, %{body: "x"})

      assert %{"data" => %{"note" => %{"body" => "better"}}} =
               conn
               |> patch(~p"/api/v1/extension/notes/#{mine.id}", %{"body" => "better"})
               |> json_response(200)

      assert conn
             |> patch(~p"/api/v1/extension/notes/#{mine.id}", %{"body" => ""})
             |> json_response(422)

      assert conn
             |> patch(~p"/api/v1/extension/notes/#{theirs.id}", %{"body" => "hack"})
             |> json_response(404)

      assert conn |> delete(~p"/api/v1/extension/notes/#{theirs.id}") |> json_response(404)
      assert conn |> delete(~p"/api/v1/extension/notes/abc") |> json_response(404)
      assert conn |> delete(~p"/api/v1/extension/notes/#{mine.id}") |> response(204)
      assert ResearchNotes.list_for_user_and_study(user.id, study.id) == []
    end
  end

  describe "saving the paper" do
    test "save and remove; removing keeps the notes", %{conn: conn, user: user, study: study} do
      assert %{"data" => %{"paper" => %{"saved" => true}}} =
               conn
               |> put(~p"/api/v1/extension/papers/saved", %{
                 "paper" => %{"doi" => "10.1000/ext.1"}
               })
               |> json_response(200)

      assert SavedPapers.saved?(user.id, study.id)
      {:ok, _} = ResearchNotes.create_paper_note(user.id, study.id, %{body: "kept"})

      assert conn |> delete(~p"/api/v1/extension/papers/#{study.id}/saved") |> response(204)
      refute SavedPapers.saved?(user.id, study.id)
      assert [_] = ResearchNotes.list_for_user_and_study(user.id, study.id)
    end
  end
end
