defmodule MehungryWeb.SocialMediaPostComponent do
  @moduledoc """
  The dialog a recipe's author uses to post it to one of their own accounts —
  a Facebook Page, an Instagram account, a Pinterest board or a TikTok account.

  TikTok differs in two ways: it takes the recipe's video only (there is no
  image to choose), and it requires the person to choose the post's settings
  each time (`Share.tiktok_settings/1`, fed by `ShareDialog.post_settings/2`).

  One layout for every network: pick the image, pick where it goes, and see the
  post as it will be sent before pressing Post. The markup lives in
  `MehungryWeb.SocialShareComponents`. What the dialog knows and does —
  destinations, the preview with the author's edit applied, posting and its
  outcome — is `Mehungry.Social.ShareDialog`, shared with the mobile API; this
  module holds only the dialog's state, its events and its words (`copy/1`).
  """
  use MehungryWeb, :live_component

  alias Mehungry.Accounts
  alias Mehungry.Food
  alias Mehungry.Social
  alias Mehungry.Social.ShareDialog
  alias MehungryWeb.PinterestComponents
  alias MehungryWeb.SocialShareComponents, as: Share
  alias MehungryWeb.SvgComponents

  import MehungryWeb.CoreComponents

  @queued_text "Posting in the background. The network processes a video first, which takes a few minutes. You can close this; the post appears under the recipe in your profile when it is out."

  # ── Update ───────────────────────────────────────────────────────────────

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:state, fn -> :normal end)
      |> assign_new(:with_video, fn -> false end)
      |> assign_network()
      |> maybe_load_image_options()
      |> maybe_load_targets()
      |> maybe_load_tiktok()
      |> maybe_load_preview()

    {:ok, socket}
  end

  defp assign_network(socket) do
    network = socket.assigns[:social_media]

    assign(
      socket,
      :network,
      if(network in ShareDialog.platforms(), do: network, else: "facebook")
    )
  end

  # Which image goes out with the post: looked up once, then the person's pick
  # is kept across re-renders.
  defp maybe_load_image_options(%{assigns: %{image_options: _}} = socket), do: socket

  defp maybe_load_image_options(%{assigns: %{recipe: %{id: _} = recipe}} = socket) do
    options = Food.share_image_options(recipe)
    %{user: user, network: network} = socket.assigns

    # The insight video is a third choice where the network takes one and the
    # person may post it; never the default. `video_status` is what became of
    # the last video post, when that is worth saying.
    video = ShareDialog.video_option(user, recipe, network)

    # TikTok takes the video only, so there it is the choice from the start.
    choice = if network == "tiktok" and video, do: :video, else: options.default

    socket
    |> assign(:image_options, options)
    |> assign(:image_choice, choice)
    |> assign(:video, video)
    |> assign(:video_status, ShareDialog.video_status(user, recipe, network))
  end

  defp maybe_load_image_options(socket) do
    socket
    |> assign(:image_options, nil)
    |> assign(:image_choice, :cover)
    |> assign(:video, nil)
    |> assign(:video_status, nil)
  end

  # The destinations are loaded once per dialog. Re-renders (the parent sending
  # a post result, PubSub updates) must not re-fetch and reset the selection —
  # for Pinterest that would also drop a board the person just created while
  # Pinterest's own list is still catching up.
  defp maybe_load_targets(%{assigns: %{targets: _}} = socket), do: socket

  defp maybe_load_targets(socket) do
    loaded = ShareDialog.targets(socket.assigns[:user], socket.assigns.network)

    socket
    |> assign(:connection, loaded.connection)
    |> assign(:targets, loaded.targets)
    |> assign(:selected, MapSet.new(loaded.selected))
    |> assign(:show_create_board, false)
    |> assign(:create_board_error, nil)
  end

  # TikTok is asked once what the account allows; the person's choices start
  # empty (TikTok's rule: nothing is chosen for them). `tiktok_error` is why
  # the account cannot post right now, in words.
  @tiktok_form %{
    privacy_level: "",
    allow_comment: false,
    allow_duet: false,
    allow_stitch: false,
    disclose: false,
    your_brand: false,
    branded_content: false
  }

  defp maybe_load_tiktok(%{assigns: %{tiktok: _}} = socket), do: socket

  defp maybe_load_tiktok(%{assigns: %{network: "tiktok", connection: :ok, user: user}} = socket) do
    socket = assign(socket, :tiktok_form, @tiktok_form)

    case ShareDialog.post_settings(user, "tiktok") do
      {:ok, settings} ->
        socket |> assign(:tiktok, settings) |> assign(:tiktok_error, nil)

      {:error, :expired} ->
        socket
        |> assign(:tiktok, nil)
        |> assign(:tiktok_error, nil)
        |> assign(:connection, :expired)

      {:error, message} ->
        socket |> assign(:tiktok, nil) |> assign(:tiktok_error, message)
    end
  end

  defp maybe_load_tiktok(socket) do
    socket |> assign(:tiktok, nil) |> assign(:tiktok_error, nil) |> assign(:tiktok_form, nil)
  end

  # The generated post is built once. `draft` is the text in the editor: it
  # starts as the generated text and is the author's from then on.
  defp maybe_load_preview(%{assigns: %{preview: _}} = socket), do: socket

  defp maybe_load_preview(%{assigns: %{recipe: %{id: _} = recipe, network: network}} = socket) do
    preview = Social.preview_recipe(recipe, network)
    socket |> assign(:preview, preview) |> assign(:draft, preview.text)
  end

  defp maybe_load_preview(socket), do: socket |> assign(:preview, nil) |> assign(:draft, "")

  # ── Events ───────────────────────────────────────────────────────────────

  @impl true
  def handle_event("close", _, socket) do
    notify_parent(self(), :close)
    {:noreply, socket}
  end

  @impl true
  def handle_event("select_share_image", %{"choice" => choice}, socket)
      when choice in ["cover", "graphic"] do
    if socket.assigns.network == "tiktok",
      do: {:noreply, socket},
      else: {:noreply, assign(socket, :image_choice, String.to_existing_atom(choice))}
  end

  # Photo post and Reel in one go (Facebook, Instagram): the chosen photo — cover
  # or graphic — plus the insight video, same destinations and text.
  def handle_event("toggle_with_video", _params, socket) do
    if both_offered?(socket.assigns),
      do: {:noreply, update(socket, :with_video, &(not &1))},
      else: {:noreply, socket}
  end

  def handle_event("select_share_image", %{"choice" => "video"}, socket) do
    if socket.assigns.video,
      do: {:noreply, assign(socket, :image_choice, :video)},
      else: {:noreply, socket}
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

      ShareDialog.mode(network) == :multi ->
        selected =
          if MapSet.member?(selected, id),
            do: MapSet.delete(selected, id),
            else: MapSet.put(selected, id)

        {:noreply, assign(socket, :selected, selected)}

      true ->
        {:noreply, select_single(socket, network, id)}
    end
  end

  # A box that is not ticked is not sent. Two of TikTok's rules are applied as
  # the person chooses: the kinds of commercial content only count while the
  # disclosure is on, and branded content cannot be "Only me" (that choice is
  # cleared, to be made again).
  @impl true
  def handle_event("tiktok_settings", params, %{assigns: %{tiktok: %{}}} = socket) do
    sent = params["tiktok"] || %{}
    on? = &(sent[&1] == "true")
    disclose? = on?.("disclose")
    branded? = disclose? and on?.("branded_content")
    allowed = Enum.map(socket.assigns.tiktok.privacy_options, & &1.value)

    level =
      case sent["privacy_level"] || socket.assigns.tiktok_form.privacy_level do
        "SELF_ONLY" when branded? -> ""
        level -> if level in allowed, do: level, else: ""
      end

    form = %{
      privacy_level: level,
      allow_comment: on?.("allow_comment"),
      allow_duet: on?.("allow_duet"),
      allow_stitch: on?.("allow_stitch"),
      disclose: disclose?,
      your_brand: disclose? and on?.("your_brand"),
      branded_content: branded?
    }

    {:noreply, assign(socket, :tiktok_form, form)}
  end

  def handle_event("tiktok_settings", _params, socket), do: {:noreply, socket}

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

    case ShareDialog.create_board(user, board_params) do
      {:ok, target} ->
        # The board Pinterest just returned, not a re-fetched list (which often
        # omits it for a short window). First and selected, ready to pin to.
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
    if postable?(socket.assigns),
      do: {:noreply, share(socket)},
      else: {:noreply, socket}
  end

  # The Instagram account in use is a setting on the person's connection, so
  # choosing another one here switches it (as the profile's account picker does).
  defp select_single(socket, "instagram", page_id) do
    user = Accounts.get_user!(socket.assigns.user.id)

    case ShareDialog.select_instagram_account(user, page_id) do
      {:ok, updated_user} ->
        socket |> assign(:user, updated_user) |> assign(:selected, MapSet.new([page_id]))

      {:error, _reason} ->
        socket
    end
  end

  defp select_single(socket, _network, id), do: assign(socket, :selected, MapSet.new([id]))

  defp selected_targets(%{targets: targets, selected: selected}),
    do: Enum.filter(targets, &MapSet.member?(selected, &1.id))

  # The preview with the author's edit applied the way posting applies it:
  # `%{preview:, edited?:, credit_note:}`, or nil when there is no recipe.
  defp shown(%{preview: nil}), do: nil
  defp shown(assigns), do: ShareDialog.apply_edit(assigns.recipe, assigns.preview, assigns.draft)

  # A post needs somewhere to go, a photo (all three networks post an image)
  # and some text.
  defp postable?(assigns) do
    MapSet.size(assigns.selected) > 0 and preview_image(assigns) not in [nil, ""] and
      String.trim(assigns.draft) != "" and tiktok_ready?(assigns)
  end

  # TikTok also needs the video, and the person's choices complete.
  defp tiktok_ready?(%{network: "tiktok"} = assigns),
    do: assigns.video != nil and assigns.tiktok != nil and tiktok_missing(assigns) == nil

  defp tiktok_ready?(_assigns), do: true

  # What is still to be chosen on TikTok's settings, in words; nil when nothing.
  defp tiktok_missing(%{tiktok_form: %{} = form}) do
    cond do
      form.disclose and not (form.your_brand or form.branded_content) ->
        "You need to indicate if your content promotes yourself, a third party, or both."

      form.privacy_level == "" ->
        "Choose who can see the post."

      true ->
        nil
    end
  end

  defp tiktok_missing(_assigns), do: nil

  # The "photo and Reel" toggle: a network that takes both, a video to post,
  # and a photo (not the video itself) chosen.
  defp both_offered?(assigns) do
    assigns.network in ShareDialog.photo_and_video_platforms() and assigns.video != nil and
      assigns.image_choice in [:cover, :graphic]
  end

  defp with_video?(assigns), do: assigns.with_video and both_offered?(assigns)

  # The image the preview shows — the same rule `share/3` posts with.
  defp preview_image(%{image_options: nil, recipe: recipe}), do: recipe.image_url

  defp preview_image(%{image_options: options, image_choice: choice, recipe: recipe}),
    do: Food.share_image_url(recipe, options, choice)

  # Posts in the background (`ShareDialog.post/4` — own recipes only, every post
  # recorded) and hands the per-destination outcome to the parent LiveView.
  defp share(socket) do
    parent = self()
    %{user: %{id: user_id}, recipe: recipe, network: network} = socket.assigns
    chosen = selected_targets(socket.assigns)

    opts = [
      target_ids: Enum.map(chosen, & &1.id),
      target_name: chosen |> List.first() |> then(&(&1 && &1.name)),
      image: socket.assigns.image_choice,
      with_video: with_video?(socket.assigns),
      text: socket.assigns.draft,
      tiktok: socket.assigns.tiktok_form
    ]

    Task.start(fn ->
      user = Accounts.get_user!(user_id)

      results =
        case ShareDialog.post(user, recipe, network, opts) do
          {:ok, results} -> Enum.map(results, &result_row/1)
          {:error, reason} -> [{refusal_subject(reason, recipe, network), 0, refusal(reason)}]
        end

      notify_parent(parent, %{post_result: results})
    end)

    assign(socket, :state, :posting)
  end

  # `{name, code, message}` rows for the results screen: 200 posted, 202 queued
  # (a video is posted in the background), 0 failed.
  defp result_row(%{pending: true} = result), do: {result.name, 202, @queued_text}
  defp result_row(result), do: {result.name, if(result.ok, do: 200, else: 0), result.message}

  # Why nothing was sent. The button is disabled for the last three, so they
  # only show if the dialog's state and the server's disagree.
  defp refusal(:not_owner), do: "You can only post your own recipes."
  defp refusal(:private_recipe), do: "This recipe is private. Make it public before posting it."
  defp refusal(:platform_disabled), do: "Posting to this network is currently unavailable."
  defp refusal(:no_target), do: "Choose where to post first."
  defp refusal(:no_image), do: "This recipe has no photo. Add one before posting."
  defp refusal(:no_text), do: "The post has no text. Write some, or reset it."
  defp refusal(:no_video), do: "This recipe has no video to post."
  defp refusal(:video_posting_disabled), do: "Posting videos is currently unavailable."

  defp refusal(:not_connected),
    do: "No account is connected for this network. Connect it in your profile settings."

  defp refusal(:already_posting),
    do: "This video is already being posted. Give it a few minutes before posting it again."

  # Anything else (TikTok's own refusals, its settings rules) is already worded
  # for a person.
  defp refusal(reason), do: ShareDialog.error_message(reason)

  defp refusal_subject(:platform_disabled, _recipe, network), do: network
  defp refusal_subject(_reason, recipe, _network), do: recipe.title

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

  defp copy("tiktok") do
    %{
      title: "Post to TikTok",
      targets: "Account",
      pick: "Choose an account."
    }
  end

  # What pressing Post sends: :photo, :video or :both (a photo post and a Reel).
  defp media(%{network: "tiktok"}), do: :video
  defp media(%{image_choice: :video}), do: :video

  defp media(assigns) do
    if Map.get(assigns, :with_video, false) and both_offered?(assigns), do: :both, else: :photo
  end

  # Names what goes out and where, so the button says what pressing it does:
  # "Post photo to M3hungry", "Post Reel to M3hungry", "Post photo + Reel to …".
  defp post_label(network, [], _media), do: copy(network).title
  defp post_label("pinterest", [board | _], :video), do: "Pin video to #{board.name}"
  defp post_label("pinterest", [board | _], _media), do: "Pin to #{board.name}"
  defp post_label("tiktok", [target | _], _media), do: "Post video to #{target.name}"

  defp post_label(_network, targets, media) do
    where =
      case targets do
        [target] -> target.name
        targets -> "#{length(targets)} Pages"
      end

    "Post #{media_word(media)} to #{where}"
  end

  defp media_word(:photo), do: "photo"
  defp media_word(:video), do: "Reel"
  defp media_word(:both), do: "photo + Reel"

  # The line above the button, in full words.
  defp what_is_posted("tiktok", _media, _choice), do: "A video, without the m3hungry mark."
  defp what_is_posted("pinterest", :video, _choice), do: "A video pin."
  defp what_is_posted("pinterest", _media, choice), do: "A pin with #{photo_words(choice)}."
  defp what_is_posted(_network, :video, _choice), do: "A Reel — the recipe's video."

  defp what_is_posted(_network, :photo, choice),
    do: "A photo post with #{photo_words(choice)}. No video."

  defp what_is_posted(_network, :both, choice),
    do: "Two posts: a photo post with #{photo_words(choice)}, and a Reel with the video."

  defp photo_words(:graphic), do: "the insight graphic"
  defp photo_words(_cover), do: "the cover photo"

  defp hint(assigns, chosen) do
    cond do
      preview_image(assigns) in [nil, ""] -> "This recipe has no photo. Add one before posting."
      assigns.network == "tiktok" and assigns.video == nil -> "This recipe has no video to post."
      assigns.network == "tiktok" and assigns.tiktok == nil -> nil
      assigns.network == "pinterest" and assigns.targets == [] -> "Create a board to pin to."
      String.trim(assigns.draft) == "" -> "The post has no text. Write some, or reset it."
      chosen == [] -> copy(assigns.network).pick
      true -> tiktok_missing(assigns)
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
              <div class="flex items-start gap-3 p-3 rounded-lg border border-ink-panel2 bg-shade/20">
                <%= if code == 202 do %>
                  <div class="w-7 h-7 rounded-full bg-amber-500/20 flex items-center justify-center flex-shrink-0 mt-0.5">
                    <.icon name="hero-clock" class="h-4 w-4 text-amber-300" />
                  </div>
                  <div>
                    <p class="text-sm font-semibold text-parchment">{name}</p>
                    <p class="text-xs text-parchment-dim">{result}</p>
                  </div>
                <% end %>
                <%= if code != 202 and (is_nil(result) or (is_integer(code) and code >= 200 and code < 300)) do %>
                  <div class="w-7 h-7 rounded-full bg-green-500/20 flex items-center justify-center flex-shrink-0 mt-0.5">
                    <.icon name="hero-check" class="h-4 w-4 text-green-400" />
                  </div>
                  <div>
                    <p class="text-sm font-semibold text-parchment">{name}</p>
                    <p class="text-xs text-parchment-dim">Posted successfully</p>
                  </div>
                <% end %>
                <%= if code != 202 and not (is_nil(result) or (is_integer(code) and code >= 200 and code < 300)) do %>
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
    shown = shown(assigns)

    assigns =
      assigns
      |> assign(:shown, shown && shown.preview)
      |> assign(:edited, shown != nil and shown.edited?)
      |> assign(:credit_note, shown && shown.credit_note)
      |> assign(:copy, copy(assigns.network))
      |> assign(:mode, ShareDialog.mode(assigns.network))
      |> assign(:chosen, chosen)
      |> assign(:image, preview_image(assigns))
      |> assign(:postable, postable?(assigns))
      |> assign(:hint, hint(assigns, chosen))
      |> assign(:post_label, post_label(assigns.network, chosen, media(assigns)))
      |> assign(:what, what_is_posted(assigns.network, media(assigns), assigns.image_choice))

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
          <Share.share_image
            :if={@network != "tiktok"}
            options={@image_options}
            video={@video}
            choice={@image_choice}
            target={@myself}
          />

          <label
            :if={both_offered?(assigns)}
            id="share-with-video"
            class="flex items-center gap-3 min-h-[44px] cursor-pointer text-sm text-parchment"
          >
            <input
              type="checkbox"
              checked={@with_video}
              phx-click="toggle_with_video"
              phx-target={@myself}
              class="w-5 h-5 rounded accent-paprika"
            />
            <span>
              Also post the video as a Reel
              <span class="block text-xs text-parchment-dim">
                The photo post goes out now; the Reel is posted in the background, with the same text.
              </span>
            </span>
          </label>

          <Share.notice :if={@network == "tiktok" and @video == nil} id="share-no-video">
            TikTok takes a video without the m3hungry mark, and this recipe has none made
            from its current photo. Make the video (again), then post it here.
          </Share.notice>

          <Share.notice
            :if={@video_status}
            id="share-video-status"
            tone={if @video_status.state == :posting, do: :info, else: :warning}
          >
            {video_status_text(@video_status)}
          </Share.notice>

          <div class="space-y-2">
            <Share.eyebrow id="share-targets-label">{@copy.targets}</Share.eyebrow>

            <Share.notice :if={@network == "pinterest" and @targets == []} id="share-no-boards">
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

          <Share.notice :if={@tiktok_error} id="share-tiktok-unavailable" tone={:warning}>
            {@tiktok_error}
          </Share.notice>

          <Share.tiktok_settings
            :if={@tiktok}
            settings={@tiktok}
            form={@tiktok_form}
            target={@myself}
          />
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
            video_url={@image_choice == :video && @video && @video.url}
            identity={@chosen != [] && hd(@chosen).name}
            more={max(length(@chosen) - 1, 0)}
          />
        </div>
      </div>

      <div
        :if={@connection == :ok}
        class="sticky bottom-0 -mx-6 -mb-6 px-6 pt-4 pb-6 rounded-b-2xl bg-ink-panel border-t border-ink-panel2 flex flex-wrap items-center justify-end gap-x-4 gap-y-2"
      >
        <Share.tiktok_consent :if={@tiktok} branded={@tiktok_form.branded_content} />
        <p id="share-what" data-media={media(assigns)} class="text-sm text-parchment mr-auto">
          <span class="text-parchment-dim">What will be posted:</span> {@what}
        </p>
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

  # What became of the last video post of this recipe here.
  defp video_status_text(%{state: :posting}),
    do: "A video of this recipe is being posted right now. It takes a few minutes."

  defp video_status_text(%{state: :failed, name: name, message: message}) when is_binary(name),
    do: "The last video post to #{name} did not go through: #{message}"

  defp video_status_text(%{state: :failed, message: message}),
    do: "The last video post did not go through: #{message}"

  defp video_status_text(%{state: :unknown}),
    do:
      "The last video post was interrupted, so it may or may not have been made. Check the account before posting it again."

  attr :network, :string, required: true
  attr :connection, :atom, required: true
  attr :user, :any, default: nil

  # Nothing to post to yet: say why and where to fix it.
  defp not_connected(%{connection: :expired} = assigns) do
    ~H"""
    <Share.notice id="share-not-connected" tone={:warning}>
      {expired_text(@network)}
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

  defp not_connected(%{network: "tiktok"} = assigns) do
    ~H"""
    <Share.notice id="share-not-connected">
      No TikTok account connected.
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

  defp expired_text("pinterest"),
    do: "Could not load your Pinterest boards. The connection has probably expired."

  defp expired_text("tiktok"),
    do: "TikTok no longer accepts the connection to your account. It has expired or was removed."

  defp expired_text("facebook"),
    do: "Facebook no longer accepts the connection to your Pages. It has expired or was removed."

  defp expired_text(_network), do: "The connection to this account has expired."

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
