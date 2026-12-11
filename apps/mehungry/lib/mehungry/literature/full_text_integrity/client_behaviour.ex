defmodule Mehungry.Literature.FullTextIntegrity.ClientBehaviour do
  @moduledoc """
  The seam `Mehungry.Literature.FullTextIntegrity` resolves a PMID's PMC Open Access
  status + license through (config key `:europepmc_client`). Stubbed in tests.
  """

  @doc """
  Resolve a PMID. Returns `{:ok, %{oa?: boolean, license: String.t() | nil,
  license_url: String.t() | nil, pmcid: String.t() | nil}}` or `{:error, reason}`.
  """
  @callback lookup(pmid :: String.t()) ::
              {:ok, %{optional(atom()) => any()}} | {:error, term()}

  @doc """
  The JATS full-text XML of an Open Access article by PMCID (`"PMC1234567"`).
  Returns `{:ok, xml}`, `{:error, :not_found}` or `{:error, reason}`. Used by
  `Mehungry.Literature.EuropePmcFullText`, and only for reusable licences.
  """
  @callback full_text_xml(pmcid :: String.t()) :: {:ok, String.t()} | {:error, term()}

  @optional_callbacks full_text_xml: 1
end
