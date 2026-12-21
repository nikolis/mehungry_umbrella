defmodule Mehungry.Professionals.ClientAttachmentsTest do
  @moduledoc """
  Outside review D-1: documents attached to a client file — kept in the
  private bucket, read by the file's nutritionist only through a 10-minute
  link, added and deleted only for a current client, logged without their
  title, and removed from storage with the file or the account.
  """
  # async: false — the tests pin the global `:storage_impl` seam.
  use Mehungry.DataCase, async: false

  import Ecto.Query, only: [from: 2]
  import Mehungry.AccountsFixtures

  alias Mehungry.{Accounts, Professionals, Repo}

  alias Mehungry.Professionals.{
    ClientAccessEvent,
    ClientAttachment,
    ClientAttachments,
    TutorClientAssignment
  }

  defmodule StorageSpy do
    def delete(key, opts) do
      send(spy_pid(), {:storage_delete, key, Keyword.get(opts, :bucket, :public)})
      {:ok, :deleted}
    end

    def signed_url(key, expires_in, opts) do
      send(spy_pid(), {:storage_sign, key, expires_in, Keyword.get(opts, :bucket, :public)})
      {:ok, "https://stub-signed/#{key}"}
    end

    defp spy_pid, do: Application.get_env(:mehungry, :client_attachments_spy_pid)
  end

  setup do
    prev = Application.get_env(:mehungry, :storage_impl)
    Application.put_env(:mehungry, :storage_impl, StorageSpy)
    Application.put_env(:mehungry, :client_attachments_spy_pid, self())

    on_exit(fn ->
      Application.delete_env(:mehungry, :client_attachments_spy_pid)

      if prev,
        do: Application.put_env(:mehungry, :storage_impl, prev),
        else: Application.delete_env(:mehungry, :storage_impl)
    end)

    pro = user_fixture()
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    Repo.delete_all(ClientAccessEvent)

    %{pro: pro, client: client, record: record}
  end

  defp attrs(ctx, extra \\ %{}) do
    Map.merge(
      %{
        title: "  Blood test March  ",
        kind: "lab_result",
        document_date: ~D[2026-03-02],
        storage_key:
          ClientAttachments.key_prefix(ctx.pro.id, ctx.client.id) <>
            "#{System.unique_integer([:positive])}.pdf",
        content_type: "application/pdf",
        byte_size: 120_000
      },
      extra
    )
  end

  defp add(ctx, extra \\ %{}) do
    {:ok, attachment} =
      Professionals.create_client_attachment(ctx.pro.id, ctx.record, attrs(ctx, extra))

    attachment
  end

  defp events(ctx),
    do:
      Repo.all(
        from(e in ClientAccessEvent,
          where: e.professional_id == ^ctx.pro.id and e.client_id == ^ctx.client.id,
          order_by: [asc: e.id]
        )
      )

  # Another nutritionist with a current client and a file of their own.
  defp other_pair do
    pro = user_fixture()
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    %{pro: pro, client: client, record: record}
  end

  describe "create" do
    test "stores the row with a trimmed title and logs the date only", ctx do
      attachment = add(ctx)

      assert attachment.title == "Blood test March"
      assert attachment.professional_client_id == ctx.record.id
      assert attachment.professional_id == ctx.pro.id

      assert [%{action: "attachment_added", details: details, bucket: nil}] = events(ctx)
      assert details == %{"on" => "2026-03-02"}
      refute inspect(details) =~ "Blood"
    end

    test "rejects a bad kind, type, size, blank title, HEIC and a key outside the pair", ctx do
      bad = [
        %{kind: "x-ray"},
        %{content_type: "text/plain"},
        %{content_type: "image/heic"},
        %{byte_size: 0},
        %{byte_size: 10_000_001},
        %{title: "   "},
        %{title: String.duplicate("a", 201)},
        %{storage_key: "client_files/#{ctx.pro.id}/999999/a.pdf"},
        %{storage_key: "progress_photos/a.pdf"},
        %{
          storage_key: ClientAttachments.key_prefix(ctx.pro.id, ctx.client.id) <> "../../x/a.pdf"
        }
      ]

      for extra <- bad do
        assert {:error, %Ecto.Changeset{}} =
                 Professionals.create_client_attachment(ctx.pro.id, ctx.record, attrs(ctx, extra)),
               "accepted #{inspect(extra)}"
      end

      assert Repo.aggregate(ClientAttachment, :count) == 0
      assert events(ctx) == []
    end

    test "a past client's file and another nutritionist's file are refused", ctx do
      {:ok, _} = Professionals.remove_client(ctx.pro.id, ctx.client.id)
      record = Repo.reload!(ctx.record)

      assert {:error, :not_current} =
               Professionals.create_client_attachment(ctx.pro.id, record, attrs(ctx))

      other = other_pair()

      assert {:error, :not_found} =
               Professionals.create_client_attachment(ctx.pro.id, other.record, attrs(ctx))

      assert Repo.aggregate(ClientAttachment, :count) == 0
    end

    test "content_type_for/1 allows PDFs and the three image types only" do
      assert ClientAttachments.content_type_for("Report.PDF") == "application/pdf"
      assert ClientAttachments.content_type_for("a.jpeg") == "image/jpeg"
      assert ClientAttachments.content_type_for("a.webp") == "image/webp"
      assert ClientAttachments.content_type_for("a.heic") == nil
      assert ClientAttachments.content_type_for("a.txt") == nil
      assert ClientAttachments.content_type_for(nil) == nil
    end
  end

  describe "list, get, open and delete" do
    test "listed newest document date first, undated last", ctx do
      old = add(ctx, %{title: "Old", document_date: ~D[2025-01-01]})
      undated = add(ctx, %{title: "Undated", document_date: nil})
      new = add(ctx, %{title: "New", document_date: ~D[2026-05-01]})

      assert Enum.map(Professionals.list_client_attachments(ctx.pro.id, ctx.record.id), & &1.id) ==
               [new.id, old.id, undated.id]
    end

    test "opening signs a 10-minute private link and logs it once an hour", ctx do
      attachment = add(ctx)
      Repo.delete_all(ClientAccessEvent)

      assert {:ok, url} = Professionals.client_attachment_url(ctx.pro.id, attachment.id)
      assert url == "https://stub-signed/#{attachment.storage_key}"
      assert_received {:storage_sign, key, 600, :private}
      assert key == attachment.storage_key

      assert {:ok, _} = Professionals.client_attachment_url(ctx.pro.id, attachment.id)

      assert [%{action: "attachment_opened", details: %{}}] = events(ctx)
    end

    test "deleting removes the row and the private object, and logs the date", ctx do
      attachment = add(ctx)
      Repo.delete_all(ClientAccessEvent)

      assert {:ok, _} = Professionals.delete_client_attachment(ctx.pro.id, attachment.id)
      assert Repo.get(ClientAttachment, attachment.id) == nil
      assert_received {:storage_delete, key, :private}
      assert key == attachment.storage_key
      assert [%{action: "attachment_deleted", details: %{"on" => "2026-03-02"}}] = events(ctx)
    end

    test "a past client's document can be opened, not deleted", ctx do
      attachment = add(ctx)
      {:ok, _} = Professionals.remove_client(ctx.pro.id, ctx.client.id)

      assert {:ok, _} = Professionals.client_attachment_url(ctx.pro.id, attachment.id)

      assert {:error, :not_current} =
               Professionals.delete_client_attachment(ctx.pro.id, attachment.id)

      assert Repo.get(ClientAttachment, attachment.id)
      refute_received {:storage_delete, _, _}
    end

    test "another nutritionist gets nothing: no list, no row, no link, no delete", ctx do
      attachment = add(ctx)
      other = other_pair()

      assert Professionals.list_client_attachments(other.pro.id, ctx.record.id) == []
      assert Professionals.get_client_attachment(other.pro.id, attachment.id) == nil

      assert {:error, :not_found} =
               Professionals.client_attachment_url(other.pro.id, attachment.id)

      assert {:error, :not_found} =
               Professionals.delete_client_attachment(other.pro.id, attachment.id)

      refute_received {:storage_sign, _, _, _}
      refute_received {:storage_delete, _, _}
      assert Repo.get(ClientAttachment, attachment.id)
    end
  end

  describe "deleting the file or the account" do
    test "delete_client_record/1 removes the objects", ctx do
      a = add(ctx)
      b = add(ctx)

      {:ok, _} = Professionals.delete_client_record(ctx.record)

      assert Repo.aggregate(ClientAttachment, :count) == 0
      assert_received {:storage_delete, key_a, :private}
      assert_received {:storage_delete, key_b, :private}
      assert Enum.sort([key_a, key_b]) == Enum.sort([a.storage_key, b.storage_key])
    end

    test "delete_past_client_record/2 removes the objects", ctx do
      a = add(ctx)
      {:ok, _} = Professionals.remove_client(ctx.pro.id, ctx.client.id)

      {:ok, _} = Professionals.delete_past_client_record(ctx.pro.id, ctx.record.id)

      assert_received {:storage_delete, key, :private}
      assert key == a.storage_key
    end

    test "deleting the client's account removes their documents only", ctx do
      mine = add(ctx)
      other = other_pair()

      {:ok, theirs} =
        Professionals.create_client_attachment(
          other.pro.id,
          other.record,
          attrs(other)
        )

      {:ok, _} = Accounts.delete_user(ctx.client)

      assert_received {:storage_delete, key, :private}
      assert key == mine.storage_key
      refute_received {:storage_delete, _, _}
      assert Repo.get(ClientAttachment, theirs.id)
    end

    test "deleting the nutritionist's account removes the documents they kept", ctx do
      mine = add(ctx)

      {:ok, _} = Accounts.delete_user(ctx.pro)

      assert_received {:storage_delete, key, :private}
      assert key == mine.storage_key
      assert Repo.aggregate(ClientAttachment, :count) == 0
    end
  end
end
