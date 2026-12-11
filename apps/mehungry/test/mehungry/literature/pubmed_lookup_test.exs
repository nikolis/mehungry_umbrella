defmodule Mehungry.Literature.PubmedLookupTest do
  # Not async: Entrez is stubbed through the app env.
  use ExUnit.Case, async: false

  alias Mehungry.Literature.PubmedLookup

  describe "parse_query/1" do
    test "recognises PMIDs, links, PMCIDs, DOIs and plain text" do
      assert PubmedLookup.parse_query("12345678") == {:pmid, 12_345_678}
      assert PubmedLookup.parse_query("  PMID: 12345678 ") == {:pmid, 12_345_678}
      assert PubmedLookup.parse_query("pmid12345678") == {:pmid, 12_345_678}

      assert PubmedLookup.parse_query("https://pubmed.ncbi.nlm.nih.gov/12345678/") ==
               {:pmid, 12_345_678}

      assert PubmedLookup.parse_query("https://www.ncbi.nlm.nih.gov/pubmed/12345678") ==
               {:pmid, 12_345_678}

      assert PubmedLookup.parse_query("pmc7654321") == {:pmcid, "PMC7654321"}

      assert PubmedLookup.parse_query("https://doi.org/10.1000/xyz.123.") ==
               {:doi, "10.1000/xyz.123"}

      assert PubmedLookup.parse_query("Mediterranean diet and NAFLD") ==
               {:text, "Mediterranean diet and NAFLD"}

      assert PubmedLookup.parse_query("   ") == :blank
      assert PubmedLookup.parse_query(nil) == :blank
    end
  end

  describe "search/1" do
    setup do
      {:ok, calls} = Agent.start_link(fn -> [] end)
      %{calls: calls}
    end

    # Answer esearch with `pmids_for.(term)` and efetch with one article per id.
    defp stub(calls, pmids_for) do
      Application.put_env(:mehungry, :entrez_http_adapter, fn url, _headers, _opts ->
        Agent.update(calls, &[url | &1])
        query = url |> URI.parse() |> Map.get(:query) |> URI.decode_query()

        cond do
          String.contains?(url, "esearch") ->
            ids = pmids_for.(query["term"])

            {:ok,
             %{
               status_code: 200,
               headers: [],
               body:
                 Jason.encode!(%{
                   "esearchresult" => %{
                     "count" => "#{length(ids)}",
                     "idlist" => Enum.map(ids, &to_string/1)
                   }
                 })
             }}

          String.contains?(url, "efetch") ->
            ids = String.split(query["id"], ",")
            {:ok, %{status_code: 200, headers: [], body: efetch_xml(ids)}}
        end
      end)

      on_exit(fn -> Application.delete_env(:mehungry, :entrez_http_adapter) end)
    end

    defp efetch_xml(ids) do
      articles =
        Enum.map_join(ids, "", fn id ->
          """
          <PubmedArticle><MedlineCitation><PMID>#{id}</PMID><Article>
            <Journal><Title>Nutrients</Title><JournalIssue><PubDate><Year>2024</Year></PubDate></JournalIssue></Journal>
            <ArticleTitle>Paper #{id}</ArticleTitle>
            <AuthorList><Author><LastName>Papa</LastName><ForeName>Eleni</ForeName></Author></AuthorList>
          </Article></MedlineCitation></PubmedArticle>
          """
        end)

      "<?xml version=\"1.0\"?><PubmedArticleSet>#{articles}</PubmedArticleSet>"
    end

    defp terms(calls) do
      calls
      |> Agent.get(&Enum.reverse/1)
      |> Enum.filter(&String.contains?(&1, "esearch"))
      |> Enum.map(
        &(&1
          |> URI.parse()
          |> Map.get(:query)
          |> URI.decode_query()
          |> Map.get("term"))
      )
    end

    test "title words are searched in titles, keeping PubMed's order", %{calls: calls} do
      stub(calls, fn _ -> [222, 111] end)

      assert {:ok, [%{pmid: 222, title: "Paper 222", journal: "Nutrients"}, %{pmid: 111}]} =
               PubmedLookup.search("Olive oil: and glucose")

      assert terms(calls) == ["Olive[ti] AND oil[ti] AND glucose[ti]"]
    end

    test "no title hit falls back to an ordinary search", %{calls: calls} do
      stub(calls, fn term -> if String.contains?(term, "[ti]"), do: [], else: [333] end)

      assert {:ok, [%{pmid: 333}]} = PubmedLookup.search("olive glucose")
      assert terms(calls) == ["olive[ti] AND glucose[ti]", "olive glucose"]
    end

    test "a PMID is fetched directly", %{calls: calls} do
      stub(calls, fn _ -> flunk("no esearch for a PMID") end)
      assert {:ok, [%{pmid: 444, title: "Paper 444"}]} = PubmedLookup.search("PMID: 444")
    end

    test "a DOI is searched as an article id", %{calls: calls} do
      stub(calls, fn _ -> [555] end)
      assert {:ok, [%{pmid: 555}]} = PubmedLookup.search("10.3390/nu1234")
      assert terms(calls) == [~s("10.3390/nu1234"[aid])]
    end

    test "PubMed down → :unavailable", %{calls: _calls} do
      Application.put_env(:mehungry, :entrez_http_adapter, fn _, _, _ ->
        {:error, %HTTPoison.Error{reason: :econnrefused}}
      end)

      on_exit(fn -> Application.delete_env(:mehungry, :entrez_http_adapter) end)

      assert {:error, :unavailable} = PubmedLookup.search("olive oil")
    end
  end
end
