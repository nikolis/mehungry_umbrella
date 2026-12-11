defmodule MehungryWeb.NutritionistLive.Messages do
  @moduledoc """
  All conversations in one place (worklist 5-K, the sidebar's "Messages"): each
  current client with a message, newest first — the latest line, when, and how
  many of theirs are unread. A row opens the conversation on the client file's
  Messages tab (`Professionals.message_threads/1`).
  """
  use MehungryWeb, :live_view

  alias Mehungry.Professionals

  @impl true
  def mount(_params, _session, socket) do
    professional_id = socket.assigns.current_user.id
    if connected?(socket), do: Professionals.subscribe_to_messages(professional_id)

    {:ok,
     socket
     |> assign(:page_title, gettext("Messages"))
     |> assign(:full_names, Professionals.client_full_names(professional_id))
     |> load()}
  end

  defp load(socket),
    do: assign(socket, :threads, Professionals.message_threads(socket.assigns.current_user.id))

  @impl true
  def handle_info({:assignment_message, _message}, socket), do: {:noreply, load(socket)}
  def handle_info(_msg, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-3xl">
      <.page_header
        title={gettext("Messages")}
        subtitle={gettext("Your conversations with clients, newest first.")}
      />

      <p :if={@threads == []} id="no-threads" class="text-parchment-dim text-sm">
        {gettext("No messages yet. Write to a client from their file, on the Messages tab.")}
      </p>

      <ul
        :if={@threads != []}
        id="message-threads"
        class="divide-y divide-ink-panel2 rounded-xl border border-ink-panel2 bg-ink-panel"
      >
        <li :for={t <- @threads} id={"thread-#{t.client.id}"}>
          <.link
            navigate={~p"/nutritionist/clients/#{t.client.id}?#{[tab: "messages"]}"}
            class="flex items-start gap-3 px-4 py-3 hover:bg-ink-panel2/40"
          >
            <span class="min-w-0 flex-1">
              <span class={[
                "block truncate",
                if(t.unread > 0, do: "font-semibold text-parchment", else: "text-parchment")
              ]}>
                {MehungryWeb.ClientNames.name(t.client, @full_names)}
              </span>
              <%!-- As on the client file's Messages tab: a client with no login
                   yet can't read this thread (8-E). --%>
              <span
                :if={Mehungry.Accounts.managed_unclaimed?(t.client)}
                id={"thread-no-login-#{t.client.id}"}
                class="mt-0.5 inline-flex items-center gap-1 rounded border border-status-warn/50 px-1.5 py-px text-xs text-status-warn"
              >
                <.icon name="hero-eye-slash" class="w-3 h-3" />
                {gettext("Can't read this yet — not connected")}
              </span>
              <span class="block truncate text-sm text-parchment-dim">
                <span :if={t.last.sender_user_id == @current_user.id}>{gettext("You:")}</span>
                {t.last.body}
              </span>
            </span>
            <span class="flex flex-col items-end gap-1 shrink-0">
              <span class="text-xs text-parchment-dim tabular-nums">
                {MehungryWeb.LocalTime.strftime(t.last.inserted_at, @tz, "%a %-d %b, %H:%M")}
              </span>
              <span
                :if={t.unread > 0}
                class="min-w-[1.25rem] text-center rounded-full bg-paprika px-1.5 text-xs font-bold text-ink tabular-nums"
              >
                {t.unread}
              </span>
            </span>
          </.link>
        </li>
      </ul>
    </div>
    """
  end
end
