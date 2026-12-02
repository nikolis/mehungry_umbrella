defmodule MehungryWeb.AiBotLive.SocialAccounts do
  use MehungryWeb, :live_view
  import MehungryWeb.FormatHelpers, only: [month_name: 1]

  alias Mehungry.{Accounts, Languages}
  alias Mehungry.AI.Bot
  alias Mehungry.Social.Pinterest
  alias MehungryWeb.PinterestComponents

  @impl true
  def mount(_params, _session, socket) do
    today = Date.utc_today()
    config = Bot.get_active_config_for_month(today.month, today.year)
    languages = Languages.list_languages()

    if config do
      bot_user = Accounts.get_user!(config.bot_user_id)
      {boards, boards_error} = fetch_boards(bot_user)

      {:ok,
       socket
       |> assign(:config, config)
       |> assign(:bot_user, bot_user)
       |> assign(:languages, languages)
       |> assign(:pinterest_boards, boards)
       |> assign(:pinterest_boards_error, boards_error)
       |> assign(:show_create_board, false)
       |> assign(:page_title, "Bot Social Accounts")}
    else
      {:ok,
       socket
       |> assign(:config, nil)
       |> assign(:bot_user, nil)
       |> assign(:languages, languages)
       |> assign(:pinterest_boards, [])
       |> assign(:pinterest_boards_error, nil)
       |> assign(:show_create_board, false)
       |> assign(:page_title, "Bot Social Accounts")}
    end
  end

  # Distinguishes an API/auth failure (surface "reconnect") from a genuinely
  # empty board list (surface "create your first board").
  defp fetch_boards(bot_user) do
    case Pinterest.get_boards(bot_user) do
      {:ok, boards} -> {boards, nil}
      {:error, :not_connected} -> {[], nil}
      {:error, _reason} -> {[], :fetch_failed}
    end
  end

  @impl true
  def handle_event("select_instagram_account", %{"page_id" => page_id}, socket) do
    case Mehungry.Social.Instagram.connect_from_facebook_pages(socket.assigns.bot_user, page_id) do
      {:ok, bot_user} ->
        {:noreply,
         socket
         |> assign(:bot_user, bot_user)
         |> put_flash(:info, "Instagram account changed.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "That Instagram account is no longer available.")}
    end
  end

  def handle_event("save_facebook_pages", %{"facebook_pages" => pages}, socket) do
    config = socket.assigns.config
    clean = Map.reject(pages, fn {_, v} -> v == "" end)

    case Bot.update_bot_config(config, %{facebook_page_ids: clean}) do
      {:ok, updated} ->
        {:noreply,
         socket
         |> assign(:config, updated)
         |> put_flash(:info, "Facebook pages saved.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Failed to save Facebook pages.")}
    end
  end

  @impl true
  def handle_event("save_pinterest_boards", %{"pinterest_boards" => boards}, socket) do
    config = socket.assigns.config
    clean = Map.reject(boards, fn {_, v} -> v == "" end)

    case Bot.update_bot_config(config, %{pinterest_board_ids: clean}) do
      {:ok, updated} ->
        {:noreply,
         socket
         |> assign(:config, updated)
         |> put_flash(:info, "Pinterest boards saved.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Failed to save Pinterest boards.")}
    end
  end

  @impl true
  def handle_event("toggle_create_board", _params, socket) do
    {:noreply, assign(socket, :show_create_board, !socket.assigns.show_create_board)}
  end

  @impl true
  def handle_event("create_pinterest_board", %{"board" => board_params}, socket) do
    bot_user = socket.assigns.bot_user

    case Pinterest.create_board(bot_user, board_params) do
      {:ok, board} ->
        # Use the board Pinterest just returned rather than re-fetching the
        # eventually-consistent list (which usually omits it for a short window).
        boards = prepend_board(socket.assigns.pinterest_boards, board)

        {:noreply,
         socket
         |> assign(:pinterest_boards, boards)
         |> assign(:pinterest_boards_error, nil)
         |> assign(:show_create_board, false)
         |> put_flash(:info, "Pinterest board \"#{board["name"]}\" created.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed to create board: #{reason}")}
    end
  end

  defp prepend_board(boards, board) do
    [board | Enum.reject(boards, &(&1["id"] == board["id"]))]
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <div class="flex items-center gap-3 mb-6">
        <.link
          navigate={~p"/professional/ai-bot"}
          class="p-1.5 rounded-lg text-parchment-dim hover:text-white hover:bg-ink-panel transition-colors"
        >
          <.icon name="hero-arrow-left" class="h-5 w-5" />
        </.link>
        <div>
          <h1 class="text-xl font-bold text-white">Bot Social Accounts</h1>
          <p class="text-sm text-parchment-dim mt-0.5">
            Connection status and per-language publish targets
          </p>
        </div>
      </div>

      <%= if is_nil(@config) do %>
        <div class="bg-amber-500/10 border border-amber-500/30 rounded-xl px-4 py-3 text-amber-300 text-sm">
          No active bot configuration found for this month. <.link
            navigate={~p"/professional/ai-bot/new"}
            class="underline ml-1"
          >Create one</.link>.
        </div>
      <% else %>
        <div class="mb-5 bg-ink-panel border border-ink-panel2/60 rounded-xl px-4 py-3 text-sm text-parchment">
          Configuring accounts for bot user:
          <strong class="text-white">{@bot_user.name || @bot_user.email}</strong>
          <span class="text-parchment-dim ml-1">({@config.theme} · {month_name(@config.month)} {@config.year})</span>
        </div>

        <!-- Connection status cards -->
        <div class="grid grid-cols-3 gap-4 mb-8">
          <.platform_card
            name="Instagram"
            icon="📸"
            connected={Mehungry.Social.Instagram.token_status(@bot_user) in [:connected, :expiring]}
            detail={instagram_detail(@bot_user)}
            connect_url={~p"/auth/bot/target/#{@bot_user.id}/instagram"}
          />
          <.platform_card
            name="Facebook"
            icon="📘"
            connected={map_non_empty?(@bot_user.facebook_token)}
            detail={facebook_detail(@bot_user)}
            connect_url={~p"/auth/bot/target/#{@bot_user.id}/facebook"}
          />
          <.platform_card
            name="Pinterest"
            icon="📌"
            connected={map_non_empty?(@bot_user.pinterest_token)}
            detail={
              cond do
                @pinterest_boards_error -> "Could not load boards — reconnect"
                @pinterest_boards != [] -> "#{length(@pinterest_boards)} board(s) available"
                true -> nil
              end
            }
            connect_url={~p"/auth/bot/target/#{@bot_user.id}/pinterest"}
          />
        </div>

        <!-- Instagram account chooser (only when several Pages have one linked) -->
        <div
          :if={
            Mehungry.Social.Instagram.token_status(@bot_user) in [:connected, :expiring] and
              length(Mehungry.Social.Instagram.linked_accounts(@bot_user)) > 1
          }
          class="bg-ink-panel border border-ink-panel2 rounded-xl p-5 mb-8"
        >
          <h3 class="text-sm font-semibold text-white">Instagram account</h3>
          <p class="text-xs text-parchment-dim mt-1">
            Several of this bot user's Facebook Pages have an Instagram account linked. All bot
            posts go to the one chosen here.
          </p>
          <MehungryWeb.InstagramAccountPicker.picker
            id="bot-instagram-account-picker"
            accounts={Mehungry.Social.Instagram.linked_accounts(@bot_user)}
            selected={(@bot_user.instagram_token || %{})["facebook_page_id"]}
          />
        </div>

        <!-- Facebook per-language page selector -->
        <%= if map_non_empty?(@bot_user.facebook_token) do %>
          <div class="bg-ink-panel border border-ink-panel2/60 rounded-xl p-5 mb-5">
            <h2 class="text-sm font-semibold text-white mb-1">Facebook — Page per Language</h2>
            <p class="text-xs text-parchment-dim mb-4">
              Choose which Facebook page to post to for each language. Leave blank to skip that language.
            </p>
            <form phx-submit="save_facebook_pages" class="space-y-3">
              <%= for lang <- @languages do %>
                <div class="flex items-center gap-3">
                  <span class="w-10 text-xs font-semibold text-parchment-dim uppercase flex-shrink-0">
                    {lang.name}
                  </span>
                  <select
                    name={"facebook_pages[#{lang.name}]"}
                    class="flex-1 bg-ink-panel2 border border-ink-panel2 rounded-lg text-parchment text-sm px-3 py-2 focus:border-paprika focus:outline-none"
                  >
                    <option value="">— not set —</option>
                    <%= for {page_name, page} <- @bot_user.facebook_token do %>
                      <option
                        value={page["id"]}
                        selected={get_in(@config.facebook_page_ids || %{}, [lang.name]) == page["id"]}
                      >
                        {page_name} ({page["id"]})
                      </option>
                    <% end %>
                  </select>
                  <%= if get_in(@config.facebook_page_ids || %{}, [lang.name]) do %>
                    <.icon name="hero-check-circle" class="h-4 w-4 text-emerald-400 flex-shrink-0" />
                  <% else %>
                    <.icon name="hero-minus-circle" class="h-4 w-4 text-parchment-dim flex-shrink-0" />
                  <% end %>
                </div>
              <% end %>
              <div class="pt-2">
                <button
                  type="submit"
                  class="flex items-center gap-1.5 px-4 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-white text-sm font-medium transition-colors"
                >
                  <.icon name="hero-check" class="h-4 w-4" /> Save Facebook Pages
                </button>
              </div>
            </form>
          </div>
        <% end %>

        <!-- Pinterest per-language board selector -->
        <%= if map_non_empty?(@bot_user.pinterest_token) and @pinterest_boards_error do %>
          <div class="bg-ink-panel border border-amber-700/60 rounded-xl p-5 mb-5">
            <h2 class="text-sm font-semibold text-white mb-1">Pinterest — Boards</h2>
            <p class="text-xs text-amber-400 mb-4">
              Could not load boards from Pinterest — the token is likely expired or invalid.
              Reconnect the account to continue.
            </p>
            <.link
              href={~p"/auth/bot/target/#{@bot_user.id}/pinterest"}
              class="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-white text-sm font-medium transition-colors"
            >
              Reconnect Pinterest
            </.link>
          </div>
        <% end %>

        <%= if map_non_empty?(@bot_user.pinterest_token) and is_nil(@pinterest_boards_error) and
              @pinterest_boards == [] do %>
          <div class="bg-ink-panel border border-ink-panel2/60 rounded-xl p-5 mb-5">
            <h2 class="text-sm font-semibold text-white mb-1">Pinterest — Boards</h2>
            <p class="text-xs text-parchment-dim mb-4">
              No boards on this account yet. Create one to configure per-language pinning.
            </p>
            <div class="max-w-md">
              <PinterestComponents.board_form />
            </div>
          </div>
        <% end %>

        <%= if map_non_empty?(@bot_user.pinterest_token) and @pinterest_boards != [] do %>
          <div class="bg-ink-panel border border-ink-panel2/60 rounded-xl p-5 mb-5">
            <h2 class="text-sm font-semibold text-white mb-1">Pinterest — Board per Language</h2>
            <p class="text-xs text-parchment-dim mb-4">
              Choose which Pinterest board to pin to for each language. Leave blank to skip that language.
            </p>
            <div class="grid sm:grid-cols-2 gap-2 mb-5">
              <%= for board <- @pinterest_boards do %>
                <PinterestComponents.board_card board={board} />
              <% end %>
            </div>
            <form phx-submit="save_pinterest_boards" class="space-y-3">
              <%= for lang <- @languages do %>
                <div class="flex items-center gap-3">
                  <span class="w-10 text-xs font-semibold text-parchment-dim uppercase flex-shrink-0">
                    {lang.name}
                  </span>
                  <select
                    name={"pinterest_boards[#{lang.name}]"}
                    class="flex-1 bg-ink-panel2 border border-ink-panel2 rounded-lg text-parchment text-sm px-3 py-2 focus:border-paprika focus:outline-none"
                  >
                    <option value="">— not set —</option>
                    <%= for board <- @pinterest_boards do %>
                      <option
                        value={board["id"]}
                        selected={
                          get_in(@config.pinterest_board_ids || %{}, [lang.name]) == board["id"]
                        }
                      >
                        {board["name"]}
                      </option>
                    <% end %>
                  </select>
                  <%= if get_in(@config.pinterest_board_ids || %{}, [lang.name]) do %>
                    <.icon name="hero-check-circle" class="h-4 w-4 text-emerald-400 flex-shrink-0" />
                  <% else %>
                    <.icon name="hero-minus-circle" class="h-4 w-4 text-parchment-dim flex-shrink-0" />
                  <% end %>
                </div>
              <% end %>
              <div class="pt-2">
                <button
                  type="submit"
                  class="flex items-center gap-1.5 px-4 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-white text-sm font-medium transition-colors"
                >
                  <.icon name="hero-check" class="h-4 w-4" /> Save Pinterest Boards
                </button>
              </div>
            </form>
            <div class="mt-4 pt-4 border-t border-ink-panel2/60">
              <button
                phx-click="toggle_create_board"
                class="flex items-center gap-1.5 text-sm text-parchment-dim hover:text-white transition-colors"
              >
                <.icon name="hero-plus" class="h-4 w-4" /> New board
              </button>
              <%= if @show_create_board do %>
                <div class="mt-3 max-w-md">
                  <PinterestComponents.board_form />
                </div>
              <% end %>
            </div>
          </div>
        <% end %>

        <!-- Pinterest not connected notice -->
        <%= if not map_non_empty?(@bot_user.pinterest_token) do %>
          <div class="bg-ink-panel/50 border border-ink-panel2/40 rounded-xl p-5 mb-5 text-parchment-dim text-sm">
            Connect Pinterest to configure per-language boards.
          </div>
        <% end %>
      <% end %>
    </div>
    """
  end

  attr :name, :string, required: true
  attr :icon, :string, required: true
  attr :connected, :boolean, required: true
  attr :detail, :string, default: nil
  attr :connect_url, :string, required: true

  defp platform_card(assigns) do
    ~H"""
    <div class="bg-ink-panel border border-ink-panel2/60 rounded-xl p-4">
      <div class="flex items-center gap-2 mb-3">
        <span class="text-xl">{@icon}</span>
        <h3 class="font-semibold text-white text-sm">{@name}</h3>
        <span class={[
          "ml-auto inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-semibold border",
          if(@connected,
            do: "bg-emerald-500/20 text-emerald-400 border-emerald-500/30",
            else: "bg-ink-panel2/50 text-parchment-dim border-ink-panel2/40"
          )
        ]}>
          {if @connected, do: "Connected", else: "Not connected"}
        </span>
      </div>
      <%= if @detail do %>
        <p class="text-xs text-parchment-dim mb-3">{@detail}</p>
      <% end %>
      <a
        href={@connect_url}
        class="flex items-center justify-center gap-1.5 px-3 py-1.5 rounded-lg border border-ink-panel2 text-parchment hover:text-white hover:border-ink-panel2 text-xs font-medium transition-colors w-full"
      >
        {if @connected, do: "Reconnect", else: "Connect"}
      </a>
    </div>
    """
  end

  defp instagram_detail(bot_user) do
    token = bot_user.instagram_token || %{}
    user_id = Map.get(token, "user_id")

    case Mehungry.Social.Instagram.token_status(bot_user) do
      :connected ->
        case Mehungry.Social.Instagram.Token.expires_at(token) do
          nil ->
            user_id && "User ID: #{user_id}"

          expires_at ->
            "User ID: #{user_id} — token expires #{Date.to_string(DateTime.to_date(expires_at))}"
        end

      :expiring ->
        days =
          DateTime.diff(
            Mehungry.Social.Instagram.Token.expires_at(token),
            DateTime.utc_now(),
            :day
          )

        "User ID: #{user_id} — token expires in #{days} day(s)"

      status when status in [:stale, :error] ->
        "Token expired/invalid — reconnect"

      :not_connected ->
        nil
    end
  end

  defp facebook_detail(bot_user) do
    pages = bot_user.facebook_token || %{}
    count = map_size(pages)

    if count > 0,
      do: "#{count} page(s): #{Enum.map_join(pages, ", ", fn {name, _} -> name end)}",
      else: nil
  end

  defp map_non_empty?(map) when is_map(map) and map_size(map) > 0, do: true
  defp map_non_empty?(_), do: false
end
