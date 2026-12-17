defmodule MehungryWeb.NutritionistLive.ResearchExtensionLive do
  @moduledoc """
  The workspace page of the **research browser extension**
  (`/nutritionist/research/extension`): what it does, where to get it, and how
  many browsers are connected to this account, with one button to disconnect
  them all (`Accounts.delete_extension_tokens/1`). Connecting itself starts in
  the extension (`MehungryWeb.ExtensionConnectController`).
  """
  use MehungryWeb, :live_view

  alias Mehungry.Accounts

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Browser extension"))
     |> assign(:store_url, Application.get_env(:mehungry_web, :browser_extension_store_url))
     |> assign_connected()}
  end

  @impl true
  def handle_event("disconnect_all", _params, socket) do
    Accounts.delete_extension_tokens(socket.assigns.current_user)

    {:noreply,
     socket
     |> assign_connected()
     |> put_flash(:info, gettext("The extension is disconnected in every browser."))}
  end

  defp assign_connected(socket) do
    assign(socket, :connected, Accounts.count_extension_tokens(socket.assigns.current_user))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-3xl">
      <.page_header
        title={gettext("Browser extension")}
        subtitle={
          gettext(
            "Keep notes while you read a paper on PubMed, PubMed Central or the journal's own site. Mark a passage, write your note, and it is in your research library."
          )
        }
        class="mb-5"
      />

      <section class="mb-6 p-4 rounded-xl bg-ink-panel2 border border-ink-panel2">
        <h2 class="text-base font-semibold text-parchment mb-2">{gettext("How it works")}</h2>
        <ol class="list-decimal pl-5 space-y-1.5 text-sm text-parchment-dim">
          <li>{gettext("Add the extension to Chrome and press Connect in its side panel.")}</li>
          <li>{gettext("Open a paper. Select a passage and press “Add note”.")}</li>
          <li>
            {gettext(
              "The paper is saved to your papers and the note to your notes. When you open the page again, your passages are marked."
            )}
          </li>
        </ol>
        <a
          :if={@store_url}
          id="extension-store-link"
          href={@store_url}
          target="_blank"
          rel="noopener"
          class="mt-4 inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-sm font-medium bg-basil text-ink hover:bg-basil/90"
        >
          <.icon name="hero-arrow-down-tray" class="w-4 h-4" /> {gettext("Add to Chrome")}
        </a>
        <p :if={is_nil(@store_url)} class="mt-4 text-sm text-parchment-dim">
          {gettext("The extension is not in the Chrome Web Store yet.")}
        </p>
      </section>

      <section
        id="extension-connections"
        class="p-4 rounded-xl bg-ink-panel2 border border-ink-panel2"
      >
        <h2 class="text-base font-semibold text-parchment mb-2">{gettext("Connected browsers")}</h2>
        <p :if={@connected == 0} class="text-sm text-parchment-dim">
          {gettext("No browser is connected to your account.")}
        </p>
        <div :if={@connected > 0} class="flex flex-wrap items-center gap-3">
          <p class="text-sm text-parchment-dim">
            {ngettext(
              "%{count} browser is connected to your account.",
              "%{count} browsers are connected to your account.",
              @connected
            )}
          </p>
          <button
            id="extension-disconnect-all"
            type="button"
            phx-click="disconnect_all"
            data-confirm={
              gettext("Disconnect the extension in every browser? Your notes and papers stay.")
            }
            class="px-3 py-1.5 rounded-lg text-sm border border-ink text-parchment hover:border-paprika hover:text-paprika"
          >
            {gettext("Disconnect all")}
          </button>
        </div>
        <p class="mt-3 text-xs text-parchment-dim">
          {gettext(
            "The extension can only reach your research library: saved papers and notes. A connection ends by itself after 90 days, or when you change your password."
          )}
        </p>
      </section>
    </div>
    """
  end
end
