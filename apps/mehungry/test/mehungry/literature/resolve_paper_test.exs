defmodule Mehungry.Literature.ResolvePaperTest do
  # Not async: Entrez is stubbed through the app env.
  use Mehungry.DataCase, async: false

  alias Mehungry.Literature
  alias Mehungry.Literature.PubmedLookup

  # Answer esearch with `pmids_for.(term)` and efetch with one article per id.
  defp stub(pmids_for) do
    Application.put_env(:mehungry, :entrez_http_adapter, fn url, _headers, _opts ->
      query = url |> URI.parse() |> Map.get(:query) |> URI.decode_query()

      if String.contains?(url, "esearch") do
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
      else
        articles =
          query["id"]
          |> String.split(",")
          |> Enum.map_join("", fn id ->
            """
            <PubmedArticle><MedlineCitation><PMID>#{id}</PMID><Article>
              <Journal><Title>Nutrients</Title></Journal>
              <ArticleTitle>Paper #{id}</ArticleTitle>
            </Article></MedlineCitation></PubmedArticle>
            """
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

  defp no_network do
    stub(fn term -> flunk("unexpected PubMed search for #{inspect(term)}") end)
  end

  describe "normalize_ids/1" do
    test "keeps only identifiers that look right" do
      assert PubmedLookup.normalize_ids(%{
               "pmid" => " 12345 ",
               "pmcid" => "pmc7654321",
               "doi" => "https://doi.org/10.3390/nu1234."
             }) == %{pmid: 12_345, pmcid: "PMC7654321", doi: "10.3390/nu1234"}

      assert PubmedLookup.normalize_ids(%{pmid: "12 OR 1=1", pmcid: "7654321", doi: "nu1234"}) ==
               %{pmid: nil, pmcid: nil, doi: nil}

      assert PubmedLookup.normalize_ids(nil) == %{pmid: nil, pmcid: nil, doi: nil}
    end
  end

  describe "find_stored_paper/1 (database only)" do
    setup do
      no_network()
      {:ok, study} = Literature.upsert_study(%{pmid: 91_001, doi: "10.1000/Abc.1", title: "A"})
      %{study: study}
    end

    test "by PMID, and by DOI whatever its case", %{study: study} do
      assert Literature.find_stored_paper(%{"pmid" => "91001"}).id == study.id
      assert Literature.find_stored_paper(%{doi: "10.1000/abc.1"}).id == study.id
    end

    test "an unknown paper, or one known only by PMCID, is nil" do
      assert Literature.find_stored_paper(%{pmid: 91_999}) == nil
      assert Literature.find_stored_paper(%{pmcid: "PMC123456"}) == nil
      assert Literature.find_stored_paper(%{}) == nil
    end

    test "a DOI two stored studies share is not guessed" do
      {:ok, _} = Literature.upsert_study(%{pmid: 91_002, doi: "10.1000/abc.1", title: "B"})
      assert Literature.find_stored_paper(%{doi: "10.1000/abc.1"}) == nil
    end
  end

  describe "resolve_paper/1" do
    test "a stored paper needs no network" do
      no_network()
      {:ok, study} = Literature.upsert_study(%{pmid: 92_001, doi: "10.1000/x", title: "A"})

      assert {:ok, %{id: id}} = Literature.resolve_paper(%{pmid: 92_001})
      assert id == study.id
      assert {:ok, %{id: ^id}} = Literature.resolve_paper(%{doi: "10.1000/X"})
    end

    test "a new PMID is fetched from PubMed and stored" do
      stub(fn _ -> flunk("no search for a PMID") end)

      assert {:ok, study} = Literature.resolve_paper(%{"pmid" => "92002"})
      assert study.title == "Paper 92002"
      assert Literature.get_study_by_pmid(92_002)
    end

    test "a PMCID or DOI is accepted on exactly one PubMed match" do
      stub(fn
        "PMC555000" -> [92_003]
        ~s("10.1000/one"[aid]) -> [92_004]
        ~s("10.1000/two"[aid]) -> [92_005, 92_006]
        _ -> []
      end)

      assert {:ok, %{pmid: 92_003}} = Literature.resolve_paper(%{pmcid: "PMC555000"})
      assert {:ok, %{pmid: 92_004}} = Literature.resolve_paper(%{doi: "10.1000/one"})
      assert {:error, :not_found} = Literature.resolve_paper(%{doi: "10.1000/two"})
      assert {:error, :not_found} = Literature.resolve_paper(%{doi: "10.1000/none"})
      refute Literature.get_study_by_pmid(92_005)
    end

    test "no usable identifier → not found, PubMed down → unavailable" do
      assert {:error, :not_found} = Literature.resolve_paper(%{"doi" => "not a doi"})

      Application.put_env(:mehungry, :entrez_http_adapter, fn _, _, _ ->
        {:error, %HTTPoison.Error{reason: :econnrefused}}
      end)

      on_exit(fn -> Application.delete_env(:mehungry, :entrez_http_adapter) end)

      assert {:error, :unavailable} = Literature.resolve_paper(%{pmid: 92_010})
      assert {:error, :unavailable} = Literature.resolve_paper(%{doi: "10.1000/down"})
    end
  end
end
