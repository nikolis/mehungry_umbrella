defmodule Mehungry.Professionals.OneClientFileTest do
  @moduledoc """
  Worklist 6-N: one client file per nutritionist + client. The migration merges
  existing duplicates into the newest file; the unique index stops new ones;
  the CSV import adds to an existing file instead of creating a second.
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.Professionals

  alias Mehungry.Professionals.{
    ClientCondition,
    ClientFoodPreferenceNote,
    ConsultationNote,
    ProfessionalClient
  }

  alias Mehungry.Professionals.DietaryHistory.Importer
  alias Mehungry.Repo

  Code.require_file(
    "../../../priv/repo/migrations/20261210090000_one_client_file_per_client.exs",
    __DIR__
  )

  @migration Mehungry.Repo.Migrations.OneClientFilePerClient

  setup do
    %{pro: user_fixture(), client: user_fixture()}
  end

  defp file!(pro, client, attrs, inserted_at) do
    %ProfessionalClient{professional_id: pro.id, user_id: client.id, full_name: "Maria"}
    |> struct(attrs)
    |> Map.put(:inserted_at, inserted_at)
    |> Map.put(:updated_at, inserted_at)
    |> Repo.insert!()
  end

  test "the migration merges duplicates into the newest file", %{pro: pro, client: client} do
    # The index this migration creates is already there; take it away inside
    # the test's transaction to recreate the state production had.
    Repo.query!("DROP INDEX professional_clients_professional_id_user_id_index")

    older =
      file!(
        pro,
        client,
        %{phone: "6900000000", allergens: ["milk"], allergy_notes: "kiwi"},
        ~N[2026-10-25 12:22:54]
      )

    newer =
      file!(
        pro,
        client,
        %{allergens: ["peanuts"], allergy_notes: "anaphylaxis"},
        ~N[2026-10-25 12:28:27]
      )

    {:ok, condition} = Mehungry.Health.create_condition(%{name: "IBS #{System.unique_integer()}"})
    Repo.insert!(%ClientCondition{professional_client_id: older.id, condition_id: condition.id})
    Repo.insert!(%ClientCondition{professional_client_id: newer.id, condition_id: condition.id})

    Repo.insert!(%ConsultationNote{
      professional_client_id: older.id,
      visit_number: 1,
      visit_date: ~D[2026-10-26]
    })

    Repo.insert!(%ConsultationNote{
      professional_client_id: newer.id,
      visit_number: 2,
      visit_date: ~D[2026-11-02]
    })

    Repo.insert!(%ClientFoodPreferenceNote{
      professional_client_id: older.id,
      professional_id: pro.id,
      kind: "note",
      text: "no coriander"
    })

    for statement <- @migration.statements(), do: Repo.query!(statement)

    assert [kept] = Repo.all(from c in ProfessionalClient, where: c.user_id == ^client.id)
    assert kept.id == newer.id
    assert kept.phone == "6900000000"
    assert Enum.sort(kept.allergens) == ["milk", "peanuts"]
    assert kept.allergy_notes == "anaphylaxis; kiwi"

    assert length(Professionals.list_consultation_notes(kept.id)) == 2

    assert [_one] =
             Repo.all(from c in ClientCondition, where: c.professional_client_id == ^kept.id)

    assert [%{text: "no coriander"}] =
             Repo.all(
               from n in ClientFoodPreferenceNote, where: n.professional_client_id == ^kept.id
             )
  end

  test "a second file for the same client is refused", %{pro: pro, client: client} do
    {:ok, _} =
      Professionals.create_client_record(%{
        professional_id: pro.id,
        user_id: client.id,
        full_name: "A"
      })

    assert {:error, changeset} =
             Professionals.create_client_record(%{
               professional_id: pro.id,
               user_id: client.id,
               full_name: "B"
             })

    assert {_, [constraint: :unique] ++ _} = changeset.errors[:professional_id]
  end

  test "ensure_client_record returns the one file, however often it's called", %{
    pro: pro,
    client: client
  } do
    {:ok, a} = Professionals.ensure_client_record(pro.id, client)
    {:ok, b} = Professionals.ensure_client_record(pro.id, client)
    assert a.id == b.id
  end

  test "a CSV import adds to the existing file, filling only empty fields", %{
    pro: pro,
    client: client
  } do
    {:ok, existing} =
      Professionals.create_client_record(%{
        professional_id: pro.id,
        user_id: client.id,
        full_name: "Typed by hand"
      })

    content = File.read!(Path.expand("../../fixtures/dietary_history_sample.csv", __DIR__))

    assert {:ok, %{client: imported, notes_count: 15}} =
             Importer.import_csv(pro.id, content, user_id: client.id)

    assert imported.id == existing.id
    assert imported.full_name == "Typed by hand"
    assert [_] = Professionals.list_client_records(pro.id)
    assert length(Professionals.list_consultation_notes(existing.id)) == 15
  end
end
