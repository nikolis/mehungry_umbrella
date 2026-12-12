defmodule MehungryWeb.ResearchLabelsTest do
  @moduledoc """
  Research types and licence names in the page's language (the Greek workspace
  showed "License unknown" and the research-type groups in English; found by
  the workspace tutorials, 2026-12-12).
  """
  use ExUnit.Case, async: true

  alias MehungryWeb.ResearchLabels

  defp in_greek(fun), do: Gettext.with_locale(MehungryWeb.Gettext, "el", fun)

  test "research types" do
    assert ResearchLabels.research_type(:controlled_trial) == "Randomized & controlled trials"

    assert in_greek(fn -> ResearchLabels.research_type(:controlled_trial) end) ==
             "Τυχαιοποιημένες & ελεγχόμενες δοκιμές"

    assert in_greek(fn -> ResearchLabels.research_type(:unknown) end) == "Χωρίς κατάταξη"
  end

  test "every research type has a Greek name" do
    for {key, _label, _order} <- Mehungry.Literature.ResearchType.buckets() do
      assert in_greek(fn -> ResearchLabels.research_type(key) end) =~ ~r/\p{Greek}/u,
             "#{key} is not translated"
    end
  end

  test "licences: CC codes as they are, the rest translated" do
    assert in_greek(fn -> ResearchLabels.licence("cc-by") end) == "CC BY"
    assert in_greek(fn -> ResearchLabels.licence(nil) end) == "Άγνωστη άδεια"
    assert in_greek(fn -> ResearchLabels.licence("other") end) == "Άλλη άδεια"
    assert ResearchLabels.licence(nil) == "License unknown"
  end
end
