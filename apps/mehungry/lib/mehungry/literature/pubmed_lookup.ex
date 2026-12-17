defmodule Mehungry.Literature.PubmedLookup do
  @moduledoc """
  Find **any** PubMed paper for the nutritionist research library — by title
  words, PMID, PMCID or DOI — through the existing Entrez client.

  `search/1` writes nothing: it returns plain result maps for the PubMed tab. A
  paper enters the study registry only when the nutritionist opens it
  (`Mehungry.Literature.fetch_and_upsert_study/1`).
  """

  alias Mehungry.Literature.Entrez.Client

  @max_results 20

  @type result :: %{
          pmid: integer(),
          title: String.t() | nil,
          journal: String.t() | nil,
          publication_date: String.t() | nil,
          authors: [String.t()],
          doi: String.t() | nil
        }

  @doc """
  Classify what was typed in the search box.

      iex> parse_query("12345678")                                #=> {:pmid, 12345678}
      iex> parse_query("PMID: 12345678")                          #=> {:pmid, 12345678}
      iex> parse_query("https://pubmed.ncbi.nlm.nih.gov/12345678/") #=> {:pmid, 12345678}
      iex> parse_query("PMC7654321")                              #=> {:pmcid, "PMC7654321"}
      iex> parse_query("https://doi.org/10.1000/xyz")             #=> {:doi, "10.1000/xyz"}
      iex> parse_query("mediterranean diet and NAFLD")            #=> {:text, "mediterranean diet and NAFLD"}
  """
  @spec parse_query(String.t() | nil) ::
          {:pmid, integer()}
          | {:pmcid, String.t()}
          | {:doi, String.t()}
          | {:text, String.t()}
          | :blank
  def parse_query(nil), do: :blank

  def parse_query(query) when is_binary(query) do
    q = String.trim(query)

    cond do
      q == "" ->
        :blank

      m = Regex.run(~r/^(?:pmid\s*:?\s*)?(\d{1,9})$/i, q) ->
        {:pmid, String.to_integer(Enum.at(m, 1))}

      m = Regex.run(~r"pubmed\.ncbi\.nlm\.nih\.gov/(\d{1,9})"i, q) ->
        {:pmid, String.to_integer(Enum.at(m, 1))}

      m = Regex.run(~r"ncbi\.nlm\.nih\.gov/pubmed/(\d{1,9})"i, q) ->
        {:pmid, String.to_integer(Enum.at(m, 1))}

      m = Regex.run(~r/\b(PMC\d{3,10})\b/i, q) ->
        {:pmcid, String.upcase(Enum.at(m, 1))}

      m = Regex.run(~r"(10\.\d{4,9}/[^\s\"<>]+)"i, q) ->
        {:doi, m |> Enum.at(1) |> String.trim_trailing(".")}

      true ->
        {:text, q}
    end
  end

  @doc """
  Search PubMed. Title words are searched as a title search first and, when that
  finds nothing, as an ordinary PubMed search. Returns `{:ok, [result]}` (in
  PubMed's order, at most #{@max_results}) or `{:error, :unavailable}`.
  """
  @spec search(String.t()) :: {:ok, [result()]} | {:error, :unavailable}
  def search(query) do
    case parse_query(query) do
      :blank -> {:ok, []}
      {:pmid, pmid} -> fetch([pmid])
      {:pmcid, pmcid} -> search_then_fetch([pmcid])
      {:doi, doi} -> search_then_fetch([~s("#{doi}"[aid]), doi])
      {:text, text} -> search_then_fetch([title_term(text), text])
    end
  end

  @doc """
  Clean the identifiers a client read off a paper's page into
  `%{pmid: integer | nil, pmcid: "PMC…" | nil, doi: String.t() | nil}`. Accepts
  atom or string keys; anything that does not look like the identifier it claims
  to be becomes `nil` (a page's meta tags are not trusted).
  """
  @spec normalize_ids(map()) :: %{
          pmid: integer() | nil,
          pmcid: String.t() | nil,
          doi: String.t() | nil
        }
  def normalize_ids(ids) when is_map(ids) do
    %{
      pmid: clean_pmid(ids[:pmid] || ids["pmid"]),
      pmcid: clean_pmcid(ids[:pmcid] || ids["pmcid"]),
      doi: clean_doi(ids[:doi] || ids["doi"])
    }
  end

  def normalize_ids(_), do: %{pmid: nil, pmcid: nil, doi: nil}

  defp clean_pmid(pmid) when is_integer(pmid) and pmid > 0 and pmid < 1_000_000_000, do: pmid

  defp clean_pmid(pmid) when is_binary(pmid) do
    case Regex.run(~r/^\s*(\d{1,9})\s*$/, pmid) do
      [_, digits] -> clean_pmid(String.to_integer(digits))
      _ -> nil
    end
  end

  defp clean_pmid(_), do: nil

  defp clean_pmcid(pmcid) when is_binary(pmcid) do
    case Regex.run(~r/^\s*(PMC\d{3,10})\s*$/i, pmcid) do
      [_, id] -> String.upcase(id)
      _ -> nil
    end
  end

  defp clean_pmcid(_), do: nil

  defp clean_doi(doi) when is_binary(doi) do
    doi = doi |> String.trim() |> String.replace(~r"^(https?://(dx\.)?doi\.org/|doi:\s*)"i, "")

    if byte_size(doi) <= 300 and Regex.match?(~r"^10\.\d{4,9}/[^\s\"<>]+$", doi),
      do: String.trim_trailing(doi, "."),
      else: nil
  end

  defp clean_doi(_), do: nil

  @doc """
  The one PMID PubMed has for a PMCID or DOI (already cleaned by
  `normalize_ids/1`). The match must be exact: when PubMed answers with more than
  one paper we do not guess. `{:ok, pmid} | {:error, :not_found | :unavailable}`.
  """
  @spec resolve_pmid(%{pmcid: String.t() | nil, doi: String.t() | nil}) ::
          {:ok, integer()} | {:error, :not_found | :unavailable}
  def resolve_pmid(%{} = ids) do
    terms =
      [ids[:pmcid], ids[:doi] && ~s("#{ids[:doi]}"[aid])]
      |> Enum.reject(&is_nil/1)

    resolve_first(terms)
  end

  defp resolve_first([]), do: {:error, :not_found}

  defp resolve_first([term | rest]) do
    case Client.esearch(term, retmax: 2) do
      {:ok, [pmid], _count, _raw} -> {:ok, pmid}
      {:ok, [], _count, _raw} -> resolve_first(rest)
      {:ok, _several, _count, _raw} -> {:error, :not_found}
      {:error, _reason} -> {:error, :unavailable}
    end
  end

  # Try each term in order and fetch the first one that finds PMIDs.
  defp search_then_fetch([]), do: {:ok, []}

  defp search_then_fetch([term | rest]) do
    case Client.esearch(term, retmax: @max_results) do
      {:ok, [], _count, _raw} -> search_then_fetch(rest)
      {:ok, pmids, _count, _raw} -> fetch(pmids)
      {:error, _reason} -> {:error, :unavailable}
    end
  end

  defp fetch(pmids) do
    case Client.efetch(pmids) do
      {:ok, articles, _raw} ->
        by_pmid = Map.new(articles, &{&1.pmid, &1})

        # efetch does not promise esearch's order; keep PubMed's ranking.
        {:ok,
         pmids
         |> Enum.flat_map(&List.wrap(Map.get(by_pmid, &1)))
         |> Enum.map(&Map.take(&1, [:pmid, :title, :journal, :publication_date, :authors, :doi]))}

      {:error, _reason} ->
        {:error, :unavailable}
    end
  end

  # Every word must be in the title. Punctuation (quotes, brackets, colons…)
  # would break the PubMed query syntax and the words AND/OR/NOT would be read as
  # operators, so both are dropped; a pasted full title still matches.
  @operators ~w(and or not)

  defp title_term(text) do
    text
    |> String.replace(~r/[^\p{L}\p{N}\-\s]/u, " ")
    |> String.split(~r/\s+/, trim: true)
    |> Enum.reject(&(String.downcase(&1) in @operators))
    |> case do
      [] -> text
      words -> Enum.map_join(words, " AND ", &"#{&1}[ti]")
    end
  end
end
