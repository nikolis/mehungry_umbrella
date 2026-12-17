defmodule Mehungry.Professionals.ResearchNotesTest do
  use Mehungry.DataCase, async: true

  alias Mehungry.Literature
  alias Mehungry.Professionals.ResearchNotes

  setup do
    user = Mehungry.AccountsFixtures.user_fixture()
    {:ok, condition} = Mehungry.Health.create_condition(%{name: "Gout"})
    {:ok, study} = Literature.upsert_study(%{pmid: 77_001, title: "Cherries and urate"})
    %{user: user, condition: condition, study: study}
  end

  defp suggested_attrs(condition, study) do
    %{
      condition_id: condition.id,
      study_id: study.id,
      claim_id: "c1",
      body: "Cherries — lower — Urate (positive)",
      section_id: "sec-a",
      paragraph_id: "par-a",
      quoted_text: "cherry intake lowered urate"
    }
  end

  test "save_suggested persists a note and is idempotent", %{
    user: user,
    condition: condition,
    study: study
  } do
    attrs = suggested_attrs(condition, study)

    assert {:ok, note} = ResearchNotes.save_suggested(user.id, attrs)
    assert note.kind == "suggested"
    assert note.user_id == user.id
    assert note.paragraph_id == "par-a"
    assert note.quoted_text == "cherry intake lowered urate"

    # Re-saving the same claim returns the existing row (no duplicate, no error).
    assert {:ok, same} = ResearchNotes.save_suggested(user.id, attrs)
    assert same.id == note.id
    assert [_only] = ResearchNotes.list_for_user(user.id)
  end

  test "saved_claim_keys reflects saved suggestions as {study_id, claim_id}", %{
    user: user,
    condition: condition,
    study: study
  } do
    assert ResearchNotes.saved_claim_keys(user.id, condition.id) == MapSet.new()

    {:ok, _} = ResearchNotes.save_suggested(user.id, suggested_attrs(condition, study))

    keys = ResearchNotes.saved_claim_keys(user.id, condition.id)
    assert MapSet.member?(keys, {study.id, "c1"})
  end

  test "delete_suggested removes it and clears the saved key", %{
    user: user,
    condition: condition,
    study: study
  } do
    {:ok, _} = ResearchNotes.save_suggested(user.id, suggested_attrs(condition, study))

    assert {:ok, 1} = ResearchNotes.delete_suggested(user.id, study.id, "c1")
    assert ResearchNotes.saved_claim_keys(user.id, condition.id) == MapSet.new()
    assert ResearchNotes.list_for_user(user.id) == []
  end

  test "create_custom stores a free-text note without a claim", %{
    user: user,
    condition: condition,
    study: study
  } do
    assert {:ok, note} =
             ResearchNotes.create_custom(user.id, %{
               condition_id: condition.id,
               study_id: study.id,
               body: "Ask client about cherry supplements."
             })

    assert note.kind == "custom"
    assert is_nil(note.claim_id)
    assert note.body =~ "cherry supplements"
  end

  test "notes are private per user", %{user: user, condition: condition, study: study} do
    other = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = ResearchNotes.save_suggested(user.id, suggested_attrs(condition, study))

    assert ResearchNotes.list_for_user(other.id) == []
    assert ResearchNotes.saved_claim_keys(other.id, condition.id) == MapSet.new()
  end

  test "delete_note is ownership-scoped", %{user: user, condition: condition, study: study} do
    other = Mehungry.AccountsFixtures.user_fixture()
    {:ok, note} = ResearchNotes.save_suggested(user.id, suggested_attrs(condition, study))

    # Another user can't delete it.
    assert {:ok, 0} = ResearchNotes.delete_note(other.id, note.id)
    assert [_still_there] = ResearchNotes.list_for_user(user.id)

    assert {:ok, 1} = ResearchNotes.delete_note(user.id, note.id)
    assert ResearchNotes.list_for_user(user.id) == []
  end

  describe "create_paper_note/3 (the in-app paper page + the browser extension)" do
    alias Mehungry.Professionals.SavedPapers

    test "writes the note, keeps the paper, and caps the text", %{user: user, study: study} do
      refute SavedPapers.saved?(user.id, study.id)

      assert {:ok, note} =
               ResearchNotes.create_paper_note(user.id, study.id, %{
                 body: "  " <> String.duplicate("a", 5000),
                 quoted_text: String.duplicate("q", 3000),
                 details:
                   ResearchNotes.page_anchor_details(%{
                     page_url: "https://pubmed.ncbi.nlm.nih.gov/77001/",
                     prefix: String.duplicate("p", 500),
                     suffix: "after"
                   })
               })

      assert note.kind == "custom"
      assert String.length(note.body) == ResearchNotes.max_note_length()
      assert String.length(note.quoted_text) == ResearchNotes.max_passage_length()
      assert is_nil(note.condition_id)

      assert %{"source" => "extension", "suffix" => "after", "prefix" => prefix} = note.details
      assert String.length(prefix) == 200
      assert ResearchNotes.page_url(note) == "https://pubmed.ncbi.nlm.nih.gov/77001/"
      assert SavedPapers.saved?(user.id, study.id)
    end

    test "is filed under the paper's condition when it has exactly one", %{
      user: user,
      study: study,
      condition: condition
    } do
      {:ok, _} = SavedPapers.set_conditions(user.id, study.id, [condition.id])
      assert {:ok, note} = ResearchNotes.create_paper_note(user.id, study.id, %{body: "one"})
      assert note.condition_id == condition.id

      {:ok, other} = Mehungry.Health.create_condition(%{name: "Hyperuricaemia"})
      {:ok, _} = SavedPapers.set_conditions(user.id, study.id, [condition.id, other.id])
      assert {:ok, note} = ResearchNotes.create_paper_note(user.id, study.id, %{body: "two"})
      assert is_nil(note.condition_id)
    end

    test "an empty note is refused and saves nothing", %{user: user, study: study} do
      assert {:error, :blank} = ResearchNotes.create_paper_note(user.id, study.id, %{body: "  "})
      assert {:error, :blank} = ResearchNotes.create_paper_note(user.id, study.id, %{})
      refute SavedPapers.saved?(user.id, study.id)
    end

    test "only an http(s) page address is kept" do
      assert ResearchNotes.page_anchor_details(%{page_url: "javascript:alert(1)"}) ==
               %{"source" => "extension"}

      assert ResearchNotes.page_anchor_details(%{page_url: "/relative"}) ==
               %{"source" => "extension"}

      refute ResearchNotes.page_url(%Mehungry.Professionals.ResearchNote{
               details: %{"page_url" => "javascript:alert(1)"}
             })
    end
  end

  describe "update_note_body/3" do
    test "changes the owner's note only", %{user: user, study: study} do
      other = Mehungry.AccountsFixtures.user_fixture()
      {:ok, note} = ResearchNotes.create_custom(user.id, %{study_id: study.id, body: "first"})

      assert {:error, :not_found} = ResearchNotes.update_note_body(other.id, note.id, "theirs")
      assert {:error, :blank} = ResearchNotes.update_note_body(user.id, note.id, " ")
      assert {:ok, updated} = ResearchNotes.update_note_body(user.id, note.id, " second ")
      assert updated.body == "second"
    end
  end
end
