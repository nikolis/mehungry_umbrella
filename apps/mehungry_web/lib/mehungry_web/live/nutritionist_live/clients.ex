defmodule MehungryWeb.NutritionistLive.Clients do
  @moduledoc """
  The single nutritionist client roster. Lists the professional's
  `TutorClientAssignment`s (managed stand-ins **and** invited platform users),
  shows whether each one has a dietary-history file (`ProfessionalClient`), and
  hosts the CSV dietary-history import (`:import` action) against a picked
  assigned client. The per-client hub is `ClientDetail` (`/clients/:id`), which
  creates the file lazily on first intake/visit.
  """
  use MehungryWeb, :live_view

  alias Mehungry.{Accounts, Professionals}
  alias MehungryWeb.ClientNames
  alias Mehungry.Professionals.DietaryHistory.{CsvParser, Importer}

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    socket =
      socket
      |> assign(:page_title, gettext("Clients"))
      |> assign(:confirm_remove_id, nil)
      |> assign(:query, "")
      |> assign(:view, :current)
      |> assign(:confirm_delete_file_id, nil)
      |> assign(:sort, "next")
      |> assign(:show_new_form, false)
      |> assign(:new_alias, "")
      |> assign(:claim_link, nil)
      |> assign(:pending_invitations, Professionals.count_pending_invitations(user.id))
      |> assign(:preview, nil)
      |> assign(:csv_content, nil)
      |> assign(:linked_user_id, nil)
      |> assign(:linked_user_label, nil)
      |> allow_upload(:csv, accept: ~w(.csv), max_entries: 1, max_file_size: 5_000_000)
      |> load_clients(user.id)

    {:ok, socket}
  end

  @impl true
  def handle_params(_params, _uri, %{assigns: %{live_action: :legacy_redirect}} = socket) do
    {:noreply, push_navigate(socket, to: ~p"/nutritionist/clients")}
  end

  def handle_params(params, _uri, socket) do
    socket =
      case socket.assigns.live_action do
        :import -> maybe_preselect_client(socket, params["client_id"])
        _ -> socket
      end
      |> assign(:view, if(params["view"] == "past", do: :past, else: :current))

    {:noreply, socket}
  end

  # Deep-link from ClientDetail: /clients/import?client_id=… preselects the target.
  defp maybe_preselect_client(socket, nil), do: socket

  defp maybe_preselect_client(socket, client_id) do
    case Enum.find(socket.assigns.clients, &(to_string(&1.client.id) == to_string(client_id))) do
      nil -> socket
      assignment -> link_user(socket, assignment.client, flash: false)
    end
  end

  # ── Roster events ─────────────────────────────────────────────────────────────

  @impl true
  def handle_event("confirm_remove", %{"client-id" => id}, socket) do
    {:noreply, assign(socket, :confirm_remove_id, String.to_integer(id))}
  end

  def handle_event("filter", params, socket) do
    sort =
      if params["sort"] in Enum.map(sort_options(), &elem(&1, 0)),
        do: params["sort"],
        else: "next"

    {:noreply,
     socket
     |> assign(:query, String.trim(params["q"] || ""))
     |> assign(:sort, sort)
     |> assign_rows()}
  end

  def handle_event("confirm_delete_file", %{"record-id" => id}, socket) do
    {:noreply, assign(socket, :confirm_delete_file_id, String.to_integer(id))}
  end

  def handle_event("cancel_delete_file", _params, socket) do
    {:noreply, assign(socket, :confirm_delete_file_id, nil)}
  end

  def handle_event("delete_file", %{"record-id" => id}, socket) do
    professional_id = socket.assigns.current_user.id

    case Professionals.delete_past_client_record(professional_id, String.to_integer(id)) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:confirm_delete_file_id, nil)
         |> load_clients(professional_id)
         |> put_flash(:info, gettext("File deleted."))}

      {:error, _} ->
        {:noreply,
         socket
         |> assign(:confirm_delete_file_id, nil)
         |> put_flash(:error, gettext("Could not delete this file."))}
    end
  end

  def handle_event("cancel_remove", _params, socket) do
    {:noreply, assign(socket, :confirm_remove_id, nil)}
  end

  def handle_event("remove_client", %{"client-id" => id}, socket) do
    professional_id = socket.assigns.current_user.id

    case Professionals.remove_client(professional_id, String.to_integer(id)) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:confirm_remove_id, nil)
         |> load_clients(professional_id)
         |> put_flash(:info, gettext("Client removed."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not remove client."))}
    end
  end

  def handle_event("new_client", _params, socket) do
    {:noreply, socket |> assign(:show_new_form, true) |> assign(:claim_link, nil)}
  end

  def handle_event("cancel_new", _params, socket) do
    {:noreply, assign(socket, :show_new_form, false)}
  end

  def handle_event("create_client", %{"alias" => alias_name}, socket) do
    professional_id = socket.assigns.current_user.id

    case alias_name |> to_string() |> String.trim() do
      "" ->
        {:noreply, put_flash(socket, :error, gettext("Please enter a name for the client."))}

      trimmed ->
        case Professionals.create_managed_client(professional_id, trimmed) do
          {:ok, %{claim_token: token}} ->
            {:noreply,
             socket
             |> assign(:show_new_form, false)
             |> assign(:new_alias, "")
             |> assign(:claim_link, claim_url(token))
             |> load_clients(professional_id)
             |> put_flash(
               :info,
               gettext(
                 "Client created. Send them the link below so they can see their plans and messages."
               )
             )}

          {:error, _changeset} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext("Could not create the client. Please try again.")
             )}
        end
    end
  end

  def handle_event("regenerate_link", %{"client-id" => id}, socket) do
    professional_id = socket.assigns.current_user.id

    case Professionals.regenerate_claim_token(professional_id, String.to_integer(id)) do
      {:ok, token} ->
        {:noreply,
         socket
         |> assign(:claim_link, claim_url(token))
         |> put_flash(
           :info,
           gettext("Here is their link. Links you sent before keep working.")
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not make a link for this client."))}
    end
  end

  def handle_event("dismiss_link", _params, socket) do
    {:noreply, assign(socket, :claim_link, nil)}
  end

  # ── CSV import events ───────────────────────────────────────────────────────────

  # phx-change hook the upload form needs; nothing to persist here.
  def handle_event("validate", _params, socket) do
    {:noreply, socket}
  end

  def handle_event("preview", _params, socket) do
    case read_upload(socket) do
      {:ok, content} ->
        case CsvParser.parse(content) do
          {:ok, parsed} ->
            {:noreply,
             socket
             |> assign(:csv_content, content)
             |> assign(:preview, summarize(parsed, socket.assigns.linked_user_label))}

          {:error, reason} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext("Could not parse CSV: %{reason}", reason: inspect(reason))
             )}
        end

      :error ->
        {:noreply, put_flash(socket, :error, gettext("Please choose a CSV file first."))}
    end
  end

  def handle_event("cancel_import", _params, socket) do
    {:noreply,
     socket
     |> assign(:preview, nil)
     |> assign(:csv_content, nil)
     |> assign(:linked_user_id, nil)
     |> assign(:linked_user_label, nil)
     |> push_patch(to: ~p"/nutritionist/clients")}
  end

  def handle_event("pick_client", %{"user_id" => ""}, socket) do
    {:noreply, socket |> assign(:linked_user_id, nil) |> assign(:linked_user_label, nil)}
  end

  def handle_event("pick_client", %{"user_id" => user_id}, socket) do
    case safe_get_user(user_id) do
      nil -> {:noreply, put_flash(socket, :error, gettext("That client could not be found."))}
      user -> {:noreply, link_user(socket, user)}
    end
  end

  def handle_event("confirm_import", _params, socket) do
    professional_id = socket.assigns.current_user.id

    case socket.assigns.linked_user_id do
      nil ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Select the m3hungry client this record belongs to before importing.")
         )}

      user_id ->
        # Sheet name wins; the linked account's name is the fallback when it's blank.
        opts =
          [user_id: user_id] ++
            if(socket.assigns.linked_user_label,
              do: [full_name: socket.assigns.linked_user_label],
              else: []
            )

        case Importer.import_csv(professional_id, socket.assigns.csv_content, opts) do
          {:ok, %{client: client, notes_count: n}} ->
            {:noreply,
             socket
             |> put_flash(
               :info,
               gettext("Imported %{name} with %{count} consultation notes.",
                 name: client.full_name,
                 count: n
               )
             )
             |> push_navigate(to: ~p"/nutritionist/records/#{client.id}")}

          {:error, step, reason, _changes} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext("Import failed at %{step}: %{reason}",
                 step: step,
                 reason: inspect(reason)
               )
             )}

          {:error, reason} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext("Import failed: %{reason}", reason: inspect(reason))
             )}
        end
    end
  end

  # ── Data loading ────────────────────────────────────────────────────────────────

  defp load_clients(socket, professional_id) do
    socket
    |> assign(:clients, Professionals.list_clients(professional_id))
    |> assign(:records, Professionals.records_by_user_id(professional_id))
    |> assign(:unread, Professionals.unread_counts_by_client(professional_id))
    |> assign(
      :overview,
      Professionals.roster_overview(professional_id, Gettext.get_locale(MehungryWeb.Gettext))
    )
    |> assign(:past_clients, Professionals.list_past_clients(professional_id))
    |> assign_rows()
  end

  # options for the import client <select>, derived from the loaded roster.
  defp assigned_client_options(clients) do
    for assignment <- clients do
      client = assignment.client
      {ClientNames.name(client), client.id}
    end
  end

  # Anchor the import to the picked platform user.
  defp link_user(socket, user, opts \\ []) do
    label = ClientNames.name(user)

    socket
    |> assign(:linked_user_id, user.id)
    |> assign(:linked_user_label, label)
    |> then(fn s ->
      if Keyword.get(opts, :flash, true),
        do: put_flash(s, :info, gettext("Linked to %{label}.", label: label)),
        else: s
    end)
  end

  defp safe_get_user(id) do
    Accounts.get_user!(id)
  rescue
    Ecto.NoResultsError -> nil
    Ecto.Query.CastError -> nil
  end

  defp read_upload(socket) do
    case consume_uploaded_entries(socket, :csv, fn %{path: path}, _entry ->
           {:ok, File.read!(path)}
         end) do
      [content] -> {:ok, content}
      _ -> :error
    end
  end

  defp summarize(parsed, name_override) do
    intake = parsed.intake

    %{
      full_name:
        presence(parsed.client[:full_name]) || presence(name_override) || gettext("New client"),
      notes_count: length(parsed.consultation_notes),
      bmi: intake[:bmi],
      weight_kg: intake[:weight_kg],
      goal: intake[:goal],
      first_visit:
        parsed.consultation_notes
        |> Enum.map(& &1.visit_date)
        |> Enum.reject(&is_nil/1)
        |> Enum.min(fn -> nil end),
      last_visit:
        parsed.consultation_notes
        |> Enum.map(& &1.visit_date)
        |> Enum.reject(&is_nil/1)
        |> Enum.max(fn -> nil end)
    }
  end

  defp presence(nil), do: nil
  defp presence(""), do: nil
  defp presence(s) when is_binary(s), do: if(String.trim(s) == "", do: nil, else: s)

  defp claim_url(token), do: MehungryWeb.Endpoint.url() <> "/claim/" <> token

  # ── Render ──────────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl">
      <.page_header title={gettext("Clients")}>
        <:actions>
          <a
            :if={@clients != [] or @past_clients != []}
            id="export-clients-csv"
            href="/nutritionist/exports/clients.csv"
            download
            class="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg border border-parchment-dim/70 text-parchment text-xs font-medium hover:border-paprika-soft"
          >
            <.icon name="hero-arrow-down-tray" class="w-4 h-4" /> {gettext("Download clients (CSV)")}
          </a>
          <.add_client_menu />
        </:actions>
      </.page_header>

      <p
        :if={@pending_invitations > 0}
        id="pending-invitations"
        class="text-parchment-dim text-sm mb-4 -mt-2"
      >
        {ngettext(
          "1 person you invited hasn't joined yet.",
          "%{count} people you invited haven't joined yet.",
          @pending_invitations
        )}
        <.link navigate={~p"/nutritionist/invitations"} class="text-paprika hover:text-paprika-soft">
          {gettext("See invitations")}
        </.link>
      </p>

      <%= if @live_action == :import do %>
        {import_panel(assigns)}
      <% end %>

      <%= if @show_new_form do %>
        <.panel_card class="mb-4">
          <form phx-submit="create_client" class="flex flex-col sm:flex-row gap-3 sm:items-end">
            <div class="flex-1">
              <label class="block text-sm text-parchment-dim mb-1">{gettext("Client name (alias)")}</label>
              <input
                type="text"
                name="alias"
                value={@new_alias}
                autofocus
                placeholder={gettext("e.g. Maria K.")}
                class="w-full rounded-lg bg-ink-panel2 border border-ink-panel2 text-parchment px-3 py-2.5 focus:border-paprika focus:outline-none"
              />
              <p class="text-parchment-dim text-xs mt-1">
                {gettext(
                  "Creates a client you can plan for right away. Send them their link later so they can log in — everything you've added carries over."
                )}
              </p>
            </div>
            <div class="flex gap-2">
              <button
                type="submit"
                class="text-sm py-2.5 px-4 rounded-lg bg-paprika hover:bg-paprika-soft text-ink font-bold transition"
              >
                {gettext("Create")}
              </button>
              <button
                type="button"
                phx-click="cancel_new"
                class="text-sm py-2.5 px-4 rounded-lg bg-ink-panel2 hover:bg-ink text-parchment-dim transition"
              >
                {gettext("Cancel")}
              </button>
            </div>
          </form>
        </.panel_card>
      <% end %>

      <%= if @claim_link do %>
        <.panel_card class="mb-4 border-paprika/40">
          <div class="flex items-start justify-between gap-3 mb-2">
            <p class="text-parchment text-sm font-medium">{gettext("Link for the client")}</p>
            <button
              phx-click="dismiss_link"
              class="text-parchment-dim hover:text-parchment text-xs"
              title={gettext("Dismiss")}
            >
              ✕
            </button>
          </div>
          <p class="text-parchment-dim text-xs mb-3">
            {gettext(
              "Send this to your client. When they open it they set their own email and password and take over the account — keeping the calendar and meal plans you built."
            )}
          </p>
          <div class="flex gap-2">
            <input
              type="text"
              readonly
              value={@claim_link}
              onclick="this.select()"
              class="flex-1 rounded-lg bg-ink-panel2 border border-ink-panel2 text-parchment px-3 py-2 text-sm"
            />
            <.copy_button id="copy-claim-link" text={@claim_link} />
          </div>
        </.panel_card>
      <% end %>

      <.view_switch
        view={@view}
        current_count={length(@clients)}
        past_count={length(@past_clients)}
        deletion_requests={Enum.count(@past_clients, & &1.deletion_requested_at)}
      />

      <%= if @view == :past do %>
        <.past_clients past_clients={@past_clients} tz={@tz} />
      <% else %>
        <%= if Enum.empty?(@clients) do %>
          <.panel_card class="text-center py-16">
            <p class="text-parchment font-medium mb-1">{gettext("No clients yet")}</p>
            <p class="text-parchment-dim text-sm mb-5">
              {gettext(
                "Create a client to start planning, or invite an existing m3hungry user to connect."
              )}
            </p>
            <.action variant={:primary} size={:sm} phx-click="new_client">
              {gettext("Create your first client")}
            </.action>
          </.panel_card>
        <% else %>
          <form
            id="roster-controls"
            phx-change="filter"
            phx-submit="filter"
            class="flex flex-col sm:flex-row gap-2 sm:items-center mb-4"
          >
            <label class="relative flex-1">
              <span class="sr-only">{gettext("Search clients by name")}</span>
              <.icon
                name="hero-magnifying-glass"
                class="w-4 h-4 absolute left-3 top-1/2 -translate-y-1/2 text-parchment-dim"
              />
              <input
                type="search"
                name="q"
                value={@query}
                phx-debounce="200"
                autocomplete="off"
                placeholder={gettext("Search by name")}
                class="w-full rounded-lg bg-ink-panel border border-ink-panel2 text-parchment text-sm pl-9 pr-3 py-2 focus:border-paprika focus:outline-none"
              />
            </label>
            <label class="flex items-center gap-2 text-sm text-parchment-dim">
              {gettext("Sort by")}
              <select
                name="sort"
                class="rounded-lg bg-ink-panel border border-ink-panel2 text-parchment text-sm pl-3 pr-9 py-2"
              >
                <option
                  :for={{value, label} <- sort_options()}
                  value={value}
                  selected={@sort == value}
                >
                  {label}
                </option>
              </select>
            </label>
          </form>

          <p :if={@rows == []} class="text-parchment-dim text-sm py-8 text-center">
            {gettext("No client matches “%{query}”.", query: @query)}
          </p>

          <%!-- From md up: one row per client. --%>
          <div
            :if={@rows != []}
            class="hidden lg:block bg-ink-panel border border-ink-panel2 rounded-xl"
          >
            <table class="w-full text-sm">
              <thead>
                <tr class="text-left text-xs uppercase tracking-wide text-parchment-dim border-b border-ink-panel2">
                  <th scope="col" class="px-4 py-3 font-semibold">{gettext("Client")}</th>
                  <th scope="col" class="hidden xl:table-cell px-3 py-3 font-semibold">
                    {gettext("Conditions")}
                  </th>
                  <th scope="col" class="px-3 py-3 font-semibold">{gettext("Last visit")}</th>
                  <th scope="col" class="px-3 py-3 font-semibold">{gettext("Next appointment")}</th>
                  <th scope="col" class="px-3 py-3 font-semibold">{gettext("Weight")}</th>
                  <th scope="col" class="px-3 py-3 font-semibold">
                    <span class="sr-only">{gettext("Unread messages")}</span>
                    <.icon name="hero-chat-bubble-left-ellipsis" class="w-4 h-4" />
                  </th>
                  <th scope="col" class="px-3 py-3">
                    <span class="sr-only">{gettext("Actions")}</span>
                  </th>
                </tr>
              </thead>
              <tbody>
                <tr
                  :for={row <- @rows}
                  id={"client-row-#{row.client.id}"}
                  class="border-b border-ink-panel2 last:border-0 hover:bg-ink-panel2/40"
                >
                  <td class="px-4 py-3">
                    <.client_name row={row} />
                  </td>
                  <td class="hidden xl:table-cell px-3 py-3">
                    <.condition_chips names={row.conditions} />
                  </td>
                  <td class="px-3 py-3 whitespace-nowrap text-parchment-dim">
                    {MehungryWeb.DateFmt.strftime(row.last_visit, "%b %-d, %Y") || "—"}
                  </td>
                  <td class="px-3 py-3 whitespace-nowrap">
                    <.next_appointment appt={row.next_appointment} tz={@tz} />
                  </td>
                  <td class="px-3 py-3 w-36"><.weight_trend trend={row.weight} /></td>
                  <td class="px-3 py-3">
                    <.unread_badge count={row.unread} client_id={row.client.id} />
                  </td>
                  <td class="px-3 py-3 text-right">
                    <.client_menu row={row} prefix="t" />
                  </td>
                </tr>
              </tbody>
            </table>
          </div>

          <%!-- Below lg (the sidebar leaves too little room for the table): one card
               per client. --%>
          <ul :if={@rows != []} class="lg:hidden space-y-3">
            <li
              :for={row <- @rows}
              id={"client-card-#{row.client.id}"}
              class="bg-ink-panel border border-ink-panel2 rounded-xl p-4"
            >
              <div class="flex items-start justify-between gap-2">
                <.client_name row={row} />
                <div class="flex items-center gap-2">
                  <.unread_badge count={row.unread} client_id={row.client.id} />
                  <.client_menu row={row} prefix="c" />
                </div>
              </div>
              <div :if={row.conditions != []} class="mt-2">
                <.condition_chips names={row.conditions} />
              </div>
              <dl class="grid grid-cols-2 gap-x-3 gap-y-2 mt-3 text-xs">
                <div>
                  <dt class="text-parchment-dim">{gettext("Last visit")}</dt>
                  <dd class="text-parchment">
                    {MehungryWeb.DateFmt.strftime(row.last_visit, "%b %-d, %Y") || "—"}
                  </dd>
                </div>
                <div>
                  <dt class="text-parchment-dim">{gettext("Next appointment")}</dt>
                  <dd><.next_appointment appt={row.next_appointment} tz={@tz} /></dd>
                </div>
                <div :if={row.weight} class="col-span-2">
                  <dt class="text-parchment-dim">{gettext("Weight")}</dt>
                  <dd><.weight_trend trend={row.weight} /></dd>
                </div>
              </dl>
              <.action
                variant={:secondary}
                size={:sm}
                navigate={~p"/nutritionist/clients/#{row.client.id}"}
                class="mt-3 w-full justify-center"
              >
                {gettext("Open file")}
              </.action>
            </li>
          </ul>
        <% end %>
      <% end %>

      <.modal
        :if={@confirm_delete_file_id}
        id="confirm-delete-file"
        size={:sm}
        show
        on_cancel={JS.push("cancel_delete_file")}
      >
        <% deleting = Enum.find(@past_clients, &(&1.id == @confirm_delete_file_id)) %>
        <h2 id="confirm-delete-file-title" class="text-lg font-bold mb-2">
          {gettext("Delete %{name}'s file?", name: deleting && deleting.full_name)}
        </h2>
        <p id="confirm-delete-file-description" class="text-parchment-dim text-sm mb-6">
          {gettext(
            "The intake, every visit and their measurements are deleted for good. Check first that you don't have to keep the record for a legal period."
          )}
        </p>
        <div class="flex flex-wrap gap-2 justify-end">
          <.action variant={:ghost} size={:sm} phx-click="cancel_delete_file">
            {gettext("Keep file")}
          </.action>
          <.action
            variant={:danger}
            size={:sm}
            phx-click="delete_file"
            phx-value-record-id={@confirm_delete_file_id}
          >
            {gettext("Delete file")}
          </.action>
        </div>
      </.modal>

      <.modal
        :if={@confirm_remove_id}
        id="confirm-remove-client"
        size={:sm}
        show
        on_cancel={JS.push("cancel_remove")}
      >
        <% removing = Enum.find(@clients, &(&1.client.id == @confirm_remove_id)) %>
        <h2 id="confirm-remove-client-title" class="text-lg font-bold mb-2">
          {gettext("Remove %{name} from your clients?",
            name: removing && ClientNames.name(removing.client, @records[removing.client.id])
          )}
        </h2>
        <p id="confirm-remove-client-description" class="text-parchment-dim text-sm mb-6">
          {gettext(
            "Their file moves to Past clients, where you can still read and print it. Messaging, meal plans and their calendar stop. They are not told by email."
          )}
        </p>
        <div class="flex flex-wrap gap-2 justify-end">
          <.action variant={:ghost} size={:sm} phx-click="cancel_remove">
            {gettext("Keep client")}
          </.action>
          <.action
            variant={:danger}
            size={:sm}
            phx-click="remove_client"
            phx-value-client-id={@confirm_remove_id}
          >
            {gettext("Remove client")}
          </.action>
        </div>
      </.modal>
    </div>
    """
  end

  attr(:view, :atom, required: true)
  attr(:current_count, :integer, required: true)
  attr(:past_count, :integer, required: true)
  attr(:deletion_requests, :integer, required: true)

  defp view_switch(assigns) do
    ~H"""
    <nav aria-label={gettext("Client lists")} class="flex gap-1 border-b border-ink-panel2 mb-4">
      <.link
        :for={
          {view, label, count, path} <- [
            {:current, gettext("Current"), @current_count, ~p"/nutritionist/clients"},
            {:past, gettext("Past clients"), @past_count, ~p"/nutritionist/clients?view=past"}
          ]
        }
        patch={path}
        aria-current={@view == view && "page"}
        class={[
          "inline-flex items-center gap-2 px-3 py-2 -mb-px border-b-2 text-sm font-medium transition-colors",
          if(@view == view,
            do: "border-paprika text-parchment",
            else: "border-transparent text-parchment-dim hover:text-parchment"
          )
        ]}
      >
        {label} <span class="text-xs text-parchment-dim">{count}</span>
        <span
          :if={view == :past && @deletion_requests > 0}
          class="inline-flex items-center justify-center min-w-5 h-5 px-1.5 rounded-full bg-red-500 text-white text-xs font-bold"
          title={gettext("Deletion requests")}
        >
          {@deletion_requests}
        </span>
      </.link>
    </nav>
    """
  end

  attr(:past_clients, :list, required: true)
  attr(:tz, :string, default: nil)

  # Files kept after a disconnect: read-only, printable, deletable (P2-04).
  defp past_clients(assigns) do
    ~H"""
    <p class="text-parchment-dim text-sm mb-4">
      {gettext(
        "People who are no longer your clients. Their files stay with you, read-only: you can open and print them, but not message them, plan for them or add visits. A client can ask you to delete their file."
      )}
    </p>
    <.panel_card :if={@past_clients == []} class="text-center py-12">
      <p class="text-parchment-dim text-sm">{gettext("No past clients.")}</p>
    </.panel_card>
    <ul :if={@past_clients != []} class="space-y-2">
      <li
        :for={record <- @past_clients}
        id={"past-client-#{record.id}"}
        class="flex flex-wrap items-center gap-3 bg-ink-panel border border-ink-panel2 rounded-xl px-4 py-3"
      >
        <div class="flex-1 min-w-0">
          <p class="text-parchment font-medium truncate">{record.full_name}</p>
          <p class="text-xs text-parchment-dim">
            <span :if={record.archived_at}>
              {gettext("Client until %{date}",
                date: MehungryWeb.LocalTime.strftime(record.archived_at, @tz, "%b %-d, %Y")
              )} ·
            </span>
            {gettext("Last visit: %{date}",
              date: MehungryWeb.DateFmt.strftime(record.last_visit, "%b %-d, %Y") || "—"
            )}
          </p>
          <p :if={record.deletion_requested_at} class="text-xs text-red-400 mt-0.5">
            <.icon name="hero-exclamation-triangle" class="w-3.5 h-3.5" />
            {gettext("Asked you to delete this file on %{date}",
              date: MehungryWeb.LocalTime.strftime(record.deletion_requested_at, @tz, "%b %-d, %Y")
            )}
          </p>
        </div>
        <div class="flex gap-2">
          <.action variant={:secondary} size={:sm} navigate={~p"/nutritionist/records/#{record.id}"}>
            {gettext("Open file")}
          </.action>
          <.action
            variant={:ghost}
            size={:sm}
            phx-click="confirm_delete_file"
            phx-value-record-id={record.id}
          >
            {gettext("Delete file")}
          </.action>
        </div>
      </li>
    </ul>
    """
  end

  # ── Roster rows (worklist P2-03) ────────────────────────────────────────────────

  defp sort_options do
    [
      {"next", gettext("Next appointment")},
      {"last_visit", gettext("Last visit")},
      {"name", gettext("Name")}
    ]
  end

  # The rows, built when the roster, the search or the order changes — not in
  # the template, where a local variable would turn off change tracking and
  # rebuild (and resend) the whole table on any unrelated change, like opening
  # a dialog.
  defp assign_rows(socket), do: assign(socket, :rows, roster_rows(socket.assigns))

  # One map per client with what the table and the cards show, filtered by the
  # search box and sorted by the picked order.
  defp roster_rows(assigns) do
    query = String.downcase(assigns.query)

    assigns.clients
    |> Enum.map(fn assignment ->
      client = assignment.client
      info = Map.get(assigns.overview, client.id, %{})

      %{
        client: client,
        name: ClientNames.name(client, assigns.records[client.id]),
        nameless: ClientNames.missing?(client, assigns.records[client.id]),
        unclaimed: Accounts.managed_unclaimed?(client),
        record: assigns.records[client.id],
        unread: Map.get(assigns.unread, client.id, 0),
        conditions: Map.get(info, :conditions, []),
        last_visit: info[:last_visit],
        next_appointment: info[:next_appointment],
        weight:
          MehungryWeb.MeasurementChart.trend(Map.get(info, :weights, []), "weight_kg", %{
            goal_type: info[:goal_type]
          })
      }
    end)
    |> Enum.filter(&(query == "" or String.contains?(String.downcase(&1.name || ""), query)))
    |> sort_rows(assigns.sort)
  end

  defp sort_rows(rows, "name"), do: Enum.sort_by(rows, &String.downcase(&1.name || ""))

  # Most recent visit first; never-seen clients last.
  defp sort_rows(rows, "last_visit") do
    {seen, unseen} = Enum.split_with(rows, & &1.last_visit)
    Enum.sort_by(seen, & &1.last_visit, {:desc, Date}) ++ sort_rows(unseen, "name")
  end

  # Soonest appointment first; clients with none after, by name.
  defp sort_rows(rows, _next) do
    {booked, rest} = Enum.split_with(rows, & &1.next_appointment)
    Enum.sort_by(booked, & &1.next_appointment.at, NaiveDateTime) ++ sort_rows(rest, "name")
  end

  # The row's next step (9-F), from what the roster already loads: the same
  # order as the client file's header button, as far as the list can tell.
  defp next_step_line(%{unclaimed: true}), do: gettext("Next: send their link")
  defp next_step_line(%{nameless: true}), do: gettext("Next: add their name")

  defp next_step_line(%{next_appointment: %{at: at}}),
    do:
      gettext("Next appointment: %{when}",
        when: MehungryWeb.DateFmt.strftime(at, "%a %-d %b")
      )

  defp next_step_line(%{last_visit: nil}), do: gettext("Next: book a first visit")
  defp next_step_line(_row), do: nil

  attr(:row, :map, required: true)

  defp client_name(assigns) do
    ~H"""
    <.link
      navigate={~p"/nutritionist/clients/#{@row.client.id}"}
      class="group flex items-center gap-3 min-w-0"
    >
      <%= if @row.client.profile_pic do %>
        <img src={@row.client.profile_pic} alt="" class="w-9 h-9 rounded-full object-cover shrink-0" />
      <% else %>
        <.avatar name={@row.name} email={ClientNames.email(@row.client)} size={:sm} />
      <% end %>
      <span class="min-w-0">
        <span class="block text-parchment font-medium truncate group-hover:underline">
          {@row.name}
        </span>
        <span
          :if={@row.unclaimed}
          class="flex items-center gap-1 text-xs text-parchment-dim whitespace-nowrap"
        >
          <.icon name="hero-clock" class="w-3 h-3" /> {gettext("Not connected yet")}
        </span>
        <span :if={!@row.unclaimed && is_nil(@row.record)} class="block text-xs text-parchment-dim">
          {gettext("No file yet")}
        </span>
        <%!-- 9-F: a client known only by their email. --%>
        <span
          :if={@row.nameless && !@row.unclaimed}
          class="flex items-center gap-1 text-xs text-status-warn whitespace-nowrap"
        >
          <.icon name="hero-exclamation-triangle" class="w-3 h-3" /> {gettext("No name yet")}
        </span>
        <span :if={next_step_line(@row)} class="block text-xs text-parchment-dim truncate">
          {next_step_line(@row)}
        </span>
      </span>
    </.link>
    """
  end

  # One way to add a client (5-D): create a file now, invite by email, or import.
  defp add_client_menu(assigns) do
    ~H"""
    <div class="relative">
      <.action
        id="add-client"
        variant={:primary}
        size={:sm}
        phx-click={JS.toggle(to: "#add-client-menu")}
        aria-haspopup="menu"
        aria-controls="add-client-menu"
      >
        <.icon name="hero-plus" class="w-4 h-4" /> {gettext("Add client")}
      </.action>
      <div
        id="add-client-menu"
        role="menu"
        phx-click-away={JS.hide(to: "#add-client-menu")}
        class="hidden absolute right-0 z-20 mt-2 w-72 rounded-xl border border-ink-panel2 bg-ink-panel p-1 shadow-lg"
      >
        <button
          type="button"
          role="menuitem"
          id="add-client-create"
          phx-click={JS.hide(to: "#add-client-menu") |> JS.push("new_client")}
          class="block w-full rounded-lg px-3 py-2 text-left hover:bg-ink-panel2"
        >
          <span class="block text-sm font-medium text-parchment">{gettext("Create a client file")}</span>
          <span class="block text-xs text-parchment-dim">
            {gettext("Start planning now; send them a link to join later.")}
          </span>
        </button>
        <.link
          role="menuitem"
          navigate={~p"/nutritionist/invitations"}
          class="block rounded-lg px-3 py-2 hover:bg-ink-panel2"
        >
          <span class="block text-sm font-medium text-parchment">{gettext("Invite by email")}</span>
          <span class="block text-xs text-parchment-dim">
            {gettext("Someone already on m3hungry, or who booked with you.")}
          </span>
        </.link>
        <.link
          role="menuitem"
          patch={~p"/nutritionist/clients/import"}
          class="block rounded-lg px-3 py-2 hover:bg-ink-panel2"
        >
          <span class="block text-sm font-medium text-parchment">{gettext("Import from CSV")}</span>
          <span class="block text-xs text-parchment-dim">
            {gettext("A dietary history exported from a spreadsheet.")}
          </span>
        </.link>
      </div>
    </div>
    """
  end

  attr(:names, :list, required: true)

  defp condition_chips(assigns) do
    assigns = assign(assigns, shown: Enum.take(assigns.names, 2), more: length(assigns.names) - 2)

    ~H"""
    <span :if={@names == []} class="text-parchment-dim">—</span>
    <span :if={@names != []} class="flex flex-wrap gap-1" title={Enum.join(@names, ", ")}>
      <span
        :for={name <- @shown}
        class="text-xs px-2 py-0.5 rounded-full bg-ink-panel2 text-parchment max-w-[11rem] truncate"
      >
        {name}
      </span>
      <span :if={@more > 0} class="text-xs px-1.5 py-0.5 text-parchment-dim">+{@more}</span>
    </span>
    """
  end

  attr(:appt, :map, default: nil)
  attr(:tz, :string, default: nil)

  defp next_appointment(assigns) do
    ~H"""
    <span :if={is_nil(@appt)} class="text-parchment-dim">—</span>
    <span :if={@appt} class="inline-flex items-center gap-1.5 text-parchment">
      <%= if @appt.status == "requested" do %>
        <.icon name="hero-clock" class="w-4 h-4 text-warning-500 shrink-0" />
        <span class="sr-only">{gettext("Requested:")}</span>
      <% else %>
        <.icon name="hero-check-circle" class="w-4 h-4 text-basil shrink-0" />
        <span class="sr-only">{gettext("Confirmed:")}</span>
      <% end %>
      {MehungryWeb.LocalTime.strftime(@appt.at, @tz, "%a %b %-d, %H:%M")}
    </span>
    """
  end

  attr(:trend, :map, default: nil)

  defp weight_trend(assigns) do
    ~H"""
    <span :if={is_nil(@trend)} class="text-parchment-dim">—</span>
    <div :if={@trend}>
      <span class="text-parchment whitespace-nowrap">{@trend.current}</span>
      <span
        :if={@trend.delta}
        class={[
          "text-xs whitespace-nowrap ml-1",
          @trend.tone == :good && "text-basil",
          @trend.tone == :bad && "text-red-400",
          @trend.tone == :flat && "text-parchment-dim"
        ]}
      >
        {@trend.arrow} {@trend.delta}
      </span>
      <div :if={@trend.spark} class="w-28">{@trend.spark}</div>
    </div>
    """
  end

  attr(:count, :integer, required: true)
  attr(:client_id, :integer, required: true)

  defp unread_badge(assigns) do
    ~H"""
    <.link
      :if={@count > 0}
      navigate={~p"/nutritionist/clients/#{@client_id}?tab=messages"}
      class="inline-flex items-center justify-center min-w-6 h-6 px-1.5 rounded-full bg-red-500 text-white text-xs font-bold"
      title={gettext("Unread messages")}
    >
      {@count}
      <span class="sr-only">{gettext("unread messages")}</span>
    </.link>
    """
  end

  attr(:row, :map, required: true)
  attr(:prefix, :string, required: true)

  # The ⋯ menu: everything except opening the file, which is the row's own link.
  defp client_menu(assigns) do
    assigns = assign(assigns, :menu_id, "client-menu-#{assigns.prefix}-#{assigns.row.client.id}")

    ~H"""
    <div class="relative inline-block text-left">
      <button
        type="button"
        id={"#{@menu_id}-button"}
        aria-haspopup="true"
        aria-controls={@menu_id}
        aria-label={gettext("More actions for %{name}", name: @row.name)}
        class="p-1.5 rounded-lg text-parchment-dim hover:text-parchment hover:bg-ink-panel2 transition"
        phx-click={JS.toggle(to: "##{@menu_id}") |> JS.focus_first(to: "##{@menu_id}")}
      >
        <.icon name="hero-ellipsis-horizontal" class="w-5 h-5" />
      </button>
      <div
        id={@menu_id}
        class="hidden absolute right-0 z-20 mt-1 w-52 rounded-lg bg-ink-panel border border-ink-panel2 shadow-xl py-1 text-sm text-left"
        phx-click-away={JS.hide(to: "##{@menu_id}")}
        phx-window-keydown={JS.hide(to: "##{@menu_id}")}
        phx-key="Escape"
      >
        <.link
          navigate={~p"/nutritionist/clients/#{@row.client.id}/plan"}
          class="flex items-center gap-2 px-3 py-2 text-parchment hover:bg-ink-panel2"
        >
          <.icon name="hero-calendar-days" class="w-4 h-4" /> {gettext("View plan")}
        </.link>
        <.link
          :if={@row.record}
          navigate={~p"/nutritionist/records/#{@row.record.id}"}
          class="flex items-center gap-2 px-3 py-2 text-parchment hover:bg-ink-panel2"
        >
          <.icon name="hero-printer" class="w-4 h-4" /> {gettext("Printable record")}
        </.link>
        <button
          :if={@row.unclaimed}
          type="button"
          phx-click={JS.hide(to: "##{@menu_id}") |> JS.push("regenerate_link")}
          phx-value-client-id={@row.client.id}
          class="w-full flex items-center gap-2 px-3 py-2 text-parchment hover:bg-ink-panel2"
        >
          <.icon name="hero-link" class="w-4 h-4" /> {gettext("Get their link")}
        </button>
        <button
          type="button"
          phx-click={JS.hide(to: "##{@menu_id}") |> JS.push("confirm_remove")}
          phx-value-client-id={@row.client.id}
          class="w-full flex items-center gap-2 px-3 py-2 text-red-400 hover:bg-ink-panel2"
        >
          <.icon name="hero-user-minus" class="w-4 h-4" /> {gettext("Remove client")}
        </button>
      </div>
    </div>
    """
  end

  defp import_panel(assigns) do
    ~H"""
    <.panel_card class="mb-6">
      <%= if @preview do %>
        <h2 class="text-lg font-bold text-parchment mb-3">
          {gettext("Preview import")}
        </h2>
        <dl class="grid grid-cols-2 gap-y-2 text-sm mb-4">
          <dt class="text-parchment-dim">{gettext("Client account")}</dt>
          <dd class="text-parchment">{@linked_user_label || gettext("— not selected —")}</dd>
          <dt class="text-parchment-dim">{gettext("Client")}</dt>
          <dd class="text-parchment">{@preview.full_name}</dd>
          <dt class="text-parchment-dim">{gettext("Consultation notes")}</dt>
          <dd class="text-parchment">{@preview.notes_count}</dd>
          <dt class="text-parchment-dim">{gettext("BMI / Weight")}</dt>
          <dd class="text-parchment">{@preview.bmi || "—"} / {@preview.weight_kg || "—"} kg</dd>
          <dt class="text-parchment-dim">{gettext("Goal")}</dt>
          <dd class="text-parchment">{@preview.goal || "—"}</dd>
          <dt class="text-parchment-dim">{gettext("Visit range")}</dt>
          <dd class="text-parchment">
            {fmt_date(@preview.first_visit)} – {fmt_date(@preview.last_visit)}
          </dd>
        </dl>

        {client_select(assigns)}

        <%= if is_nil(@linked_user_id) do %>
          <p class="text-red-400 text-xs mb-3">
            {gettext("Select the m3hungry client this record belongs to — records can't be headless.")}
          </p>
        <% end %>

        <div class="flex gap-2">
          <.action
            variant={:primary}
            size={:sm}
            phx-click="confirm_import"
            disabled={is_nil(@linked_user_id)}
          >
            {gettext("Confirm & import")}
          </.action>
          <.action variant={:ghost} size={:sm} phx-click="cancel_import">
            {gettext("Cancel")}
          </.action>
        </div>
      <% else %>
        <h2 class="text-lg font-bold text-parchment mb-3">
          {gettext("Import dietary-history CSV")}
        </h2>

        {client_select(assigns)}

        <form id="csv-import-form" phx-change="validate" phx-submit="preview" class="mt-4">
          <div class="mb-3" phx-drop-target={@uploads.csv.ref}>
            <label
              for={@uploads.csv.ref}
              class="flex flex-col items-center justify-center gap-1 border-2 border-dashed border-ink-panel2 rounded-xl px-4 py-8 text-center cursor-pointer hover:border-paprika-soft transition-colors"
            >
              <span class="text-parchment text-sm font-medium">
                {gettext("Drag & drop a CSV file here")}
              </span>
              <span class="text-parchment-dim text-xs">{gettext("or click to browse your files")}</span>
              <.live_file_input upload={@uploads.csv} class="sr-only" />
            </label>
          </div>
          <%= for entry <- @uploads.csv.entries do %>
            <p class="text-parchment text-xs mb-2">
              {gettext("Selected: %{name}", name: entry.client_name)}
            </p>
            <%= for err <- upload_errors(@uploads.csv, entry) do %>
              <p class="text-red-400 text-xs">{error_to_string(err)}</p>
            <% end %>
          <% end %>
          <div class="flex gap-2">
            <.action variant={:primary} size={:sm} type="submit">{gettext("Preview")}</.action>
            <.action variant={:ghost} size={:sm} type="button" phx-click="cancel_import">
              {gettext("Cancel")}
            </.action>
          </div>
        </form>
      <% end %>
    </.panel_card>
    """
  end

  # Required client-account picker — a record is never headless.
  defp client_select(assigns) do
    assigns = assign(assigns, :options, assigned_client_options(assigns.clients))

    ~H"""
    <div class="bg-ink rounded-lg p-3">
      <label class="block text-xs text-parchment-dim mb-1">
        {gettext("m3hungry client (required)")}
      </label>
      <form id="pick-client-form" phx-change="pick_client">
        <select
          name="user_id"
          class="w-full bg-ink-panel border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm"
        >
          <option value="">{gettext("— select a client —")}</option>
          <%= for {label, id} <- @options do %>
            <option value={id} selected={@linked_user_id == id}>{label}</option>
          <% end %>
        </select>
      </form>

      <p class="text-xs text-parchment-dim mt-2">
        <%= if @linked_user_id do %>
          {gettext("Linked to %{label}.", label: @linked_user_label)}
        <% else %>
          {gettext("Pick the registered client this dietary history belongs to.")}
        <% end %>
      </p>
    </div>
    """
  end

  defp fmt_date(nil), do: "—"
  defp fmt_date(%Date{} = d), do: MehungryWeb.DateFmt.strftime(d, "%b %d, %Y")

  defp error_to_string(:too_large), do: gettext("File is too large (max 5MB).")
  defp error_to_string(:not_accepted), do: gettext("Only .csv files are accepted.")
  defp error_to_string(:too_many_files), do: gettext("Please choose a single file.")
  defp error_to_string(other), do: to_string(other)
end
