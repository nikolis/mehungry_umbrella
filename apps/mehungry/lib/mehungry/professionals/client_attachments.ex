defmodule Mehungry.Professionals.ClientAttachments do
  @moduledoc """
  Documents attached to a client file (outside review D-1): lab results,
  referrals and other PDFs or images, up to 10 MB each.

    * The bytes go straight from the browser to the **private** bucket under
      `key_prefix/2` (`client_files/<professional_id>/<client_user_id>/`); the
      row keeps the key, never a URL.
    * They are opened by the file's nutritionist through a 10-minute signed
      link (`signed_url/2`), never on a client surface or a printout. The
      person the file is about gets them, as 7-day links, in their own
      "Download a copy" of the file (`export_entries/1`, GDPR Art. 15).
    * Every read is scoped by the nutritionist; another nutritionist's id is
      answered exactly like a missing one.
    * Adding and deleting need a current client; a past client's documents can
      still be opened.
    * Adding, opening and deleting are written to the file's access log
      (`Mehungry.Professionals.AccessLog`) with the document's date at most —
      never its title. Opening is logged once per clock hour.

  Deleting the whole file (`Professionals.delete_client_record/1`) or an
  account (`Accounts.Admin.delete_user/1`) removes the objects too
  (`storage_keys_for_record/1`, `storage_keys_for_user/1`, `delete_objects/1`).
  """

  import Ecto.Query

  require Logger

  alias Mehungry.{Professionals, Repo, Storage}
  alias Mehungry.Professionals.{AccessLog, ClientAttachment, ProfessionalClient}

  @url_ttl 600
  @export_url_ttl 7 * 24 * 3600

  @doc "The kinds of document."
  def kinds, do: ClientAttachment.kinds()

  @doc "The file types a document may be."
  def content_types, do: ClientAttachment.content_types()

  @doc "The largest document, in bytes."
  def max_bytes, do: ClientAttachment.max_bytes()

  @doc "How long a link to a document works, in seconds."
  def url_ttl, do: @url_ttl

  @doc "How long a link to a document in the client's own copy works, in seconds."
  def export_url_ttl, do: @export_url_ttl

  @doc "Where the documents of one nutritionist ↔ client pair are stored."
  def key_prefix(professional_id, client_user_id),
    do: "client_files/#{professional_id}/#{client_user_id}/"

  @extension_types %{
    ".pdf" => "application/pdf",
    ".jpg" => "image/jpeg",
    ".jpeg" => "image/jpeg",
    ".png" => "image/png",
    ".webp" => "image/webp"
  }

  @doc """
  The content type of an allowed file, from its name's extension; nil for any
  other file.
  """
  def content_type_for(filename) when is_binary(filename),
    do: Map.get(@extension_types, filename |> Path.extname() |> String.downcase())

  def content_type_for(_filename), do: nil

  # ── Reading ───────────────────────────────────────────────────────────────────

  @doc "The documents of one file, newest document date first."
  def list(professional_id, record_id)
      when is_integer(professional_id) and is_integer(record_id) do
    Repo.all(
      from(a in ClientAttachment,
        where: a.professional_id == ^professional_id and a.professional_client_id == ^record_id,
        order_by: [
          desc_nulls_last: a.document_date,
          desc: a.inserted_at,
          desc: a.id
        ]
      )
    )
  end

  def list(_professional_id, _record_id), do: []

  @doc "One of the nutritionist's documents, with its file, or nil."
  def get(professional_id, id) when is_integer(professional_id) and is_integer(id) do
    Repo.one(
      from(a in ClientAttachment,
        join: pc in ProfessionalClient,
        on: pc.id == a.professional_client_id,
        where:
          a.id == ^id and a.professional_id == ^professional_id and
            pc.professional_id == ^professional_id,
        preload: [professional_client: pc]
      )
    )
  end

  def get(_professional_id, _id), do: nil

  @doc """
  The documents of `record` for the client's own "Download a copy" of the
  file, each with a link that works for `export_url_ttl/0` seconds:

      %{title, kind, document_date, uploaded_at, content_type, byte_size,
        download_url}

  No storage key. `download_url` is nil when the link could not be signed;
  Storage is not called for a file with no documents.
  """
  def export_entries(%ProfessionalClient{} = record) do
    case list(record.professional_id, record.id) do
      [] ->
        []

      attachments ->
        urls = export_urls(Enum.map(attachments, & &1.storage_key))

        Enum.map(attachments, fn a ->
          %{
            title: a.title,
            kind: a.kind,
            document_date: a.document_date,
            uploaded_at: a.inserted_at,
            content_type: a.content_type,
            byte_size: a.byte_size,
            download_url: Map.get(urls, a.storage_key)
          }
        end)
    end
  end

  defp export_urls(keys) do
    case Storage.signed_urls(keys, @export_url_ttl, bucket: :private) do
      {:ok, urls} when is_map(urls) ->
        urls

      {:error, reason} ->
        Logger.warning("client copy: document links not signed (#{inspect(reason)})")
        %{}
    end
  end

  # ── Writing ───────────────────────────────────────────────────────────────────

  @doc """
  Adds a document to `record`, a file `professional_id` keeps about a current
  client. `attrs`: `storage_key` (under `key_prefix/2`), `content_type`,
  `byte_size`, `title`, `kind`, `document_date`.

  `{:ok, attachment}`, `{:error, :not_found}` (not this nutritionist's file),
  `{:error, :not_current}` (no longer their client), or
  `{:error, changeset}`.
  """
  def create(professional_id, %ProfessionalClient{} = record, attrs) do
    cond do
      record.professional_id != professional_id ->
        {:error, :not_found}

      is_nil(Professionals.get_assignment(professional_id, record.user_id)) ->
        {:error, :not_current}

      true ->
        changeset =
          %ClientAttachment{professional_client_id: record.id, professional_id: professional_id}
          |> ClientAttachment.changeset(attrs)
          |> validate_key(key_prefix(professional_id, record.user_id))

        with {:ok, attachment} <- Repo.insert(changeset) do
          AccessLog.log_record(record, "attachment_added",
            details: %{"on" => attachment.document_date}
          )

          {:ok, attachment}
        end
    end
  end

  # The key is built on the server, but checked here too: a document is only
  # ever stored under its own pair's folder.
  defp validate_key(changeset, prefix) do
    Ecto.Changeset.validate_change(changeset, :storage_key, fn :storage_key, key ->
      if String.starts_with?(key, prefix) and not String.contains?(key, ".."),
        do: [],
        else: [storage_key: "is not allowed"]
    end)
  end

  @doc """
  A 10-minute link to one of the nutritionist's documents, and an
  "opened" line in the access log. `{:ok, url}`, `{:error, :not_found}`, or
  `{:error, reason}` when the link could not be signed.
  """
  def signed_url(professional_id, id) do
    case get(professional_id, id) do
      nil ->
        {:error, :not_found}

      attachment ->
        case Storage.signed_url(attachment.storage_key, @url_ttl, bucket: :private) do
          {:ok, url} ->
            AccessLog.log_record(attachment.professional_client, "attachment_opened")
            {:ok, url}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  @doc """
  Deletes one of the nutritionist's documents, of a current client: the row,
  then the object (best effort). `{:ok, attachment}`, `{:error, :not_found}` or
  `{:error, :not_current}`.
  """
  def delete(professional_id, id) do
    with %ClientAttachment{professional_client: record} = attachment <-
           get(professional_id, id) || {:error, :not_found},
         true <-
           not is_nil(Professionals.get_assignment(professional_id, record.user_id)) ||
             {:error, :not_current},
         {:ok, deleted} <- Repo.delete(attachment) do
      delete_object(deleted)

      AccessLog.log_record(record, "attachment_deleted",
        details: %{"on" => deleted.document_date}
      )

      {:ok, deleted}
    end
  end

  defp delete_object(%ClientAttachment{id: id, storage_key: key}) do
    case safe_delete(key) do
      :ok -> :ok
      :error -> Logger.warning("client document #{id}: object not deleted")
    end
  end

  # ── Deleting with a file or an account ─────────────────────────────────────────

  @doc "The storage keys of one file's documents."
  def storage_keys_for_record(record_id) do
    Repo.all(
      from(a in ClientAttachment,
        where: a.professional_client_id == ^record_id,
        select: a.storage_key
      )
    )
  end

  @doc """
  The storage keys of every document on a file kept by, or about, `user_id`.
  """
  def storage_keys_for_user(user_id) do
    Repo.all(
      from(a in ClientAttachment,
        join: pc in ProfessionalClient,
        on: pc.id == a.professional_client_id,
        where: pc.professional_id == ^user_id or pc.user_id == ^user_id,
        select: a.storage_key
      )
    )
  end

  @doc "Deletes the objects at `keys` from the private bucket, best effort. Always `:ok`."
  def delete_objects(keys) when is_list(keys) do
    failed = Enum.count(keys, &(safe_delete(&1) == :error))
    if failed > 0, do: Logger.warning("client documents: #{failed} object(s) not deleted")
    :ok
  end

  def delete_objects(_keys), do: :ok

  defp safe_delete(key) do
    case Storage.delete(key, bucket: :private) do
      {:ok, _} -> :ok
      :ok -> :ok
      _ -> :error
    end
  rescue
    _ -> :error
  end
end
