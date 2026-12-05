defmodule Mehungry.Health.RegistryCleanupTest do
  @moduledoc "The condition-registry tidy-up (worklist P2-06)."
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures

  alias Mehungry.{Health, Professionals, Repo}
  alias Mehungry.Health.{Condition, RegistryCleanup}

  defp condition(name, category \\ "Digestive"),
    do: Repo.insert!(%Condition{name: name, category: category})

  defp client_record do
    pro = user_fixture()
    client = user_fixture()

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: pro.id,
        user_id: client.id,
        full_name: "Client"
      })

    record
  end

  test "a dry run reports and changes nothing" do
    condition("IBS", "gastrointestinal")
    condition("Irritable Bowel Syndrome")

    report = RegistryCleanup.run()
    assert report.dry_run
    assert %{canonical: "Irritable Bowel Syndrome", present: [_, "IBS"]} = hd(report.merges)
    assert Repo.get_by(Condition, name: "IBS")
  end

  test "an alias folds into its canonical condition, references and all" do
    ibs = condition("IBS", "gastrointestinal")
    canonical = condition("Irritable Bowel Syndrome")
    record = client_record()
    both = client_record()

    {:ok, _} = Professionals.add_client_condition(record.id, ibs.id)
    # Already linked to both: the duplicate link is dropped, not an error.
    {:ok, _} = Professionals.add_client_condition(both.id, ibs.id)
    {:ok, _} = Professionals.add_client_condition(both.id, canonical.id)

    RegistryCleanup.run(dry_run: false, seed: false)

    refute Repo.get_by(Condition, name: "IBS")
    assert [%{id: id}] = Professionals.list_client_conditions(record.id)
    assert id == canonical.id
    assert [%{id: ^id}] = Professionals.list_client_conditions(both.id)
  end

  test "with only an alias present, it is renamed to the canonical name" do
    renal = condition("Renal Calculi", "Renal")
    RegistryCleanup.run(dry_run: false, seed: false)
    assert Repo.get!(Condition, renal.id).name == "Kidney Stones"
  end

  test "categories and lower-case names are fixed; test rows go" do
    c = condition("chronic inflammation", "bowel")
    t = condition("Worker E2E 4294", nil)
    record = client_record()
    {:ok, _} = Professionals.add_client_condition(record.id, t.id)

    RegistryCleanup.run(dry_run: false, seed: false)

    fixed = Repo.get!(Condition, c.id)
    assert fixed.name == "Chronic inflammation"
    assert fixed.category == "Digestive"
    refute Repo.get(Condition, t.id)
    assert Professionals.list_client_conditions(record.id) == []
  end

  test "the client picker leaves diets out and the seed carries ICD-10 codes" do
    condition("Mediterranean Diet", "dietary_pattern")
    condition("Gout", "Musculoskeletal")

    names = Enum.map(Health.list_client_conditions_options(), & &1.name)
    assert "Gout" in names
    refute "Mediterranean Diet" in names

    {:ok, _} = Health.ConditionSeeder.seed()
    assert Repo.get_by!(Condition, name: "Irritable Bowel Syndrome").icd10_code == "K58"
    assert Repo.get_by!(Condition, name: "Kidney Stones").icd10_code == "N20.0"
  end
end
