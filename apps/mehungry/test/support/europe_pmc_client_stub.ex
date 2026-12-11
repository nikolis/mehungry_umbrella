defmodule Mehungry.Literature.EuropePmcClientStub do
  @moduledoc """
  Europe PMC stub for the research library (`:europepmc_client`). Fixed answers
  by PMID:

    * `70001` — Open Access, CC BY, `PMC70001`, with a small JATS full text;
    * `70002` — Open Access but CC BY-NC (reuse not allowed);
    * `70003` — not Open Access, no licence;
    * `70004` — lookup fails;
    * `70005` — CC BY per the lookup, but the article's own JATS says CC BY-NC.

  Install with `Mehungry.Literature.EuropePmcClientStub.install/0` in a
  non-async test.
  """
  @behaviour Mehungry.Literature.FullTextIntegrity.ClientBehaviour

  @doc "Point `:europepmc_client` at this stub for the current test."
  def install do
    prev = Application.get_env(:mehungry, :europepmc_client)
    Application.put_env(:mehungry, :europepmc_client, __MODULE__)

    ExUnit.Callbacks.on_exit(fn ->
      if prev,
        do: Application.put_env(:mehungry, :europepmc_client, prev),
        else: Application.delete_env(:mehungry, :europepmc_client)
    end)
  end

  @impl true
  def lookup("70001"), do: {:ok, %{oa?: true, license: "cc by", pmcid: "PMC70001"}}
  def lookup("70002"), do: {:ok, %{oa?: true, license: "cc by-nc", pmcid: "PMC70002"}}
  def lookup("70003"), do: {:ok, %{oa?: false, license: nil, pmcid: nil}}
  def lookup("70004"), do: {:error, :timeout}
  def lookup("70005"), do: {:ok, %{oa?: true, license: "cc by", pmcid: "PMC70005"}}
  def lookup(_other), do: {:ok, %{oa?: false, license: nil, pmcid: nil}}

  @impl true
  def full_text_xml("PMC70001"), do: {:ok, jats("http://creativecommons.org/licenses/by/4.0/")}

  def full_text_xml("PMC70005"),
    do: {:ok, jats("http://creativecommons.org/licenses/by-nc/4.0/")}

  def full_text_xml(_), do: {:error, :not_found}

  @doc "A small JATS article under the given licence URL."
  def jats(licence_url) do
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE article PUBLIC "-//NLM//DTD JATS (Z39.96) Journal Archiving and Interchange DTD v1.2 20190208//EN" "JATS-archivearticle1.dtd">
    <article xmlns:xlink="http://www.w3.org/1999/xlink" xmlns:ali="http://www.niso.org/schemas/ali/1.0/">
      <front>
        <article-meta>
          <permissions>
            <license license-type="open-access" xlink:href="#{licence_url}">
              <license-p>This article is distributed under the terms of the licence.</license-p>
            </license>
          </permissions>
          <abstract>
            <p>Olive oil <italic>polyphenols</italic> lowered fasting glucose.</p>
          </abstract>
        </article-meta>
      </front>
      <body>
        <sec id="s1">
          <title>Introduction</title>
          <p>Type 2 diabetes is common <xref ref-type="bibr" rid="B1">[1]</xref>.</p>
          <p>Diet matters.</p>
        </sec>
        <sec id="s2">
          <title>Methods</title>
          <sec id="s2a">
            <title>Participants</title>
            <p>We enrolled 120 adults.</p>
            <list>
              <list-item><p>Aged 40 to 70</p></list-item>
              <list-item><p>HbA1c over 6.5%</p></list-item>
            </list>
          </sec>
        </sec>
      </body>
    </article>
    """
  end
end
