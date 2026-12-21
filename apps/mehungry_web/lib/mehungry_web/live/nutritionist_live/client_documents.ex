defmodule MehungryWeb.NutritionistLive.ClientDocuments do
  @moduledoc """
  Documents on a client file (outside review D-1): lab results, referrals and
  other PDFs or images the nutritionist keeps with the file
  (`Mehungry.Professionals.ClientAttachments`).

  A LiveView using it to add and delete documents (the client file):

    * calls `allow/1` in mount (it needs `:current_user`, `:client` and
      `:client_id` assigned, and assigns `:documents` nil);
    * calls `assign_documents/1` when the Record tab first opens;
    * renders `<.documents_panel documents={@documents} upload={@uploads.client_document}
      form={@document_form} />`;
    * routes `"documents_" <> _` events to `handle_event/3`, which returns the socket.

  A read-only page (the printable record) only renders the panel with
  `readonly`. The bytes go from the browser straight to the private bucket;
  "Open" is a plain link to `MehungryWeb.NutritionistDocumentController`,
  which signs a 10-minute link only when it is clicked — nothing is signed
  while a page renders.
  """
  use MehungryWeb, :html

  import Phoenix.LiveView,
    only: [
      allow_upload: 3,
      cancel_upload: 3,
      consume_uploaded_entries: 3,
      put_flash: 3,
      uploaded_entries: 2
    ]

  alias Mehungry.Professionals
  alias Mehungry.Professionals.ClientAttachments

  @upload :client_document
  @blank %{"title" => "", "kind" => "lab_result", "document_date" => ""}

  @doc "Allows the upload and assigns the panel's starting state."
  def allow(socket) do
    socket
    |> allow_upload(@upload,
      accept: ~w(.pdf .jpg .jpeg .png .webp),
      max_entries: 1,
      max_file_size: ClientAttachments.max_bytes(),
      auto_upload: false,
      external: &presign/2
    )
    |> assign(:documents, nil)
    |> assign(:document_form, to_form(@blank, as: :document))
  end

  # The key is built here, on the server, under the pair's own folder; the
  # context checks it again before a row is written.
  defp presign(entry, socket) do
    %{current_user: %{id: professional_id}, client_id: client_id} = socket.assigns
    ext = entry.client_name |> Path.extname() |> String.downcase()

    key = ClientAttachments.key_prefix(professional_id, client_id) <> entry.uuid <> ext

    {:ok, MehungryWeb.Uploads.meta(entry, key, ClientAttachments.max_bytes(), bucket: :private),
     socket}
  rescue
    # Storage could not sign the upload: the entry shows "The upload failed"
    # instead of the page crashing.
    _error -> {:error, %{reason: "upload_failed"}, socket}
  end

  @doc "Reads the file's documents into `:documents` ([] while there is no file)."
  def assign_documents(%{assigns: %{record: nil}} = socket), do: assign(socket, :documents, [])

  def assign_documents(socket) do
    %{current_user: %{id: professional_id}, record: record} = socket.assigns

    assign(
      socket,
      :documents,
      Professionals.list_client_attachments(professional_id, record.id)
    )
  end

  # ── Events ───────────────────────────────────────────────────────────────────

  def handle_event("documents_validate", %{"document" => params}, socket),
    do: assign(socket, :document_form, to_form(form_params(params), as: :document))

  def handle_event("documents_cancel_upload", %{"ref" => ref}, socket),
    do: cancel_upload(socket, @upload, ref)

  def handle_event("documents_save", %{"document" => params}, socket) do
    params = form_params(params)
    title = String.trim(params["title"])

    case uploaded_entries(socket, @upload) do
      # A file that was refused (type, size) is never uploaded.
      {_done, [entry | _]} ->
        socket
        |> assign(:document_form, to_form(params, as: :document))
        |> put_flash(:error, entry_error(socket, entry))

      {[_entry], []} when title != "" ->
        save(socket, params, title)

      {_done, []} ->
        # The bytes went up with the submit: nothing keeps them.
        discard_uploaded(socket)

        socket
        |> assign(:document_form, to_form(params, as: :document))
        |> put_flash(:error, gettext("Choose a file and give it a title."))
    end
  end

  def handle_event("documents_save", _params, socket),
    do: handle_event("documents_save", %{"document" => %{}}, socket)

  def handle_event("documents_delete", %{"id" => id}, socket) do
    professional_id = socket.assigns.current_user.id

    with {id, ""} <- Integer.parse(to_string(id)),
         {:ok, _deleted} <- Professionals.delete_client_attachment(professional_id, id) do
      socket
      |> put_flash(:info, gettext("Document deleted."))
      |> changed()
    else
      _ -> put_flash(socket, :error, gettext("Document not found."))
    end
  end

  def handle_event(_event, _params, socket), do: socket

  defp save(socket, params, title) do
    %{current_user: %{id: professional_id}, client: client} = socket.assigns

    case ensure_record(socket, professional_id, client) do
      {:ok, socket, record} ->
        attrs = %{
          title: title,
          kind: params["kind"],
          document_date: blank_to_nil(params["document_date"])
        }

        [result] =
          consume_uploaded_entries(socket, @upload, fn %{key: key}, entry ->
            attrs =
              Map.merge(attrs, %{
                storage_key: key,
                content_type: ClientAttachments.content_type_for(entry.client_name),
                byte_size: entry.client_size
              })

            case Professionals.create_client_attachment(professional_id, record, attrs) do
              {:ok, attachment} ->
                {:ok, {:ok, attachment}}

              {:error, reason} ->
                ClientAttachments.delete_objects([key])
                {:ok, {:error, reason}}
            end
          end)

        case result do
          {:ok, _attachment} ->
            socket
            |> put_flash(:info, gettext("Document added."))
            |> assign(:document_form, to_form(@blank, as: :document))
            |> changed()

          {:error, reason} ->
            socket
            |> assign(:document_form, to_form(params, as: :document))
            |> put_flash(:error, save_error(reason))
        end

      {:error, _reason} ->
        discard_uploaded(socket)
        put_flash(socket, :error, gettext("The upload failed. Try again."))
    end
  end

  # The file is created on the first document, as on every first write to it.
  defp ensure_record(%{assigns: %{record: nil}} = socket, professional_id, client) do
    case Professionals.ensure_client_record(professional_id, client) do
      {:ok, record} -> {:ok, assign(socket, :record, record), record}
      {:error, reason} -> {:error, reason}
    end
  end

  defp ensure_record(socket, _professional_id, _client),
    do: {:ok, socket, socket.assigns.record}

  defp discard_uploaded(socket) do
    consume_uploaded_entries(socket, @upload, fn %{key: key}, _entry ->
      ClientAttachments.delete_objects([key])
      {:ok, nil}
    end)
  end

  # The list, the Timeline and the access log are read again.
  defp changed(socket) do
    socket
    |> assign(timeline: nil, access_log: nil)
    |> assign_documents()
  end

  defp form_params(params) when is_map(params) do
    Map.merge(@blank, Map.take(params, Map.keys(@blank)), fn _key, blank, given ->
      if is_binary(given), do: given, else: blank
    end)
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp save_error(%Ecto.Changeset{errors: errors}) do
    if Keyword.has_key?(errors, :content_type),
      do: gettext("This type of file is not supported."),
      else: gettext("The upload failed. Try again.")
  end

  defp save_error(_reason), do: gettext("The upload failed. Try again.")

  defp entry_error(socket, entry) do
    case upload_errors(socket.assigns.uploads[@upload], entry) do
      [error | _] -> error_text(error)
      [] -> gettext("The upload failed. Try again.")
    end
  end

  @doc false
  def error_text(:too_large), do: gettext("The file is too large (up to 10 MB).")
  def error_text(:not_accepted), do: gettext("This type of file is not supported.")
  def error_text(:too_many_files), do: gettext("Please choose a single file.")
  def error_text(_error), do: gettext("The upload failed. Try again.")

  # ── View ─────────────────────────────────────────────────────────────────────

  attr(:documents, :any, required: true, doc: "the file's documents, or nil before loading")
  attr(:upload, :any, default: nil, doc: "`@uploads.client_document`; nil when read-only")
  attr(:form, :any, default: nil)
  attr(:readonly, :boolean, default: false)
  attr(:class, :string, default: "mb-6")

  def documents_panel(assigns) do
    ~H"""
    <.panel_card id="client-documents" class={@class}>
      <h2 class="text-base font-semibold text-parchment inline-flex items-center gap-2">
        <.icon name="hero-paper-clip" class="w-4 h-4 text-basil" />
        {gettext("Documents")}
      </h2>
      <p class="mt-1 text-xs text-parchment-dim">
        {gettext(
          "Lab results, referrals and other documents. Only you can open them; the client does not see them."
        )}
      </p>

      <p
        :if={@documents == []}
        id="client-documents-empty"
        class="mt-3 text-sm text-parchment-dim"
      >
        {gettext("No documents yet.")}
      </p>

      <ul :if={@documents not in [nil, []]} class="mt-3 divide-y divide-ink-panel2">
        <li
          :for={document <- @documents}
          id={"client-document-#{document.id}"}
          class="flex min-h-[44px] flex-wrap items-center gap-x-3 gap-y-2 py-2.5"
        >
          <.icon
            name={file_icon(document.content_type)}
            class="h-5 w-5 shrink-0 text-parchment-dim"
          />
          <span class="min-w-0 flex-1">
            <span class="block break-words text-sm font-medium text-parchment">
              {document.title}
            </span>
            <span class="mt-0.5 flex flex-wrap items-center gap-x-2 gap-y-1 text-xs text-parchment-dim">
              <span class="whitespace-nowrap rounded-full border border-ink-panel2 px-2 py-0.5 text-[11px] leading-4">
                {kind_label(document.kind)}
              </span>
              <span :if={document.document_date} class="tabular-nums">
                {MehungryWeb.DateFmt.short(document.document_date)}
              </span>
              <span class="tabular-nums">{size_label(document.byte_size)}</span>
            </span>
          </span>
          <%!-- On a phone the actions take their own row under the title. --%>
          <span class="flex basis-full items-center gap-2 pl-8 sm:basis-auto sm:shrink-0 sm:pl-0">
            <a
              href={~p"/nutritionist/client-documents/#{document.id}"}
              target="_blank"
              rel="noopener"
              class="inline-flex items-center gap-1.5 rounded-lg border border-parchment-dim/70 px-3 py-1.5 text-xs font-medium text-parchment hover:border-paprika-soft"
            >
              <.icon name="hero-arrow-top-right-on-square" class="h-4 w-4" />
              {gettext("Open")}
            </a>
            <.action
              :if={!@readonly}
              variant={:danger}
              size={:sm}
              phx-click="documents_delete"
              phx-value-id={document.id}
              data-confirm={gettext("Delete this document? This cannot be undone.")}
            >
              {gettext("Delete")}
            </.action>
          </span>
        </li>
      </ul>

      <.form
        :if={!@readonly && @upload && @form}
        for={@form}
        id="client-document-form"
        phx-change="documents_validate"
        phx-submit="documents_save"
        class="mt-4 space-y-3 border-t border-ink-panel2 pt-4"
      >
        <h3 class="text-sm font-semibold text-parchment">{gettext("Add a document")}</h3>

        <%!-- File inputs are hidden app-wide (essentials.css): the label is the control. --%>
        <div phx-drop-target={@upload.ref}>
          <label
            for={@upload.ref}
            class="inline-flex min-h-[44px] cursor-pointer items-center gap-2 rounded-lg border border-parchment-dim/70 px-3 py-1.5 text-sm text-parchment hover:border-paprika-soft"
          >
            <.icon name="hero-paper-clip" class="h-4 w-4" />
            {gettext("Choose a file")}
          </label>
          <.live_file_input upload={@upload} />
          <p class="mt-1 text-xs text-parchment-dim">
            {gettext("PDF, JPG, PNG or WebP, up to 10 MB.")}
          </p>
        </div>

        <div :for={entry <- @upload.entries} class="flex items-center gap-3">
          <span class="min-w-0 flex-1 truncate text-xs text-parchment">{entry.client_name}</span>
          <progress
            value={entry.progress}
            max="100"
            class="h-1.5 w-24 shrink-0 accent-basil"
            aria-label={gettext("Upload")}
          >
            {entry.progress}%
          </progress>
          <button
            type="button"
            phx-click="documents_cancel_upload"
            phx-value-ref={entry.ref}
            class="text-xs text-parchment-dim hover:text-parchment underline underline-offset-2"
          >
            {gettext("Cancel")}
          </button>
        </div>
        <p
          :for={
            error <-
              upload_errors(@upload) ++ Enum.flat_map(@upload.entries, &upload_errors(@upload, &1))
          }
          class="text-xs text-status-crit"
        >
          {error_text(error)}
        </p>

        <div class="grid gap-3 sm:grid-cols-4">
          <label class="block sm:col-span-2">
            <span class="block text-xs text-parchment-dim mb-1">{gettext("Title")}</span>
            <input
              type="text"
              name={@form[:title].name}
              id={@form[:title].id}
              value={@form[:title].value}
              maxlength="200"
              required
              class="w-full rounded-lg border border-ink-panel2 bg-ink px-3 py-1.5 text-sm text-parchment"
            />
          </label>
          <label class="block">
            <span class="block text-xs text-parchment-dim mb-1">{gettext("Kind")}</span>
            <select
              name={@form[:kind].name}
              id={@form[:kind].id}
              class="w-full rounded-lg border border-ink-panel2 bg-ink pl-3 pr-8 py-1.5 text-sm text-parchment"
            >
              <option
                :for={kind <- Professionals.client_attachment_kinds()}
                value={kind}
                selected={@form[:kind].value == kind}
              >
                {kind_label(kind)}
              </option>
            </select>
          </label>
          <label class="block">
            <span class="block text-xs text-parchment-dim mb-1">
              {gettext("Date of the document (optional)")}
            </span>
            <input
              type="date"
              name={@form[:document_date].name}
              id={@form[:document_date].id}
              value={@form[:document_date].value}
              class="w-full rounded-lg border border-ink-panel2 bg-ink px-3 py-1.5 text-sm text-parchment"
            />
          </label>
        </div>

        <.action
          type="submit"
          variant={:secondary}
          size={:sm}
          disabled={not ready?(@form, @upload)}
          phx-disable-with={gettext("Upload")}
        >
          <.icon name="hero-arrow-up-tray" class="h-4 w-4" />
          {gettext("Upload")}
        </.action>
      </.form>
    </.panel_card>
    """
  end

  # One valid file and a title.
  defp ready?(form, upload) do
    title = form[:title].value

    is_binary(title) and String.trim(title) != "" and match?([_], upload.entries) and
      Enum.all?(upload.entries, & &1.valid?) and upload_errors(upload) == []
  end

  @doc "The kind of a document, in words."
  def kind_label("lab_result"), do: gettext("Lab result")
  def kind_label("referral"), do: gettext("Referral")
  def kind_label(_other), do: gettext("Other document")

  defp file_icon("application/pdf"), do: "hero-document-text"
  defp file_icon(_image), do: "hero-photo"

  defp size_label(bytes) when is_integer(bytes) and bytes >= 1_000_000,
    do: "#{MehungryWeb.NumFmt.num(Float.round(bytes / 1_000_000, 1))} MB"

  defp size_label(bytes) when is_integer(bytes), do: "#{max(1, div(bytes, 1000))} KB"
  defp size_label(_bytes), do: nil
end
