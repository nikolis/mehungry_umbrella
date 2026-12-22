defmodule Mehungry.Professionals.ClientCopyTest do
  @moduledoc """
  Outside review D-1/D-2 follow-up: the client's own "Download a copy" of a
  file carries its lab values and its documents (as private 7-day links), and
  never another client's (GDPR Art. 15).
  """
  # async: false — the tests pin the global `:storage_impl` seam.
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo}
  alias Mehungry.Professionals.{ClientAttachments, TutorClientAssignment}

  defmodule StorageSpy do
    def signed_urls(keys, expires_in, opts) do
      send(spy_pid(), {:storage_sign_many, keys, expires_in, Keyword.get(opts, :bucket, :public)})

      case Application.get_env(:mehungry, :client_copy_sign_result) do
        {:error, reason} -> {:error, reason}
        _ -> {:ok, Map.new(keys, &{&1, "https://stub-signed/#{&1}"})}
      end
    end

    defp spy_pid, do: Application.get_env(:mehungry, :client_copy_spy_pid)
  end

  setup do
    prev = Application.get_env(:mehungry, :storage_impl)
    Application.put_env(:mehungry, :storage_impl, StorageSpy)
    Application.put_env(:mehungry, :client_copy_spy_pid, self())

    on_exit(fn ->
      Application.delete_env(:mehungry, :client_copy_spy_pid)
      Application.delete_env(:mehungry, :client_copy_sign_result)

      if prev,
        do: Application.put_env(:mehungry, :storage_impl, prev),
        else: Application.delete_env(:mehungry, :storage_impl)
    end)

    pro = user_fixture()
    %{pro: pro} |> Map.merge(pair(pro))
  end

  defp pair(pro) do
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    %{client: client, record: record}
  end

  defp add_document(pro, client, record, title) do
    {:ok, doc} =
      Professionals.create_client_attachment(pro.id, record, %{
        title: title,
        kind: "lab_result",
        document_date: ~D[2026-03-02],
        storage_key:
          ClientAttachments.key_prefix(pro.id, client.id) <>
            "#{System.unique_integer([:positive])}.pdf",
        content_type: "application/pdf",
        byte_size: 120_000
      })

    doc
  end

  defp add_labs(pro, record, values, extra \\ %{}) do
    {:ok, saved} =
      Professionals.create_client_lab_values(
        pro.id,
        record,
        Map.merge(%{"measured_on" => "2026-03-02", "values" => values}, extra)
      )

    saved
  end

  test "the copy has the file's lab values, with their visit", ctx do
    {:ok, note} =
      Professionals.create_consultation_note(%{
        professional_client_id: ctx.record.id,
        visit_number: 2,
        visit_date: ~D[2026-03-05]
      })

    add_labs(ctx.pro, ctx.record, %{"hba1c" => "6,1"}, %{
      "measured_on" => "2026-03-05",
      "consultation_note_id" => to_string(note.id)
    })

    add_labs(ctx.pro, ctx.record, %{"ferritin" => "40"})

    copy = Professionals.client_record_export(ctx.client.id, ctx.record.id)

    assert [hba1c, ferritin] = copy.lab_values

    assert %{
             marker: "hba1c",
             value: 6.1,
             unit: "%",
             measured_on: ~D[2026-03-05],
             visit_number: 2,
             visit_date: ~D[2026-03-05],
             recorded_at: %DateTime{}
           } = hba1c

    assert %{marker: "ferritin", visit_number: nil, visit_date: nil} = ferritin
    refute Map.has_key?(hba1c, :id)
    refute Map.has_key?(hba1c, :consultation_note_id)
    assert Jason.encode!(copy)
  end

  test "the copy has the file's documents as private 7-day links", ctx do
    doc = add_document(ctx.pro, ctx.client, ctx.record, "Blood test March")

    copy = Professionals.client_record_export(ctx.client.id, ctx.record.id)

    assert_received {:storage_sign_many, [key], 604_800, :private}
    assert key == doc.storage_key

    assert [entry] = copy.documents

    assert %{
             title: "Blood test March",
             kind: "lab_result",
             document_date: ~D[2026-03-02],
             content_type: "application/pdf",
             byte_size: 120_000
           } = entry

    assert entry.uploaded_at == doc.inserted_at
    assert entry.download_url == "https://stub-signed/#{doc.storage_key}"
    refute Map.has_key?(entry, :storage_key)

    seconds = DateTime.diff(copy.documents_links_expire_at, DateTime.utc_now())
    assert_in_delta seconds, 7 * 24 * 3600, 60
    assert Jason.encode!(copy)
  end

  test "never another client's labs or documents, and never for another user", ctx do
    other = pair(ctx.pro)
    add_labs(ctx.pro, other.record, %{"ferritin" => "4321"})
    other_doc = add_document(ctx.pro, other.client, other.record, "Someone else")

    copy = Professionals.client_record_export(ctx.client.id, ctx.record.id)
    assert copy.lab_values == []
    assert copy.documents == []
    refute inspect(copy) =~ "4321"
    refute inspect(copy) =~ other_doc.storage_key

    assert Professionals.client_record_export(other.client.id, ctx.record.id) == nil
    assert Professionals.client_record_export(user_fixture().id, other.record.id) == nil
  end

  test "a file with nothing of either never calls storage", ctx do
    copy = Professionals.client_record_export(ctx.client.id, ctx.record.id)

    assert copy.lab_values == []
    assert copy.documents == []
    assert copy.documents_links_expire_at == nil
    refute_received {:storage_sign_many, _, _, _}
  end

  test "a signing error leaves the link empty; the copy still comes", ctx do
    add_document(ctx.pro, ctx.client, ctx.record, "Referral")
    Application.put_env(:mehungry, :client_copy_sign_result, {:error, :unavailable})

    copy = Professionals.client_record_export(ctx.client.id, ctx.record.id)
    assert [%{title: "Referral", download_url: nil}] = copy.documents
    assert copy.documents_links_expire_at == nil
  end
end
