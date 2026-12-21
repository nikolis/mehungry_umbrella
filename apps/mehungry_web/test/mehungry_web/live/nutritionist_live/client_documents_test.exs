defmodule MehungryWeb.NutritionistLive.ClientDocumentsTest do
  @moduledoc """
  Outside review D-1: documents on a client file, on the Record tab — added
  straight to the private bucket, listed with an "Open" link that signs
  nothing until it is clicked, deleted by their nutritionist only, shown on
  the Timeline and in the access log, and only read on the record page.
  """
  # async: false — the tests pin the global `:storage_impl` seam.
  use MehungryWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{ClientAttachment, ClientAttachments, TutorClientAssignment}

  defmodule StorageSpy do
    def signed_upload(key, opts) do
      send(spy_pid(), {:storage_sign_upload, key, Keyword.get(opts, :bucket, :public)})
      if Application.get_env(:mehungry, :client_documents_sign_fail), do: sign_fail!()

      {:ok,
       %{
         method: "PUT",
         url: "https://test.supabase.co/storage/v1/object/upload/sign/private/#{key}",
         headers: %{},
         key: key,
         public_url: nil
       }}
    end

    def signed_url(key, _expires_in, opts) do
      send(spy_pid(), {:storage_sign, key, Keyword.get(opts, :bucket, :public)})
      {:ok, "https://stub-signed/#{key}"}
    end

    def signed_urls(keys, _expires_in, _opts),
      do: {:ok, Map.new(keys, &{&1, "https://stub-signed/#{&1}"})}

    def delete(key, opts) do
      send(spy_pid(), {:storage_delete, key, Keyword.get(opts, :bucket, :public)})
      {:ok, :deleted}
    end

    def public_url(key, _opts \\ []), do: "https://stub/#{key}"

    defp sign_fail!, do: raise("storage unavailable")

    defp spy_pid, do: Application.get_env(:mehungry, :client_documents_spy_pid)
  end

  setup %{conn: conn} do
    prev = Application.get_env(:mehungry, :storage_impl)
    Application.put_env(:mehungry, :storage_impl, StorageSpy)
    Application.put_env(:mehungry, :client_documents_spy_pid, self())

    on_exit(fn ->
      Application.delete_env(:mehungry, :client_documents_spy_pid)
      Application.delete_env(:mehungry, :client_documents_sign_fail)

      if prev,
        do: Application.put_env(:mehungry, :storage_impl, prev),
        else: Application.delete_env(:mehungry, :storage_impl)
    end)

    pro = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    %{conn: log_in_user(conn, pro), pro: pro, client: client}
  end

  defp record(ctx) do
    {:ok, record} = Professionals.ensure_client_record(ctx.pro.id, ctx.client)
    record
  end

  defp document(ctx, record, title) do
    {:ok, attachment} =
      Professionals.create_client_attachment(ctx.pro.id, record, %{
        title: title,
        kind: "lab_result",
        document_date: ~D[2026-03-02],
        storage_key:
          ClientAttachments.key_prefix(ctx.pro.id, ctx.client.id) <>
            "#{System.unique_integer([:positive])}.pdf",
        content_type: "application/pdf",
        byte_size: 2_400_000
      })

    attachment
  end

  defp record_tab(ctx) do
    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}?tab=record")
    view
  end

  defp pick(view, name, type, content \\ "%PDF-1.4 test") do
    file_input(view, "#client-document-form", :client_document, [
      %{name: name, content: content, type: type}
    ])
  end

  test "the Record tab shows the panel, with nothing yet", ctx do
    view = record_tab(ctx)

    assert has_element?(view, "#client-documents", "Documents")
    assert has_element?(view, "#client-documents-empty", "No documents yet.")
    assert has_element?(view, "#client-document-form input[type=file]")
  end

  test "uploading lists the document; the file is created on the first one", ctx do
    assert Professionals.get_client_record_by_user(ctx.pro.id, ctx.client.id) == nil
    view = record_tab(ctx)

    input = pick(view, "Blood test.pdf", "application/pdf")
    render_upload(input, "Blood test.pdf")

    assert_received {:storage_sign_upload, key, :private}
    assert String.starts_with?(key, "client_files/#{ctx.pro.id}/#{ctx.client.id}/")
    assert String.ends_with?(key, ".pdf")

    html =
      view
      |> form("#client-document-form",
        document: %{title: "Blood test March", kind: "lab_result", document_date: "2026-03-02"}
      )
      |> render_submit()

    assert html =~ "Document added."

    record = Professionals.get_client_record_by_user(ctx.pro.id, ctx.client.id)
    assert record

    assert [attachment] = Repo.all(ClientAttachment)
    assert attachment.professional_client_id == record.id
    assert attachment.storage_key == key
    assert attachment.content_type == "application/pdf"
    assert attachment.title == "Blood test March"

    assert has_element?(view, "#client-document-#{attachment.id}", "Blood test March")
    assert has_element?(view, "#client-document-#{attachment.id}", "Lab result")
    refute_received {:storage_delete, _, _}

    # A second upload uses the file now on the page, not a new one.
    input = pick(view, "Referral.png", "image/png")
    render_upload(input, "Referral.png")

    view
    |> form("#client-document-form", document: %{title: "Referral", kind: "referral"})
    |> render_submit()

    assert Repo.aggregate(ClientAttachment, :count) == 2
    assert [_one_file] = Repo.all(Mehungry.Professionals.ProfessionalClient)
  end

  test "a blank title is refused and the uploaded object is deleted", ctx do
    view = record_tab(ctx)

    input = pick(view, "scan.jpg", "image/jpeg")
    render_upload(input, "scan.jpg")
    assert_received {:storage_sign_upload, key, :private}

    html =
      view
      |> form("#client-document-form", document: %{title: "   "})
      |> render_submit()

    assert html =~ "Choose a file and give it a title."
    assert_received {:storage_delete, ^key, :private}
    assert Repo.aggregate(ClientAttachment, :count) == 0
  end

  test "a failure to sign the upload shows an error, not a crash", ctx do
    Application.put_env(:mehungry, :client_documents_sign_fail, true)
    view = record_tab(ctx)

    input = pick(view, "scan.pdf", "application/pdf")
    render_upload(input, "scan.pdf")

    assert Process.alive?(view.pid)
    assert has_element?(view, "#client-document-form", "The upload failed. Try again.")
    assert Repo.aggregate(ClientAttachment, :count) == 0
  end

  test "a text file is refused", ctx do
    view = record_tab(ctx)

    input = pick(view, "notes.txt", "text/plain", "hello")
    render_upload(input, "notes.txt")

    assert has_element?(view, "#client-document-form", "This type of file is not supported.")
    refute_received {:storage_sign_upload, _, _}
    assert Repo.aggregate(ClientAttachment, :count) == 0
  end

  test "Open is the controller link, and no signed URL is on the page", ctx do
    attachment = document(ctx, record(ctx), "Blood test March")
    view = record_tab(ctx)

    assert has_element?(
             view,
             ~s(#client-document-#{attachment.id} a[href="/nutritionist/client-documents/#{attachment.id}"][target="_blank"]),
             "Open"
           )

    refute render(view) =~ "stub-signed"
    refute render(view) =~ attachment.storage_key
    refute_received {:storage_sign, _, _}
  end

  test "Delete removes the document", ctx do
    attachment = document(ctx, record(ctx), "Blood test March")
    view = record_tab(ctx)

    view
    |> element("#client-document-#{attachment.id} button", "Delete")
    |> render_click()

    assert render(view) =~ "Document deleted."
    refute has_element?(view, "#client-document-#{attachment.id}")
    assert_received {:storage_delete, key, :private}
    assert key == attachment.storage_key
  end

  test "another nutritionist's document id is not found and nothing is deleted", ctx do
    other_pro = user_fixture()
    other_client = user_fixture()

    Repo.insert!(%TutorClientAssignment{
      professional_id: other_pro.id,
      client_id: other_client.id
    })

    {:ok, other_record} = Professionals.ensure_client_record(other_pro.id, other_client)

    {:ok, theirs} =
      Professionals.create_client_attachment(other_pro.id, other_record, %{
        title: "Theirs",
        kind: "other",
        storage_key: ClientAttachments.key_prefix(other_pro.id, other_client.id) <> "x.pdf",
        content_type: "application/pdf",
        byte_size: 10
      })

    view = record_tab(ctx)
    html = render_click(view, "documents_delete", %{"id" => to_string(theirs.id)})

    assert html =~ "Document not found."
    assert Repo.get(ClientAttachment, theirs.id)
    refute_received {:storage_delete, _, _}
  end

  test "the Timeline and the access log name the document's addition", ctx do
    document(ctx, record(ctx), "Blood test March")

    {:ok, view, _html} =
      live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}?tab=timeline")

    assert render(view) =~ "Document added: Blood test March"

    assert has_element?(
             view,
             ~s(a[href="/nutritionist/clients/#{ctx.client.id}?tab=record#client-documents"])
           )

    view |> element("#access-log-show") |> render_click()

    assert has_element?(
             view,
             ~s(#access-log-entries [data-action="attachment_added"]),
             "Added a document"
           )

    refute has_element?(view, "#access-log-entries", "Blood test March")
  end

  test "the record page lists documents to open, off the paper, with no upload form", ctx do
    record = record(ctx)
    attachment = document(ctx, record, "Blood test March")
    {:ok, _} = Professionals.remove_client(ctx.pro.id, ctx.client.id)

    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/records/#{record.id}")

    assert has_element?(
             view,
             "#record-documents.print\\:hidden #client-document-#{attachment.id}",
             "Blood test March"
           )

    assert has_element?(
             view,
             ~s(#client-document-#{attachment.id} a[href="/nutritionist/client-documents/#{attachment.id}"])
           )

    refute has_element?(view, "#client-document-form")
    refute has_element?(view, "#client-document-#{attachment.id} button", "Delete")
  end

  test "the plan printout and the progress report do not show documents", ctx do
    record = record(ctx)
    document(ctx, record, "Blood test March")

    {:ok, _view, html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}/plan/print")
    refute html =~ "Blood test March"

    {:ok, _view, html} = live(ctx.conn, ~p"/nutritionist/records/#{record.id}/progress")
    refute html =~ "Blood test March"
  end
end
