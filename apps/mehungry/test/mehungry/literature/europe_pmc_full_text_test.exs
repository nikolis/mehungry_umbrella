defmodule Mehungry.Literature.EuropePmcFullTextTest do
  # Not async: the Europe PMC stub is installed through the app env.
  use Mehungry.DataCase, async: false

  alias Mehungry.Literature
  alias Mehungry.Literature.{EuropePmcClientStub, EuropePmcFullText, StudyFullText}

  setup do
    EuropePmcClientStub.install()
    :ok
  end

  defp study(pmid) do
    {:ok, study} = Literature.upsert_study(%{pmid: pmid, title: "Paper #{pmid}"})
    study
  end

  describe "parse/1" do
    test "abstract first, nested sections flattened in order, with levels and offsets" do
      parsed =
        EuropePmcFullText.parse(
          EuropePmcClientStub.jats("https://creativecommons.org/licenses/by/4.0/")
        )

      assert parsed.license == "cc-by"
      assert parsed.license_url == "https://creativecommons.org/licenses/by/4.0/"

      assert Enum.map(parsed.sections, &{&1["title"], &1["level"]}) == [
               {"Abstract", 1},
               {"Introduction", 1},
               {"Methods", 1},
               {"Participants", 2}
             ]

      [abstract, intro, methods, participants] = parsed.sections

      assert [%{"text" => "Olive oil polyphenols lowered fasting glucose."}] =
               abstract["paragraphs"]

      assert Enum.map(intro["paragraphs"], & &1["text"]) == [
               "Type 2 diabetes is common [1] .",
               "Diet matters."
             ] or
               Enum.map(intro["paragraphs"], & &1["text"]) == [
                 "Type 2 diabetes is common [1].",
                 "Diet matters."
               ]

      # A heading with only subsections is kept as a heading.
      assert methods["paragraphs"] == []

      assert Enum.map(participants["paragraphs"], & &1["text"]) ==
               ["We enrolled 120 adults.", "• Aged 40 to 70", "• HbA1c over 6.5%"]

      # Ids are unique and every offset points at its own text in the body.
      paragraphs = Enum.flat_map(parsed.sections, & &1["paragraphs"])

      assert paragraphs |> Enum.map(& &1["paragraph_id"]) |> Enum.uniq() |> length() ==
               length(paragraphs)

      for p <- paragraphs do
        assert String.slice(parsed.body, p["start_char"], p["end_char"] - p["start_char"]) ==
                 p["text"]
      end
    end

    test "garbage gives no sections instead of raising" do
      assert %{sections: []} = EuropePmcFullText.parse("not xml at all <<<")
    end
  end

  describe "ensure/1" do
    test "a CC BY paper: the full text is stored, verified and displayable" do
      study = study(70_001)

      assert {:ok, %StudyFullText{} = ft} = EuropePmcFullText.ensure(study)
      assert ft.source == "europepmc"
      assert ft.license == "cc-by"
      assert ft.pmcid == "PMC70001"
      assert ft.full_text_displayable
      assert ft.integrity_status == "verified"

      # The reader can serve it.
      assert %{sections: [_ | _]} = Literature.full_text_for_reader(study.id)

      # Idempotent: no second fetch, same row.
      assert {:ok, %StudyFullText{id: id}} = EuropePmcFullText.ensure(study)
      assert id == ft.id
    end

    test "a CC BY-NC paper: nothing is stored" do
      study = study(70_002)
      assert {:not_allowed, "cc-by-nc"} = EuropePmcFullText.ensure(study)
      refute Repo.get_by(StudyFullText, study_id: study.id)
    end

    test "a paper outside Open Access: nothing is stored" do
      study = study(70_003)
      assert {:not_allowed, "unknown"} = EuropePmcFullText.ensure(study)
      refute Repo.get_by(StudyFullText, study_id: study.id)
    end

    test "the article's own licence wins when it is stricter than the lookup" do
      study = study(70_005)
      assert {:not_allowed, "cc-by-nc"} = EuropePmcFullText.ensure(study)
      refute Repo.get_by(StudyFullText, study_id: study.id)
    end

    test "Europe PMC unreachable: an error, nothing stored" do
      study = study(70_004)
      assert {:error, :unavailable} = EuropePmcFullText.ensure(study)
      refute Repo.get_by(StudyFullText, study_id: study.id)
    end

    test "an existing displayable row is never overwritten" do
      study = study(70_001)

      existing =
        %StudyFullText{}
        |> StudyFullText.changeset(%{
          study_id: study.id,
          body: "Legacy text",
          sections: [
            %{
              "section_id" => "a",
              "paragraphs" => [%{"paragraph_id" => "a", "text" => "Legacy text"}]
            }
          ],
          license: "cc-by",
          full_text_displayable: true,
          integrity_status: "verified",
          source: "mehungry_extractor"
        })
        |> Repo.insert!()

      assert {:ok, %StudyFullText{id: id, body: "Legacy text"}} = EuropePmcFullText.ensure(study)
      assert id == existing.id
    end
  end

  describe "access/1" do
    test "reports the licence and whether reuse is allowed" do
      assert %{allowed?: true, full_text?: false, license: "cc-by", checked?: true} =
               EuropePmcFullText.access(study(70_001))

      assert %{allowed?: false, license: "cc-by-nc"} = EuropePmcFullText.access(study(70_002))
      assert %{allowed?: false, checked?: false} = EuropePmcFullText.access(study(70_004))
    end

    test "a stored full text answers without asking Europe PMC" do
      study = study(70_001)
      {:ok, _} = EuropePmcFullText.ensure(study)

      assert %{allowed?: true, full_text?: true, license: "cc-by"} =
               EuropePmcFullText.access(study)
    end
  end
end
