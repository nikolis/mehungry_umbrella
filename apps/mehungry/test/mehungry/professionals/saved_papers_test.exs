defmodule Mehungry.Professionals.SavedPapersTest do
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.Literature
  alias Mehungry.Health.Condition
  alias Mehungry.Professionals.{ResearchNotes, SavedPapers}

  setup do
    user = user_fixture()
    {:ok, study} = Literature.upsert_study(%{pmid: 81_001, title: "Fibre and gout"})
    {:ok, other_study} = Literature.upsert_study(%{pmid: 81_002, title: "Cherries"})
    gout = Repo.insert!(%Condition{name: "Gout", category: "Musculoskeletal"})
    t2d = Repo.insert!(%Condition{name: "Type 2 Diabetes", category: "Metabolic"})
    %{user: user, study: study, other_study: other_study, gout: gout, t2d: t2d}
  end

  test "save is idempotent and unsave keeps the notes", %{user: user, study: study} do
    {:ok, a} = SavedPapers.save(user.id, study.id)
    {:ok, b} = SavedPapers.save(user.id, study.id)
    assert a.id == b.id
    assert SavedPapers.saved?(user.id, study.id)

    {:ok, _} =
      ResearchNotes.create_custom(user.id, %{study_id: study.id, body: "Read the methods."})

    assert {:ok, 1} = SavedPapers.unsave(user.id, study.id)
    refute SavedPapers.saved?(user.id, study.id)
    assert [_] = ResearchNotes.list_for_user_and_study(user.id, study.id)
  end

  test "everything is per user", %{user: user, study: study} do
    other = user_fixture()
    {:ok, _} = SavedPapers.save(other.id, study.id)

    refute SavedPapers.saved?(user.id, study.id)
    assert SavedPapers.list_for_user(user.id) == []
    assert {:ok, 0} = SavedPapers.unsave(user.id, study.id)
    assert SavedPapers.saved?(other.id, study.id)
  end

  test "list_for_user: newest first, with note counts", %{
    user: user,
    study: study,
    other_study: other_study
  } do
    {:ok, _} = SavedPapers.save(user.id, study.id)
    {:ok, _} = SavedPapers.save(user.id, other_study.id)
    {:ok, _} = ResearchNotes.create_custom(user.id, %{study_id: study.id, body: "one"})
    {:ok, _} = ResearchNotes.create_custom(user.id, %{study_id: study.id, body: "two"})

    assert [
             %{saved: %{study_id: first}, note_count: 0},
             %{saved: %{study_id: second}, note_count: 2}
           ] =
             SavedPapers.list_for_user(user.id)

    assert {first, second} == {other_study.id, study.id}
  end

  test "set_conditions saves the paper, replaces tags and ignores unknown ids", %{
    user: user,
    study: study,
    gout: gout,
    t2d: t2d
  } do
    {:ok, saved} = SavedPapers.set_conditions(user.id, study.id, [gout.id, "#{t2d.id}", "x", -1])

    assert saved |> Map.get(:conditions) |> Enum.map(& &1.id) |> Enum.sort() ==
             Enum.sort([gout.id, t2d.id])

    {:ok, saved} = SavedPapers.set_conditions(user.id, study.id, [t2d.id])
    assert Enum.map(saved.conditions, & &1.id) == [t2d.id]
  end

  test "list_for_user_and_conditions groups tagged papers by condition", %{
    user: user,
    study: study,
    other_study: other_study,
    gout: gout,
    t2d: t2d
  } do
    {:ok, _} = SavedPapers.set_conditions(user.id, study.id, [gout.id, t2d.id])
    {:ok, _} = SavedPapers.set_conditions(user.id, other_study.id, [gout.id])
    {:ok, _} = SavedPapers.set_conditions(user_fixture().id, study.id, [t2d.id])

    grouped = SavedPapers.list_for_user_and_conditions(user.id, [gout.id, t2d.id])

    assert grouped[gout.id] |> Enum.map(& &1.study.title) |> Enum.sort() == [
             "Cherries",
             "Fibre and gout"
           ]

    assert [%{study: %{title: "Fibre and gout"}}] = grouped[t2d.id]
    assert SavedPapers.list_for_user_and_conditions(user.id, []) == %{}
  end

  test "saved_pmids / saved_study_ids", %{user: user, study: study, other_study: other_study} do
    {:ok, _} = SavedPapers.save(user.id, study.id)
    assert SavedPapers.saved_pmids(user.id, [81_001, 81_002]) == MapSet.new([81_001])

    assert SavedPapers.saved_study_ids(user.id, [study.id, other_study.id]) ==
             MapSet.new([study.id])
  end
end
