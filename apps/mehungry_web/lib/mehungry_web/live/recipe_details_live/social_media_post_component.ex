defmodule MehungryWeb.SocialMediaPostComponent do
  @moduledoc """
  The dialog a recipe's author uses to post it to one of their own accounts —
  a Facebook Page, an Instagram account or a Pinterest board.

  One layout for every network: pick the image, pick where it goes, and see the
  post as it will be sent (`Mehungry.Social.PostPreview`) before pressing Post.
  The markup lives in `MehungryWeb.SocialShareComponents`; this module holds the
  state and the per-network differences, which are only:

    * `load_targets/2` — the destinations to choose from
    * `share_opts/2` — what `Mehungry.Social.share_recipe/4` needs for them
    * `copy/1` — the words

  Posting itself is `Mehungry.Social.share_recipe/4` (own recipes only, every
  post recorded).
  """
  use MehungryWeb, :live_component

  alias Mehungry.Accounts
  alias Mehungry.Food
  alias Mehungry.Social
  alias Mehungry.Social.Instagram
  alias Mehungry.Social.Pinterest
  alias MehungryWeb.PinterestComponents
  alias MehungryWeb.SocialShareComponents, as: Share
  alias MehungryWeb.SvgComponents

  import MehungryWeb.CoreComponents

  @networks ~w(facebook instagram pinterest)

  # ── Update ───────────────────────────────────────────────────────────────

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:state, fn -> :normal end)
      |> assign_network()
      |> maybe_load_image_options()
      |> maybe_load_targets()
      |> maybe_load_preview()

    {:ok, socket}
  end

  defp assign_network(socket) do
    network = socket.assigns[:social_media]
    assign(socket, :network, if(network in @networks, do: network, else: "facebook"))
  end

  # Which image goes out with the post: looked up once, then the person's pick
  # is kept across re-renders.
  defp maybe_load_image_options(%{assigns: %{image_options: _}} = socket), do: socket

  defp maybe_load_image_options(%{assigns: %{recipe: %{id: _} = recipe}} = socket) do
    options = Food.share_image_options(recipe)
    socket |> assign(:image_options, options) |> assign(:image_choice, options.default)
  end

  defp maybe_load_image_options(socket),
    do: socket |> assign(:image_options, nil) |> assign(:image_choice, :cover)

  # The destinations are loaded once per dialog. Re-renders (the parent sending
  # a post result, PubSub updates) must not re-fetch and reset the selection —
  # for Pinterest that would also drop a board the person just created while
  # Pinterest's own list is still catching up.
  defp maybe_load_targets(%{assigns: %{targets: _}} = socket), do: socket

  defp maybe_load_targets(socket) do
    {connection, targets, selected} = load_targets(socket.assigns.network, socket.assigns[:user])

    socket
    |> assign(:connection, connection)
    |> assign(:targets, targets)
    |> assign(:selected, MapSet.new(selected))
    |> assign(:show_create_board, false)
    |> assign(:create_board_error, nil)
  end

  # The generated post is built once. `draft` is the text in the editor: it
  # starts as the generated text and is the author's from then on.
  defp maybe_load_preview(%{assigns: %{preview: _}} = socket), do: socket

  defp maybe_load_preview(%{assigns: %{recipe: %{id: _} = recipe, network: network}} = socket) do
    preview = Social.preview_recipe(recipe, network)
    socket |> assign(:preview, preview) |> assign(:draft, preview.text)
  end

  defp maybe_load_preview(socket), do: socket |> assign(:preview, nil) |> assign(:draft, "")

  # ── Destinations, per network ────────────────────────────────────────────
  #
  # `{connection, targets, preselected_ids}` where connection is `:ok`,
  # `:not_connected` or `:expired`, and a target is `%{id, name, meta, thumb}`.

  defp load_targets(_network, nil), do: {:not_connected, [], []}

  defp load_targets("facebook", user) do
    targets =
      user
      |> facebook_pages()
      |> Enum.map(fn page ->
        %{
          id: page["id"],
          name: page["name"] || "Facebook Page",
          meta: page_meta(page),
          thumb: nil
        }
      end)
      |> Enum.sort_by(&String.downcase(&1.name))

    case targets do
      [] -> {:not_connected, [], []}
      [only] -> {:ok, targets, [only.id]}
      _several -> {:ok, targets, []}
    end
  end

  defp load_targets("instagram", user) do
    token = user.instagram_token || %{}

    if Instagram.Token.connected?(token) do
      targets =
        case Instagram.linked_accounts(user) do
          # Connected without a Page list to choose from: the one stored account.
          [] ->
            [%{id: "current", name: instagram_name(token["username"]), meta: nil, thumb: nil}]

          accounts ->
            Enum.map(accounts, fn account ->
              %{
                id: account.page_id,
                name: instagram_name(account.username, account.page_name),
                meta: account.username && account.page_name,
                thumb: nil
              }
            end)
        end

      current = token["facebook_page_id"]

      selected =
        cond do
          Enum.any?(targets, &(&1.id == current)) -> [current]
          match?([_], targets) -> [hd(targets).id]
          true -> []
        end

      {:ok, targets, selected}
    else
      {:not_connected, [], []}
    end
  end

  defp load_targets("pinterest", user) do
    if is_map(user.pinterest_token) and map_size(user.pinterest_token) > 0 do
      # An API/auth failure ("reconnect") is not an empty board list ("create
      # your first board").
      case Pinterest.get_boards(user) do
        {:ok, boards} -> {:ok, Enum.map(boards, &board_target/1), []}
        {:error, :not_connected} -> {:not_connected, [], []}
        {:error, _reason} -> {:expired, [], []}
      end
    else
      {:not_connected, [], []}
    end
  end

  defp facebook_pages(user) do
    (user.facebook_token || %{})
    |> Map.values()
    |> Enum.filter(&(is_map(&1) and is_binary(&1["id"])))
  end

  defp page_meta(page) do
    [page["category"], instagram_handle(get_in(page, ["instagram_business_account", "username"]))]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> case do
      [] -> "Facebook Page"
      parts -> Enum.join(parts, " · ")
    end
  end

  defp instagram_handle(username) when is_binary(username) and username != "", do: "@" <> username
  defp instagram_handle(_username), do: nil

  defp instagram_name(username, fallback \\ "Your Instagram account"),
    do: instagram_handle(username) || fallback || "Your Instagram account"

  defp board_target(board) do
    %{
      id: board["id"],
      name: board["name"] || "Board",
      meta: board_meta(board),
      thumb: board_cover(board)
    }
  end

  defp board_meta(board) do
    pins =
      case board["pin_count"] do
        1 -> "1 pin"
        count when is_integer(count) -> "#{count} pins"
        _ -> nil
      end

    privacy =
      case board["privacy"] do
        "SECRET" -> "Secret"
        "PROTECTED" -> "Protected"
        _ -> "Public"
      end

    [pins, privacy] |> Enum.reject(&is_nil/1) |> Enum.join(" · ")
  end

  defp board_cover(board) do
    case board["media"] do
      %{"image_cover_url" => url} when is_binary(url) and url != "" -> url
      _ -> nil
    end
  end

  # Facebook posts to several Pages at once; the others take one destination.
  defp mode("facebook"), do: :multi
  defp mode(_network), do: :single

  # ── Events ───────────────────────────────────────────────────────────────

  @impl true
  def handle_event("close", _, socket) do
    notify_parent(self(), :close)
    {:noreply, socket}
  end

  @impl true
  def handle_event("select_share_image", %{"choice" => choice}, socket)
      when choice in ["cover", "graphic"] do
    {:noreply, assign(socket, :image_choice, String.to_existing_atom(choice))}
  end

  @impl true
  def handle_event("edit_text", %{"text" => text}, socket) when is_binary(text) do
    {:noreply, assign(socket, :draft, text)}
  end

  @impl true
  def handle_event("reset_text", _params, socket) do
    {:noreply, assign(socket, :draft, socket.assigns.preview.text)}
  end

  @impl true
  def handle_event("toggle_target", %{"id" => id}, socket) do
    %{targets: targets, selected: selected, network: network} = socket.assigns

    cond do
      not Enum.any?(targets, &(&1.id == id)) ->
        {:noreply, socket}

      mode(network) == :multi ->
        selected =
          if MapSet.member?(selected, id),
            do: MapSet.delete(selected, id),
            else: MapSet.put(selected, id)

        {:noreply, assign(socket, :selected, selected)}

      true ->
        {:noreply, select_single(socket, network, id)}
    end
  end

  @impl true
  def handle_event("toggle_create_board", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_create_board, !socket.assigns.show_create_board)
     |> assign(:create_board_error, nil)}
  end

  @impl true
  def handle_event("create_pinterest_board", %{"board" => board_params}, socket) do
    user = Accounts.get_user!(socket.assigns.user.id)

    case Pinterest.create_board(user, board_params) do
      {:ok, board} ->
        # Use the board Pinterest just returned instead of re-fetching the
        # (eventually-consistent) list, which often omits it for a short window.
        # Put it first and select it so the person can pin immediately.
        target = board_target(board)
        targets = [target | Enum.reject(socket.assigns.targets, &(&1.id == target.id))]

        {:noreply,
         socket
         |> assign(:connection, :ok)
         |> assign(:targets, targets)
         |> assign(:selected, MapSet.new([target.id]))
         |> assign(:show_create_board, false)
         |> assign(:create_board_error, nil)}

      {:error, reason} ->
        {:noreply, assign(socket, :create_board_error, reason)}
    end
  end

  @impl true
  def handle_event("post", _params, socket) do
    if postable?(socket.assigns) do
      network = socket.assigns.network
      opts = share_opts(network, socket.assigns) ++ text_opts(socket.assigns)
      {:noreply, share(socket, network, opts)}
    else
      {:noreply, socket}
    end
  end

  # The Instagram account in use is a setting on the person's connection, so
  # choosing another one here switches it (as the profile's account picker does).
  defp select_single(socket, "instagram", "current"), do: socket

  defp select_single(socket, "instagram", page_id) do
    user = Accounts.get_user!(socket.assigns.user.id)

    case Instagram.connect_from_facebook_pages(user, page_id) do
      {:ok, updated_user} ->
        socket |> assign(:user, updated_user) |> assign(:selected, MapSet.new([page_id]))

      {:error, _reason} ->
        socket
    end
  end

  defp select_single(socket, _network, id), do: assign(socket, :selected, MapSet.new([id]))

  defp selected_targets(%{targets: targets, selected: selected}),
    do: Enum.filter(targets, &MapSet.member?(selected, &1.id))

  # What `Mehungry.Social.share_recipe/4` needs to reach the chosen destinations.
  defp share_opts("facebook", assigns) do
    # The stored Page maps carry each Page's access token.
    [
      pages:
        Enum.filter(facebook_pages(assigns.user), &MapSet.member?(assigns.selected, &1["id"]))
    ]
  end

  defp share_opts("pinterest", assigns) do
    case selected_targets(assigns) do
      [board | _] -> [board_id: board.id, board_name: board.name]
      [] -> []
    end
  end

  defp share_opts(_network, _assigns), do: []

  # An untouched text is not sent at all, so the network client builds it as
  # always; an edited one goes through `Social.share_recipe/4`'s `:text`.
  defp text_opts(assigns), do: if(edited?(assigns), do: [text: assigns.draft], else: [])

  defp edited?(%{preview: %{text: generated}, draft: draft}), do: draft != generated
  defp edited?(_assigns), do: false

  # The preview with the edit applied the way posting applies it.
  defp shown_preview(%{preview: nil}), do: nil

  defp shown_preview(assigns) do
    if edited?(assigns),
      do: Social.PostPreview.put_text(assigns.preview, assigns.recipe, assigns.draft),
      else: assigns.preview
  end

  # Set when the author removed an imported recipe's source credit: posting
  # puts it back, and the dialog says so.
  defp credit_note(assigns, shown) do
    credit = Social.RecipeCredit.required_text(assigns.recipe)

    if edited?(assigns) and is_binary(credit) and shown.text != String.trim(assigns.draft) and
         String.ends_with?(shown.text, credit),
       do: credit
  end

  # A post needs somewhere to go, a photo (all three networks post an image)
  # and some text.
  defp postable?(assigns) do
    MapSet.size(assigns.selected) > 0 and preview_image(assigns) not in [nil, ""] and
      String.trim(assigns.draft) != ""
  end

  # The image the preview shows — the same rule `share/3` posts with.
  defp preview_image(%{image_options: nil, recipe: recipe}), do: recipe.image_url

  defp preview_image(%{image_options: options, image_choice: choice, recipe: recipe}),
    do: Food.share_image_url(recipe, options, choice)

  # Posts in the background through the one sharing entry point
  # (`Mehungry.Social.share_recipe/4` — own recipes only, every post recorded)
  # and hands the per-target outcome to the parent LiveView.
  defp share(socket, platform, opts) do
    parent = self()
    user_id = socket.assigns.user.id
    recipe = socket.assigns.recipe
    image_choice = socket.assigns.image_choice

    Task.start(fn ->
      user = Accounts.get_user!(user_id)
      recipe = Food.recipe_with_share_image(recipe, image_choice)

      results =
        case Social.share_recipe(user, recipe, platform, opts) do
          {:error, :not_owner} ->
            [{recipe.title, 0, "You can only post your own recipes."}]

          {:error, :private_recipe} ->
            [{recipe.title, 0, "This recipe is private. Make it public before posting it."}]

          {:error, :platform_disabled} ->
            [{platform, 0, "Posting to this network is currently unavailable."}]

          outcomes ->
            Enum.map(outcomes, &post_outcome/1)
        end

      notify_parent(parent, %{post_result: results})
    end)

    assign(socket, :state, :posting)
  end

  defp post_outcome({name, {:ok, _post}}), do: {name, 200, nil}

  defp post_outcome({name, {:error, {:http_error, status, body}}}) when is_binary(body),
    do: {name, status, body}

  defp post_outcome({name, {:error, :media_not_ready}}),
    do: {name, 0, "Instagram is still preparing the image. Wait a moment and post again."}

  defp post_outcome({name, {:error, {:media_failed, _status}}}),
    do: {name, 0, "Instagram could not use this image. Try the other image, or post again."}

  defp post_outcome({name, {:error, reason}}) when is_binary(reason), do: {name, 0, reason}
  defp post_outcome({name, {:error, reason}}), do: {name, 0, inspect(reason)}

  # ── Words, per network ───────────────────────────────────────────────────

  defp copy("facebook") do
    %{
      title: "Post to Facebook",
      targets: "Post to",
      pick: "Choose at least one Page."
    }
  end

  defp copy("instagram") do
    %{
      title: "Post to Instagram",
      targets: "Post to",
      pick: "Choose an account."
    }
  end

  defp copy("pinterest") do
    %{
      title: "Pin to Pinterest",
      targets: "Board",
      pick: "Choose a board."
    }
  end

  # Names the destination, so the button says what pressing it does.
  defp post_label(network, []), do: copy(network).title
  defp post_label("pinterest", [board | _]), do: "Pin to #{board.name}"
  defp post_label(_network, [target]), do: "Post to #{target.name}"
  defp post_label(_network, targets), do: "Post to #{length(targets)} Pages"

  defp hint(assigns, chosen) do
    cond do
      preview_image(assigns) in [nil, ""] -> "This recipe has no photo. Add one before posting."
      assigns.targets == [] -> "Create a board to pin to."
      String.trim(assigns.draft) == "" -> "The post has no text. Write some, or reset it."
      chosen == [] -> copy(assigns.network).pick
      true -> nil
    end
  end

  # ── Render ───────────────────────────────────────────────────────────────

  # One root element with one id for every state. The states below are swapped
  # inside it: a LiveComponent whose root gains or loses its `id` between
  # renders is patched to an empty element in the browser (the dialog went
  # blank while posting).
  @impl true
  def render(assigns) do
    ~H"""
    <div id="share-dialog">{render_state(assigns)}</div>
    """
  end

  defp render_state(assigns) do
    case assigns.state do
      :result ->
        ~H"""
        <div id="share-results" class="space-y-5">
          <div class="flex items-center gap-3 pb-4 border-b border-ink-panel2">
            <h3 class="text-lg font-display font-medium text-parchment">Post Results</h3>
          </div>
          <div class="space-y-3">
            <%= for {name, code, result} <- @results do %>
              <div class="flex items-start gap-3 p-3 rounded-lg border border-ink-panel2 bg-black/20">
                <%= if is_nil(result) or (is_integer(code) and code >= 200 and code < 300) do %>
                  <div class="w-7 h-7 rounded-full bg-green-500/20 flex items-center justify-center flex-shrink-0 mt-0.5">
                    <.icon name="hero-check" class="h-4 w-4 text-green-400" />
                  </div>
                  <div>
                    <p class="text-sm font-semibold text-parchment">{name}</p>
                    <p class="text-xs text-parchment-dim">Posted successfully</p>
                  </div>
                <% else %>
                  <div class="w-7 h-7 rounded-full bg-red-500/20 flex items-center justify-center flex-shrink-0 mt-0.5">
                    <.icon name="hero-x-mark" class="h-4 w-4 text-red-400" />
                  </div>
                  <div>
                    <p class="text-sm font-semibold text-parchment">{name}</p>
                    <p class="text-xs text-red-400">{result}</p>
                  </div>
                <% end %>
              </div>
            <% end %>
          </div>
          <div class="flex justify-end pt-2">
            <button
              phx-click="close"
              phx-target={@myself}
              class="px-5 py-2 rounded-lg text-parchment-dim hover:text-parchment font-semibold transition-colors"
            >
              Done
            </button>
          </div>
        </div>
        """

      :posting ->
        ~H"""
        <div
          id="share-posting"
          class="flex flex-col items-center justify-center gap-4 py-10"
          role="status"
        >
          <SvgComponents.get_loading />
          <p class="text-parchment-dim text-sm">Posting…</p>
        </div>
        """

      :normal ->
        render_dialog(assigns)
    end
  end

  defp render_dialog(assigns) do
    chosen = selected_targets(assigns)
    shown = shown_preview(assigns)

    assigns =
      assigns
      |> assign(:shown, shown)
      |> assign(:edited, edited?(assigns))
      |> assign(:credit_note, shown && credit_note(assigns, shown))
      |> assign(:copy, copy(assigns.network))
      |> assign(:mode, mode(assigns.network))
      |> assign(:chosen, chosen)
      |> assign(:image, preview_image(assigns))
      |> assign(:postable, postable?(assigns))
      |> assign(:hint, hint(assigns, chosen))
      |> assign(:post_label, post_label(assigns.network, chosen))

    ~H"""
    <div id="share-form" class="space-y-5">
      <Share.header network={@network} title={@copy.title} subtitle={@recipe.title} />

      <.not_connected
        :if={@connection != :ok}
        network={@network}
        connection={@connection}
        user={@user}
      />

      <div :if={@connection == :ok} class="grid gap-6 md:grid-cols-2">
        <div class="space-y-5 min-w-0">
          <Share.share_image options={@image_options} choice={@image_choice} target={@myself} />

          <div class="space-y-2">
            <Share.eyebrow id="share-targets-label">{@copy.targets}</Share.eyebrow>

            <Share.notice :if={@targets == []} id="share-no-boards">
              No Pinterest boards found. Create your first board below.
            </Share.notice>

            <div
              :if={@targets != []}
              id="share-targets"
              role={if @mode == :multi, do: "group", else: "radiogroup"}
              aria-labelledby="share-targets-label"
              class="grid grid-cols-1 gap-2 max-h-64 overflow-y-auto p-0.5 -m-0.5"
            >
              <Share.target_option
                :for={target <- @targets}
                id={"share-target-#{target.id}"}
                value={target.id}
                name={target.name}
                meta={target.meta}
                thumb={target.thumb}
                selected={MapSet.member?(@selected, target.id)}
                mode={@mode}
                target={@myself}
              />
            </div>

            <div :if={@network == "pinterest"} class="space-y-3 pt-1">
              <button
                :if={@targets != []}
                id="share-new-board"
                type="button"
                phx-click="toggle_create_board"
                phx-target={@myself}
                class="flex items-center gap-1.5 text-sm text-parchment-dim hover:text-parchment transition-colors"
              >
                <.icon name="hero-plus" class="h-4 w-4" /> New board
              </button>
              <PinterestComponents.board_form
                :if={@show_create_board or @targets == []}
                target={@myself}
                error={@create_board_error}
              />
            </div>
          </div>
        </div>

        <div class="min-w-0">
          <Share.post_preview
            :if={@shown}
            preview={@shown}
            draft={@draft}
            edited={@edited}
            credit_note={@credit_note}
            target={@myself}
            image_url={@image}
            identity={@chosen != [] && hd(@chosen).name}
            more={max(length(@chosen) - 1, 0)}
          />
        </div>
      </div>

      <div
        :if={@connection == :ok}
        class="sticky bottom-0 -mx-6 -mb-6 px-6 pt-4 pb-6 rounded-b-2xl bg-ink-panel border-t border-ink-panel2 flex flex-wrap items-center justify-end gap-x-4 gap-y-2"
      >
        <p :if={@hint} id="share-hint" class="text-sm text-parchment-dim">{@hint}</p>
        <button
          id="share-post"
          type="button"
          phx-click="post"
          phx-target={@myself}
          disabled={not @postable}
          class={[
            "flex items-center gap-2 max-w-full sm:max-w-xs px-5 py-2 rounded-lg font-bold transition-colors",
            "focus:outline-none focus-visible:ring-2 focus-visible:ring-parchment",
            if(@postable,
              do: "bg-paprika hover:bg-paprika-soft text-ink",
              else: "bg-ink-panel2 text-parchment-dim cursor-not-allowed"
            )
          ]}
        >
          <.icon name="hero-paper-airplane" class="h-4 w-4 flex-shrink-0" />
          <span class="truncate">{@post_label}</span>
        </button>
      </div>
    </div>
    """
  end

  attr :network, :string, required: true
  attr :connection, :atom, required: true
  attr :user, :any, default: nil

  # Nothing to post to yet: say why and where to fix it.
  defp not_connected(%{connection: :expired} = assigns) do
    ~H"""
    <Share.notice id="share-not-connected" tone={:warning}>
      Could not load your Pinterest boards. The connection has probably expired.
      <.connections_link>Reconnect it in your profile settings.</.connections_link>
    </Share.notice>
    """
  end

  defp not_connected(%{network: "pinterest"} = assigns) do
    ~H"""
    <Share.notice id="share-not-connected">
      No Pinterest account connected.
      <.connections_link>Connect it in your profile settings.</.connections_link>
    </Share.notice>
    """
  end

  defp not_connected(%{network: "instagram"} = assigns) do
    ~H"""
    <Share.notice id="share-not-connected">
      No Instagram account connected. It connects through Facebook and needs a
      Business or Creator account linked to one of your Facebook Pages.
      <.connections_link>See your connections.</.connections_link>
    </Share.notice>
    <div :if={@user} class="flex justify-end">
      <a
        href="/auth/connect/instagram"
        class="flex items-center gap-2 bg-paprika hover:bg-paprika-soft text-ink px-5 py-2 rounded-lg font-bold transition-colors"
      >
        Connect Instagram
      </a>
    </div>
    """
  end

  defp not_connected(assigns) do
    ~H"""
    <Share.notice id="share-not-connected">
      No Facebook Pages connected.
      <.connections_link>Connect Facebook in your profile settings.</.connections_link>
    </Share.notice>
    """
  end

  slot :inner_block, required: true

  defp connections_link(assigns) do
    ~H"""
    <.link
      navigate={~p"/profile?#{[tab: "connected_accounts"]}"}
      class="text-paprika-soft hover:text-paprika underline"
    >
      {render_slot(@inner_block)}
    </.link>
    """
  end

  @doc """
  Shows the outcome screen for a finished post. The hosting LiveView calls this
  from its `handle_info({MehungryWeb.SocialMediaPostComponent, %{post_result:
  results}}, socket)` — one place turns a network's error body into a message.
  """
  def show_results(results) do
    results =
      Enum.map(results, fn
        # Successful posts carry no body.
        {name, status, nil} ->
          {name, status, nil}

        {name, status, body} ->
          message =
            case Jason.decode(body) do
              {:ok, %{} = decoded} -> get_in(decoded, ["error", "message"]) || body
              _ -> body
            end

          {name, status, message}
      end)

    Phoenix.LiveView.send_update(__MODULE__, %{
      state: :result,
      results: results,
      id: "recipe_social_media_component"
    })
  end

  defp notify_parent(self, msg) do
    send(self, {MehungryWeb.SocialMediaPostComponent, msg})
  end
end
