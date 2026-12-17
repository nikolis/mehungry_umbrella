defmodule MehungryWeb.NutritionistLive.ResearchLibraryTest do
  @moduledoc """
  The research library: find any PubMed paper (title or PMID) on the research
  page's PubMed tab, open it, save it, tag conditions and keep notes. The full
  text is kept only when the licence allows reuse; otherwise the abstract and
  links.
  """
  # Not async: PubMed and Europe PMC are stubbed through the app env.
  use MehungryWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Literature, Professionals, Repo, Subscriptions}
  alias Mehungry.Health.Condition
  alias Mehungry.Literature.{EuropePmcClientStub, StudyFullText}
  alias Mehungry.Professionals.{ResearchNotes, SavedPapers, TutorClientAssignment}

  setup %{conn: conn} do
    EuropePmcClientStub.install()

    nutritionist = user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    {:ok, open} =
      Literature.upsert_study(%{
        pmid: 70_001,
        title: "Olive oil polyphenols and glucose",
        abstract: "An open abstract.",
        journal: "Nutrients",
        authors: ["Eleni Papa"]
      })

    {:ok, closed} =
      Literature.upsert_study(%{
        pmid: 70_002,
        title: "Fasting in type 2 diabetes",
        abstract: "A non-commercial abstract.",
        journal: "Diabetologia"
      })

    %{
      conn: log_in_user(conn, nutritionist),
      nutritionist: nutritionist,
      open: open,
      closed: closed
    }
  end

  defp stub_entrez(esearch_ids) do
    Application.put_env(:mehungry, :entrez_http_adapter, fn url, _headers, _opts ->
      query = url |> URI.parse() |> Map.get(:query) |> URI.decode_query()

      if String.contains?(url, "esearch") do
        body =
          Jason.encode!(%{
            "esearchresult" => %{
              "count" => "#{length(esearch_ids)}",
              "idlist" => Enum.map(esearch_ids, &to_string/1)
            }
          })

        {:ok, %{status_code: 200, headers: [], body: body}}
      else
        articles =
          query["id"]
          |> String.split(",")
          |> Enum.map_join("", fn id ->
            "<PubmedArticle><MedlineCitation><PMID>#{id}</PMID><Article>" <>
              "<Journal><Title>BMJ</Title></Journal><ArticleTitle>PubMed paper #{id}</ArticleTitle>" <>
              "<Abstract><AbstractText>Abstract #{id}.</AbstractText></Abstract>" <>
              "</Article></MedlineCitation></PubmedArticle>"
          end)

        {:ok,
         %{
           status_code: 200,
           headers: [],
           body: "<?xml version=\"1.0\"?><PubmedArticleSet>#{articles}</PubmedArticleSet>"
         }}
      end
    end)

    on_exit(fn -> Application.delete_env(:mehungry, :entrez_http_adapter) end)
  end

  describe "PubMed tab" do
    test "searches PubMed on Enter, marks saved papers and opens a result", %{
      conn: conn,
      nutritionist: n,
      open: open
    } do
      stub_entrez([70_001, 90_123])
      {:ok, _} = SavedPapers.save(n.id, open.id)

      {:ok, view, _html} = live(conn, ~p"/nutritionist/research")
      view |> element(~s(button[phx-value-mode="pubmed"])) |> render_click()

      # Typing alone does not call PubMed.
      view |> form("#research-search-form", %{q: "olive glucose"}) |> render_change()
      refute has_element?(view, "#pubmed-90123")

      view |> form("#research-search-form", %{q: "olive glucose"}) |> render_submit()
      render_async(view)

      assert has_element?(view, "#pubmed-90123", "PubMed paper 90123")
      assert has_element?(view, "#pubmed-70001", "Saved")
      refute view |> element("#pubmed-90123") |> render() =~ "Saved"

      view |> element(~s(#pubmed-90123 button[phx-click="open_paper"])) |> render_click()
      {path, _flash} = assert_redirect(view, 2_000)

      study = Literature.get_study_by_pmid(90_123)
      assert study.abstract == "Abstract 90123."
      assert path == ~p"/nutritionist/research/papers/#{study.id}"
    end

    test "a PMID opens the paper straight away", %{conn: conn, open: open} do
      stub_entrez([])
      {:ok, view, _html} = live(conn, ~p"/nutritionist/research")
      view |> element(~s(button[phx-value-mode="pubmed"])) |> render_click()

      view |> form("#research-search-form", %{q: "PMID: 70001"}) |> render_submit()
      assert_redirect(view, ~p"/nutritionist/research/papers/#{open.id}", 2_000)
    end
  end

  describe "Save straight from the lists" do
    test "a PubMed result is saved (and unsaved) without opening it", %{
      conn: conn,
      nutritionist: n
    } do
      stub_entrez([90_777])
      {:ok, view, _html} = live(conn, ~p"/nutritionist/research")
      view |> element(~s(button[phx-value-mode="pubmed"])) |> render_click()
      view |> form("#research-search-form", %{q: "olive"}) |> render_submit()
      render_async(view)

      view |> element(~s(#pubmed-90777 button[phx-click="toggle_saved_paper"])) |> render_click()
      render_async(view)

      study = Literature.get_study_by_pmid(90_777)
      assert SavedPapers.saved?(n.id, study.id)
      assert view |> element(~s(#pubmed-90777 button[aria-pressed="true"])) |> render() =~ "Saved"

      view |> element(~s(#pubmed-90777 button[phx-click="toggle_saved_paper"])) |> render_click()
      refute SavedPapers.saved?(n.id, study.id)
    end

    test "a mined publication on a condition page has its own Save button", %{
      conn: conn,
      nutritionist: n,
      open: open
    } do
      {:ok, condition} = Mehungry.Health.create_condition(%{name: "Gestational Diabetes"})

      %Mehungry.FactMining.ConditionMinedFact{}
      |> Mehungry.FactMining.ConditionMinedFact.changeset(%{
        condition_id: condition.id,
        pmid: "70001",
        fact_id: "f1",
        text: "Olive oil lowered glucose.",
        label: "verified",
        certainty: "high",
        scope_kind: "relational",
        license: "non_commercial"
      })
      |> Repo.insert!()

      {:ok, view, _html} = live(conn, ~p"/nutritionist/research/#{condition.id}")

      view
      |> element(~s(button[phx-click="toggle_saved_paper"][phx-value-study_id="#{open.id}"]))
      |> render_click()

      assert SavedPapers.saved?(n.id, open.id)

      assert has_element?(
               view,
               ~s(button[phx-click="toggle_saved_paper"][phx-value-study_id="#{open.id}"][aria-pressed="true"])
             )
    end
  end

  describe "paper page — licence allows reuse" do
    test "saving fetches the full text into the reader; a marked passage becomes a note", %{
      conn: conn,
      nutritionist: n,
      open: open
    } do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/research/papers/#{open.id}")
      render_async(view)

      assert view |> element("#licence-badge") |> render() =~ "CC BY"
      assert has_element?(view, "#paper-abstract", "An open abstract.")
      refute has_element?(view, "#reader-article")

      view |> element("#toggle-saved") |> render_click()
      render_async(view)

      assert SavedPapers.saved?(n.id, open.id)
      assert has_element?(view, "#reader-article #sec-s2", "Introduction")
      assert render(view) =~ "Reproduced under licence"
      assert %StudyFullText{source: "europepmc"} = Repo.get_by(StudyFullText, study_id: open.id)

      view |> element(~s(button[phx-click="start_note"])) |> render_click()

      render_hook(view, "select_passage", %{
        "text" => "Diet matters.",
        "paragraph_id" => "p3",
        "section_id" => "s2"
      })

      view |> form("#reader-note-form", %{title: "Diet first"}) |> render_submit()

      assert [note] = ResearchNotes.list_for_user_and_study(n.id, open.id)
      assert note.quoted_text == "Diet matters."
      assert render(view) =~ ~r/<mark[^>]*bg-accent-400[^>]*>\s*Diet matters.\s*<\/mark>/
    end
  end

  describe "marking a passage in the abstract (no full text held)" do
    test "the selected passage becomes the note's quote and is highlighted", %{
      conn: conn,
      nutritionist: n,
      closed: closed
    } do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/research/papers/#{closed.id}")
      render_async(view)

      assert has_element?(view, ~s(#reader-abstract[phx-hook="NoteSelection"]))

      render_click(view, "start_note", %{})
      # What the NoteSelection hook sends for a selection inside the abstract.
      render_hook(view, "select_passage", %{
        "text" => "non-commercial abstract",
        "paragraph_id" => "abstract",
        "section_id" => nil
      })

      view |> form("#reader-note-form", %{title: "Check the licence"}) |> render_submit()

      assert [note] = ResearchNotes.list_for_user_and_study(n.id, closed.id)
      assert note.quoted_text == "non-commercial abstract"
      assert is_nil(note.paragraph_id)

      assert render(view) =~ ~r/<mark[^>]*bg-accent-400[^>]*>non-commercial abstract<\/mark>/
      assert has_element?(view, ~s(#reader-note-#{note.id} a[href="#par-abstract"]))
    end
  end

  describe "My notes groups the notes by paper" do
    test "a paper's title is a heading shown once, with its notes under it", %{
      conn: conn,
      nutritionist: n,
      open: open,
      closed: closed
    } do
      {:ok, a} = ResearchNotes.create_paper_note(n.id, open.id, %{body: "First on olive oil"})
      {:ok, b} = ResearchNotes.create_paper_note(n.id, closed.id, %{body: "On fasting"})
      {:ok, c} = ResearchNotes.create_paper_note(n.id, open.id, %{body: "Second on olive oil"})

      {:ok, view, html} = live(conn, ~p"/nutritionist/research/notes")

      assert length(String.split(html, "Olive oil polyphenols and glucose")) == 2
      assert length(String.split(html, "Fasting in type 2 diabetes")) == 2

      olive = "#notes-paper-none-#{open.id}"
      assert has_element?(view, "#{olive} h3 a", "Olive oil polyphenols and glucose")
      assert has_element?(view, "#{olive} #note-#{a.id}", "First on olive oil")
      assert has_element?(view, "#{olive} #note-#{c.id}", "Second on olive oil")
      refute has_element?(view, "#{olive} #note-#{b.id}")
      assert has_element?(view, "#notes-paper-none-#{closed.id} #note-#{b.id}", "On fasting")
    end
  end

  describe "pointing out the browser extension" do
    test "the paper page shows it until a browser is connected", %{
      conn: conn,
      nutritionist: n,
      closed: closed
    } do
      # Hidden until the extension is in the store.
      {:ok, view, _html} = live(conn, ~p"/nutritionist/research/papers/#{closed.id}")
      refute has_element?(view, "#research-extension-hint")

      Application.put_env(
        :mehungry_web,
        :browser_extension_store_url,
        "https://store.example/ext"
      )

      on_exit(fn -> Application.put_env(:mehungry_web, :browser_extension_store_url, nil) end)

      {:ok, view, _html} = live(conn, ~p"/nutritionist/research/papers/#{closed.id}")

      assert has_element?(
               view,
               ~s(#research-extension-hint a[href="/nutritionist/research/extension"])
             )

      Mehungry.Accounts.generate_extension_token(n)

      {:ok, view, _html} = live(conn, ~p"/nutritionist/research/papers/#{closed.id}")
      refute has_element?(view, "#research-extension-hint")
    end
  end

  describe "a note made with the browser extension" do
    test "is highlighted in our full text and links back to the page it was read on", %{
      conn: conn,
      nutritionist: n,
      open: open
    } do
      # Marked on PubMed Central: a quote and the page, but no paragraph of ours.
      {:ok, note} =
        ResearchNotes.create_paper_note(n.id, open.id, %{
          body: "Sample size",
          quoted_text: "We enrolled 120 adults.",
          details:
            ResearchNotes.page_anchor_details(%{
              page_url: "https://pmc.ncbi.nlm.nih.gov/articles/PMC70001/"
            })
        })

      assert is_nil(note.paragraph_id)

      {:ok, view, _html} = live(conn, ~p"/nutritionist/research/papers/#{open.id}")
      render_async(view)
      render_async(view)
      html = render(view)

      assert html =~ ~r/<mark[^>]*bg-accent-400[^>]*>\s*We enrolled 120 adults.\s*<\/mark>/
      assert has_element?(view, ~s(#reader-note-#{note.id} a[href^="#par-"]), "Sample size")

      assert has_element?(
               view,
               ~s(#reader-note-#{note.id} a[href="https://pmc.ncbi.nlm.nih.gov/articles/PMC70001/"]),
               "Open on the page"
             )

      {:ok, notes_view, _html} = live(conn, ~p"/nutritionist/research/notes")

      assert has_element?(
               notes_view,
               ~s(a[href="https://pmc.ncbi.nlm.nih.gov/articles/PMC70001/"]),
               "Open on the page"
             )
    end
  end

  describe "paper page — licence does not allow reuse" do
    test "shows the abstract and links, keeps notes, stores no full text", %{
      conn: conn,
      nutritionist: n,
      closed: closed
    } do
      {:ok, view, _html} = live(conn, ~p"/nutritionist/research/papers/#{closed.id}")
      render_async(view)

      badge = view |> element("#licence-badge") |> render()
      assert badge =~ "CC BY-NC"
      assert badge =~ "not the full text"
      assert has_element?(view, "#paper-abstract", "A non-commercial abstract.")
      assert has_element?(view, ~s(a[href="https://pubmed.ncbi.nlm.nih.gov/70002/"]))

      # A note on an unsaved paper saves it.
      view |> element(~s(button[phx-click="start_note"])) |> render_click()
      view |> form("#reader-note-form", %{title: "Ask about fasting days"}) |> render_submit()
      render_async(view)

      assert SavedPapers.saved?(n.id, closed.id)

      assert [%{body: "Ask about fasting days"}] =
               ResearchNotes.list_for_user_and_study(n.id, closed.id)

      refute has_element?(view, "#reader-article")
      refute Repo.get_by(StudyFullText, study_id: closed.id)
    end
  end

  describe "conditions and the client file" do
    test "a paper tagged with a client's condition shows on that client's file", %{
      conn: conn,
      nutritionist: n,
      closed: closed
    } do
      t2d =
        Repo.insert!(%Condition{
          name: "Type 2 Diabetes",
          category: "Metabolic",
          icd10_code: "E11"
        })

      client = user_fixture()
      Repo.insert!(%TutorClientAssignment{professional_id: n.id, client_id: client.id})

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: n.id,
          user_id: client.id,
          full_name: "Library Client"
        })

      {:ok, _} = Professionals.add_client_condition(record.id, t2d.id)

      {:ok, view, _html} = live(conn, ~p"/nutritionist/research/papers/#{closed.id}")
      render_async(view)

      view |> form("#paper-condition-search", %{q: "E11"}) |> render_change()

      view
      |> element(~s(#paper-condition-matches button[phx-value-condition_id="#{t2d.id}"]))
      |> render_click()

      assert has_element?(view, "#paper-conditions", "Type 2 Diabetes")
      assert SavedPapers.saved?(n.id, closed.id)

      {:ok, client_view, _} = live(conn, ~p"/nutritionist/clients/#{client.id}")

      assert client_view
             |> element("#research-paper-#{t2d.id}-#{closed.id}")
             |> render() =~ "Fasting in type 2 diabetes"

      view
      |> element(~s(#paper-conditions button[phx-click="remove_condition"]))
      |> render_click()

      refute has_element?(view, "#paper-conditions span", "Type 2 Diabetes")
    end
  end

  describe "saved papers list" do
    test "lists saved papers with full-text state and notes, and can remove one", %{
      conn: conn,
      nutritionist: n,
      open: open,
      closed: closed
    } do
      {:ok, _} = SavedPapers.save(n.id, open.id)
      {:ok, _} = SavedPapers.save(n.id, closed.id)
      {:ok, _} = Literature.ensure_full_text(open)
      {:ok, _} = ResearchNotes.create_custom(n.id, %{study_id: closed.id, body: "x"})

      {:ok, view, _html} = live(conn, ~p"/nutritionist/research/papers")

      assert has_element?(view, "#saved-paper-#{open.id}", "Full text")
      assert has_element?(view, "#saved-paper-#{closed.id}", "Link and abstract")
      assert has_element?(view, "#saved-paper-#{closed.id}", "1 note")

      view |> form("#saved-papers-filter", %{q: "olive"}) |> render_change()
      refute has_element?(view, "#saved-paper-#{closed.id}")

      view
      |> element(~s(#saved-paper-#{open.id} button[phx-click="unsave"]))
      |> render_click()

      refute SavedPapers.saved?(n.id, open.id)
      refute has_element?(view, "#saved-paper-#{open.id}")
    end

    test "only the owner's papers are listed", %{conn: conn, open: open} do
      {:ok, _} = SavedPapers.save(user_fixture().id, open.id)
      {:ok, _view, html} = live(conn, ~p"/nutritionist/research/papers")
      assert html =~ "No saved papers yet"
    end
  end

  test "an unknown paper id goes back to Research", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/nutritionist/research"}}} =
             live(conn, ~p"/nutritionist/research/papers/999999999")
  end

  test "a user without the nutritionist tier is turned away", %{open: open} do
    conn = log_in_user(build_conn(), user_fixture())
    assert {:error, {_redirect, _}} = live(conn, ~p"/nutritionist/research/papers/#{open.id}")
  end
end
