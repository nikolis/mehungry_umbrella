defmodule Mehungry.Professionals.PastClientsTest do
  @moduledoc "Past clients (worklist P2-04): files kept read-only after a disconnect."
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.{Notifications, Professionals, Repo}
  alias Mehungry.Professionals.{ProfessionalClient, TutorClientAssignment}

  setup do
    nutritionist = user_fixture()
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client.id,
        full_name: "Eleni P"
      })

    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        visit_date: ~D[2026-11-02],
        weight_kg: 70.0,
        body: "Started low-FODMAP."
      })

    %{nutritionist: nutritionist, client: client, record: record}
  end

  test "a current client is not past", %{nutritionist: n, record: record} do
    assert Professionals.list_past_clients(n.id) == []
    refute Professionals.past_client?(record)
    assert {:error, :current_client} = Professionals.delete_past_client_record(n.id, record.id)
  end

  test "the nutritionist removing a client keeps the file as past", %{
    nutritionist: n,
    client: c,
    record: record
  } do
    {:ok, _} = Professionals.remove_client(n.id, c.id)

    assert [%ProfessionalClient{id: id, archived_at: %DateTime{}, last_visit: ~D[2026-11-02]}] =
             Professionals.list_past_clients(n.id)

    assert id == record.id
    assert Professionals.past_client?(Repo.reload!(record))
  end

  test "the client disconnecting keeps the file as past too", %{nutritionist: n, client: c} do
    {:ok, _} = Professionals.unassign_nutritionist(c.id)

    assert [%{full_name: "Eleni P"}] = Professionals.list_past_clients(n.id)
    assert [%{nutritionist_name: _}] = Professionals.past_files_for_client(c.id)
  end

  test "reconnecting makes the file current again", %{nutritionist: n, client: c} do
    {:ok, _} = Professionals.remove_client(n.id, c.id)
    Repo.insert!(%TutorClientAssignment{professional_id: n.id, client_id: c.id})

    assert Professionals.list_past_clients(n.id) == []
    assert Professionals.past_files_for_client(c.id) == []
  end

  test "a past client's file can be deleted, with its visits", %{
    nutritionist: n,
    client: c,
    record: record
  } do
    {:ok, _} = Professionals.remove_client(n.id, c.id)
    assert {:ok, _} = Professionals.delete_past_client_record(n.id, record.id)
    assert Professionals.list_consultation_notes(record.id) == []
    assert Professionals.list_past_clients(n.id) == []

    other = user_fixture()
    assert {:error, :not_found} = Professionals.delete_past_client_record(other.id, record.id)
  end

  test "the client can export the file", %{client: c, record: record} do
    export = Professionals.client_record_export(c.id, record.id)

    assert export.file.full_name == "Eleni P"
    assert [%{body: "Started low-FODMAP.", weight_kg: 70.0}] = export.visits
    assert Jason.encode!(export)

    assert Professionals.client_record_export(user_fixture().id, record.id) == nil
  end

  test "a past client asks for deletion once; the nutritionist is told", %{
    nutritionist: n,
    client: c,
    record: record
  } do
    assert {:error, :not_found} = Professionals.request_record_deletion(c.id, record.id)

    {:ok, _} = Professionals.unassign_nutritionist(c.id)

    assert {:ok, %{deletion_requested_at: %DateTime{} = at}} =
             Professionals.request_record_deletion(c.id, record.id)

    assert {:ok, %{deletion_requested_at: ^at}} =
             Professionals.request_record_deletion(c.id, record.id)

    assert [%{type: "record_deletion_requested", actor_id: actor}] =
             Notifications.list(n.id) |> Enum.filter(&(&1.type == "record_deletion_requested"))

    assert actor == c.id
  end
end
