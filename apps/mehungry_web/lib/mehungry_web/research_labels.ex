defmodule MehungryWeb.ResearchLabels do
  @moduledoc """
  Research labels in the page's language. The core names research types
  (`Mehungry.Literature.ResearchType.label/1`) and licences
  (`Mehungry.Literature.License.display_name/1`) in English only — it has no
  Gettext backend — so every web surface goes through here.
  """
  use Gettext, backend: MehungryWeb.Gettext

  alias Mehungry.Literature.License

  @doc "A research-type bucket's name (\"Randomized & controlled trials\")."
  def research_type(:systematic_review), do: gettext("Systematic reviews & meta-analyses")
  def research_type(:controlled_trial), do: gettext("Randomized & controlled trials")
  def research_type(:cohort), do: gettext("Cohort studies")
  def research_type(:case_control), do: gettext("Case-control studies")
  def research_type(:cross_sectional), do: gettext("Cross-sectional & observational")
  def research_type(:case_report), do: gettext("Case reports & series")
  def research_type(:guideline_review), do: gettext("Guidelines & reviews")
  def research_type(:preclinical_other), do: gettext("Preclinical & other")
  def research_type(:unknown), do: gettext("Unclassified")
  def research_type(key), do: Mehungry.Literature.ResearchType.label(key)

  @doc """
  A licence's name. The CC codes are names in every language; the rest is
  translated.
  """
  def licence("cc0"), do: gettext("CC0 (public domain)")
  def licence("other"), do: gettext("Other license")

  def licence(code) when code in ~w(cc-by cc-by-sa cc-by-nc cc-by-nc-sa cc-by-nd cc-by-nc-nd),
    do: License.display_name(code)

  def licence(_), do: gettext("License unknown")
end
