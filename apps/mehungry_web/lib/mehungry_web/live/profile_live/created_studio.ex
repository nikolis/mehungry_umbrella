defmodule MehungryWeb.ProfileLive.CreatedStudio do
  @moduledoc """
  The owner's "Created" tab when post tracking is on
  (`Mehungry.Social.post_tracking_enabled?/1`): a ledger of the person's recipes,
  one wide row each, with a fixed slot per social network showing where the
  recipe was posted, how the post is doing, and a way to post it. With recipe
  partners (`Mehungry.Accounts.RecipePartners`) the ledger also lists the
  partners' recipes and their posts; partners may edit, post and make the video
  of each other's recipes, but only the author may delete one. With video
  posting on (`Social.video_posting_enabled?/1`) each public recipe with a cover
  photo has "Make graphic" and "Make video" controls (`make_graphic` /
  `make_video` events), so it can be posted as the plain photo, the insight
  graphic or the video.

  Every row also has "Post text" (`show_post_text`: the caption, ready to copy)
  and a ready video has "Download" / "No logo" links
  (`MehungryWeb.RecipeVideoDownloadController`), so a recipe can be posted by
  hand to a network that is not connected, such as TikTok.

  Function components only — the state (recipes, posts, filter) lives in
  `MehungryWeb.ProfileLive.Index`, which also handles the events used here
  (`set_created_filter`, `refresh_post_stats`, `open_share`, and the existing `edit-recipe`,
  `delete_recipe`, `regenerate_recipe_image`).
  """
  use MehungryWeb, :html

  alias Mehungry.Social

  @networks [
    {"facebook", "Facebook"},
    {"instagram", "Instagram"},
    {"pinterest", "Pinterest"},
    {"tiktok", "TikTok"}
  ]

  attr :recipes, :list, required: true
  attr :posts, :map, required: true, doc: "%{recipe_id => [RecipePost]}, newest first"

  attr :video_attempts, :map,
    default: %{},
    doc: "`VideoPosts.open_by_recipe/1`: video posts still on their way, or that failed"

  attr :totals, :map, required: true
  attr :filter, :string, default: "all"
  attr :current_user, :map, required: true
  attr :allow_image_regen, :boolean, default: false

  attr :videos, :map,
    default: nil,
    doc:
      "nil while video posting is off for the person; else `%{recipe_id => :ready | :making | " <>
        "{:failed, message}}` (a recipe without a current video is absent)"

  attr :graphics, :map,
    default: nil,
    doc: "as `videos`, for the insight graphic (an image post with graphics)"

  def studio(assigns) do
    recipes = Enum.sort_by(assigns.recipes, & &1.id, :desc)
    posted = Enum.filter(recipes, &Map.has_key?(assigns.posts, &1.id))

    shown =
      case assigns.filter do
        "posted" -> posted
        "unposted" -> recipes -- posted
        _ -> recipes
      end

    assigns =
      assigns
      |> assign(:shown, shown)
      |> assign(:recipe_count, length(recipes))
      |> assign(:posted_count, length(posted))
      |> assign(:networks, networks(assigns.current_user))

    ~H"""
    <section id="created-studio" class="px-4 pb-20 w-full max-w-5xl mx-auto">
      <div class="flex flex-wrap items-baseline gap-x-4 gap-y-1 mb-4">
        <p id="created-summary" class="text-parchment-dim text-sm">
          <.figure value={@recipe_count} /> {ngettext("recipe", "recipes", @recipe_count)}
          <span aria-hidden="true">·</span> <.figure value={@posted_count} /> {gettext("posted")}
          <span :if={@totals.reach}>
            <span aria-hidden="true">·</span>
            <.figure value={@totals.reach} /> {gettext("people reached")}
          </span>
          <span :if={@totals.likes}>
            <span aria-hidden="true">·</span>
            <.figure value={@totals.likes} /> {gettext("likes and reactions")}
          </span>
        </p>
        <p :if={@totals.posts > 0} class="ml-auto text-xs text-parchment-dim flex items-center gap-3">
          <span :if={@totals.refreshed_at}>
            {gettext("Numbers from %{time}", time: clock(@totals.refreshed_at))}
          </span>
          <button
            id="refresh-post-stats"
            type="button"
            phx-click="refresh_post_stats"
            phx-disable-with={gettext("Refreshing…")}
            class="min-h-[44px] px-1 text-parchment-dim hover:text-parchment underline underline-offset-4 transition-colors motion-reduce:transition-none"
          >
            {gettext("Refresh numbers")}
          </button>
        </p>
      </div>

      <div class="flex flex-wrap items-center gap-2 mb-6">
        <.filter_chip filter="all" active={@filter} label={gettext("All")} count={@recipe_count} />
        <.filter_chip
          filter="posted"
          active={@filter}
          label={gettext("Posted")}
          count={@posted_count}
        />
        <.filter_chip
          filter="unposted"
          active={@filter}
          label={gettext("Not posted")}
          count={@recipe_count - @posted_count}
        />
        <.link
          navigate={~p"/create_recipe"}
          class="ml-auto inline-flex items-center gap-1.5 px-4 min-h-[44px] rounded-full bg-paprika hover:bg-paprika-soft text-ink font-bold text-sm transition-colors motion-reduce:transition-none"
        >
          <.icon name="hero-plus" class="w-4 h-4 flex-none" /> {gettext("New recipe")}
        </.link>
      </div>

      <button
        :if={@allow_image_regen}
        type="button"
        phx-click="regenerate_recipe_images"
        data-confirm="Regenerate AI cover images for ALL your created recipes? This runs in the background and overwrites existing images."
        class="mb-4 min-h-[44px] text-sm text-parchment-dim hover:text-parchment underline underline-offset-4 transition-colors motion-reduce:transition-none"
      >
        Regenerate all recipe images
      </button>

      <p :if={@shown == []} id="created-empty" class="text-parchment-dim text-sm py-10">
        {empty_message(@filter)}
      </p>

      <div class="flex flex-col gap-4">
        <.recipe_row
          :for={recipe <- @shown}
          recipe={recipe}
          posts={Map.get(@posts, recipe.id, [])}
          video_attempts={Map.get(@video_attempts, recipe.id, [])}
          networks={@networks}
          allow_image_regen={@allow_image_regen}
          own?={recipe.user_id == @current_user.id}
          graphic={if @graphics, do: Map.get(@graphics, recipe.id, :none)}
          video={if @videos, do: Map.get(@videos, recipe.id, :none)}
        />
      </div>
    </section>
    """
  end

  attr :recipe, :map, required: true
  attr :posts, :list, required: true
  attr :video_attempts, :list, default: []
  attr :networks, :list, required: true
  attr :allow_image_regen, :boolean, default: false

  attr :own?, :boolean,
    default: true,
    doc:
      "false for a recipe partner's recipe (Accounts.RecipePartners): it can be edited, " <>
        "posted and given a video, but only its author deletes it"

  attr :video, :any,
    default: nil,
    doc: "nil (no video control), `:none`, `:making`, `:ready` or `{:failed, message}`"

  attr :graphic, :any, default: nil, doc: "as `video`, for the insight graphic"

  defp recipe_row(assigns) do
    {diff_label, diff_dot} =
      MehungryWeb.RecipeComponents.card_difficulty(assigns.recipe.difficulty)

    assigns =
      assigns
      |> assign(:diff_label, diff_label)
      |> assign(:diff_dot, diff_dot)
      |> assign(:macros, Mehungry.AI.RecipeInsight.macros(assigns.recipe))
      |> assign(:servings_known?, Mehungry.Food.servings_known?(assigns.recipe))
      |> assign(:by_network, Enum.group_by(assigns.posts, & &1.platform))

    ~H"""
    <article
      id={"created-recipe-#{@recipe.id}"}
      class="bg-ink-panel rounded-2xl border border-ink-panel2 overflow-hidden"
    >
      <div class="flex gap-4 p-4">
        <.link
          patch={"/profile/show_recipe/#{@recipe.id}"}
          class="flex-none w-24 sm:w-36 aspect-video rounded-xl overflow-hidden bg-ink-panel2"
        >
          <img
            :if={@recipe.image_url}
            src={MehungryWeb.ImageUrls.resized(@recipe.image_url, 400)}
            loading="lazy"
            decoding="async"
            alt={@recipe.title}
            class="w-full h-full object-cover"
          />
        </.link>

        <div class="min-w-0 flex-1">
          <p class="font-mono text-[0.7rem] tracking-[0.14em] uppercase text-parchment-dim flex items-center gap-2 mb-1 flex-wrap">
            <span :if={@recipe.cousine not in [nil, ""]}>{@recipe.cousine}</span>
            <span class="inline-flex items-center gap-1.5">
              <span class={["w-1.5 h-1.5 rounded-full", @diff_dot]}></span>{@diff_label}
            </span>
          </p>
          <h2 class="recipe_title font-display font-medium text-lg leading-tight text-parchment line-clamp-2">
            <.link
              patch={"/profile/show_recipe/#{@recipe.id}"}
              class="hover:text-paprika-soft transition-colors motion-reduce:transition-none"
            >
              {@recipe.title}
            </.link>
          </h2>
          <p
            :if={@servings_known? and @macros.calories > 0}
            class="mt-1 text-sm text-parchment-dim [font-variant-numeric:tabular-nums]"
          >
            <b class="text-parchment font-semibold">{round(@macros.calories)}</b>
            kcal <span aria-hidden="true">·</span>
            <b class="text-parchment font-semibold">{round(@macros.protein_g)}</b>g {gettext(
              "protein"
            )} <span aria-hidden="true">·</span>
            <b class="text-parchment font-semibold">{round(@macros.carbs_g)}</b>g {gettext("carbs")}
            <span aria-hidden="true">·</span>
            <b class="text-parchment font-semibold">{round(@macros.fat_g)}</b>g {gettext("fat")}
          </p>
        </div>

        <div class="flex-none flex flex-col sm:flex-row items-end sm:items-start gap-1 text-sm">
          <button
            id={"edit-recipe-#{@recipe.id}"}
            type="button"
            phx-click="edit-recipe"
            phx-value-id={@recipe.id}
            class="min-h-[44px] px-2 text-parchment-dim hover:text-parchment transition-colors motion-reduce:transition-none"
          >
            {gettext("Edit")}
          </button>
          <button
            :if={@allow_image_regen}
            id={"regen-image-#{@recipe.id}"}
            type="button"
            phx-click="regenerate_recipe_image"
            phx-value-id={@recipe.id}
            data-confirm="Regenerate this recipe's cover image with the alternative provider? This overwrites the current image."
            class="min-h-[44px] px-2 text-parchment-dim hover:text-parchment transition-colors motion-reduce:transition-none"
          >
            New image
          </button>
          <button
            id={"post-text-#{@recipe.id}"}
            type="button"
            phx-click="show_post_text"
            phx-value-id={@recipe.id}
            class="min-h-[44px] px-2 text-parchment-dim hover:text-parchment transition-colors motion-reduce:transition-none"
          >
            {gettext("Post text")}
          </button>
          <.media_control
            :if={@graphic && makeable?(@recipe)}
            kind={:graphic}
            recipe={@recipe}
            state={@graphic}
          />
          <.media_control
            :if={@video && makeable?(@recipe)}
            kind={:video}
            recipe={@recipe}
            state={@video}
          />
          <button
            :if={@own?}
            id={"delete-recipe-#{@recipe.id}"}
            type="button"
            phx-click="delete_recipe"
            phx-value-id={@recipe.id}
            data-confirm={"Delete \"#{@recipe.title}\"? This can't be undone."}
            class="min-h-[44px] px-2 text-red-400/80 hover:text-red-400 transition-colors motion-reduce:transition-none"
          >
            {gettext("Delete")}
          </button>
        </div>
      </div>

      <%!-- Distribution strip: one fixed slot per network, filled or not, so
            "not posted there yet" reads as clearly as "posted". --%>
      <div
        :if={@networks != []}
        class="grid grid-cols-1 md:grid-cols-3 border-t border-ink-panel2 divide-y md:divide-y-0 md:divide-x divide-ink-panel2"
      >
        <.slot_cell
          :for={network <- @networks}
          recipe={@recipe}
          network={network}
          posts={Map.get(@by_network, network.key, [])}
          video_attempts={Enum.filter(@video_attempts, &(&1.platform == network.key))}
        />
      </div>
    </article>
    """
  end

  # Both are made from the recipe's cover photo and only a public recipe can be
  # posted, so the controls are offered for those alone.
  defp makeable?(recipe),
    do: recipe.private != true and is_binary(recipe.image_url) and recipe.image_url != ""

  attr :kind, :atom, required: true, values: [:graphic, :video]
  attr :recipe, :map, required: true
  attr :state, :any, required: true

  # Make the recipe's insight graphic (an image post "with graphics") or its
  # insight video (a Reel / TikTok) — the share dialog then offers it next to
  # the plain cover photo.
  defp media_control(assigns) do
    assigns = assign(assigns, :labels, media_labels(assigns.kind))

    ~H"""
    <span
      id={"#{@kind}-#{@recipe.id}"}
      data-state={media_state(@state)}
      class="inline-flex items-center gap-1"
    >
      <%= case @state do %>
        <% :making -> %>
          <span role="status" class="min-h-[44px] inline-flex items-center px-2 text-parchment-dim">
            {@labels.making}
          </span>
        <% :ready -> %>
          <span class="min-h-[44px] inline-flex items-center pl-2 text-basil">
            {@labels.ready}
          </span>
          <%!-- Download it to post by hand where no account is connected
                (e.g. TikTok): with the m3hungry mark, or without it. --%>
          <a
            :if={@kind == :video}
            id={"download-video-#{@recipe.id}"}
            href={~p"/profile/recipes/#{@recipe.id}/video/download"}
            download
            class="min-h-[44px] inline-flex items-center px-2 text-parchment-dim hover:text-parchment underline underline-offset-4 transition-colors motion-reduce:transition-none"
          >
            {gettext("Download")}
          </a>
          <a
            :if={@kind == :video}
            id={"download-plain-video-#{@recipe.id}"}
            href={~p"/profile/recipes/#{@recipe.id}/video/download?plain=1"}
            download
            title={gettext("The video without the m3hungry logo")}
            class="min-h-[44px] inline-flex items-center px-2 text-parchment-dim hover:text-parchment underline underline-offset-4 transition-colors motion-reduce:transition-none"
          >
            {gettext("No logo")}
          </a>
          <button
            id={"make-#{@kind}-#{@recipe.id}"}
            type="button"
            phx-click={"make_#{@kind}"}
            phx-value-id={@recipe.id}
            class="min-h-[44px] px-2 text-parchment-dim hover:text-parchment underline underline-offset-4 transition-colors motion-reduce:transition-none"
          >
            {gettext("Make again")}
          </button>
        <% other -> %>
          <span
            :if={match?({:failed, _}, other)}
            class="min-h-[44px] inline-flex items-center pl-2 text-paprika-soft"
          >
            {elem(other, 1)}
          </span>
          <button
            id={"make-#{@kind}-#{@recipe.id}"}
            type="button"
            phx-click={"make_#{@kind}"}
            phx-value-id={@recipe.id}
            class="min-h-[44px] px-2 text-parchment-dim hover:text-parchment transition-colors motion-reduce:transition-none"
          >
            {@labels.make}
          </button>
      <% end %>
    </span>
    """
  end

  defp media_labels(:graphic),
    do: %{
      make: gettext("Make graphic"),
      making: gettext("Making the graphic…"),
      ready: gettext("Graphic ready")
    }

  defp media_labels(:video),
    do: %{
      make: gettext("Make video"),
      making: gettext("Making the video…"),
      ready: gettext("Video ready")
    }

  defp media_state({:failed, _}), do: "failed"
  defp media_state(state), do: to_string(state)

  attr :recipe, :map, required: true
  attr :network, :map, required: true
  attr :posts, :list, required: true
  attr :video_attempts, :list, default: []

  defp slot_cell(assigns) do
    {latest, earlier} =
      case assigns.posts do
        [latest | earlier] -> {latest, earlier}
        [] -> {nil, []}
      end

    assigns =
      assigns
      |> assign(:latest, latest)
      |> assign(:earlier, earlier)

    ~H"""
    <div
      id={"slot-#{@recipe.id}-#{@network.key}"}
      data-state={slot_state(@latest, @network)}
      class="p-4 min-w-0"
    >
      <p class="font-mono text-[0.7rem] tracking-[0.14em] uppercase text-parchment-dim mb-2">
        {@network.name}
      </p>

      <%!-- A video is posted in the background: say where it stands, and keep
            a failure in view until the next post to that destination. --%>
      <p
        :for={{attempt, index} <- Enum.with_index(@video_attempts)}
        id={"video-attempt-#{@recipe.id}-#{@network.key}-#{index}"}
        data-state={attempt.state}
        role={if attempt.state == :posting, do: "status"}
        class={[
          "mb-2 text-sm",
          if(attempt.state == :posting, do: "text-parchment-dim", else: "text-paprika-soft")
        ]}
      >
        {video_attempt_text(attempt)}
      </p>

      <%= cond do %>
        <% @latest -> %>
          <.post_line post={@latest} />
          <p class="mt-2 flex flex-wrap items-center gap-x-4 text-sm">
            <a
              :if={@latest.permalink}
              href={@latest.permalink}
              target="_blank"
              rel="noopener"
              class="min-h-[44px] inline-flex items-center text-parchment-dim hover:text-parchment underline underline-offset-4 transition-colors motion-reduce:transition-none"
            >
              {gettext("View post")}
            </a>
            <button
              :if={@network.connected}
              type="button"
              phx-click="open_share"
              phx-value-id={@recipe.id}
              phx-value-network={@network.key}
              class="min-h-[44px] inline-flex items-center text-parchment-dim hover:text-parchment underline underline-offset-4 transition-colors motion-reduce:transition-none"
            >
              {gettext("Post again")}
            </button>
          </p>
          <details :if={@earlier != []} class="mt-1 text-sm">
            <summary class="cursor-pointer text-parchment-dim hover:text-parchment min-h-[44px] flex items-center">
              {ngettext("%{count} earlier post", "%{count} earlier posts", length(@earlier))}
            </summary>
            <div class="flex flex-col gap-3 pt-1">
              <.post_line :for={post <- @earlier} post={post} />
            </div>
          </details>
        <% @network.connected -> %>
          <div class="flex items-center justify-between gap-3 rounded-xl border border-dashed border-parchment-dim/30 px-3">
            <span class="text-sm text-parchment-dim">{gettext("Not posted")}</span>
            <button
              id={"post-#{@recipe.id}-#{@network.key}"}
              type="button"
              phx-click="open_share"
              phx-value-id={@recipe.id}
              phx-value-network={@network.key}
              class="min-h-[44px] inline-flex items-center font-semibold text-sm text-parchment hover:text-paprika-soft transition-colors motion-reduce:transition-none"
            >
              {gettext("Post")}
            </button>
          </div>
        <% true -> %>
          <div class="flex items-center justify-between gap-3 rounded-xl border border-dashed border-parchment-dim/30 px-3">
            <span class="text-sm text-parchment-dim">{gettext("Account not connected")}</span>
            <.link
              navigate={~p"/profile?#{[tab: "connected_accounts"]}"}
              class="min-h-[44px] inline-flex items-center text-sm text-parchment-dim hover:text-parchment underline underline-offset-4 transition-colors motion-reduce:transition-none"
            >
              {gettext("Connect")}
            </.link>
          </div>
      <% end %>
    </div>
    """
  end

  attr :post, :map, required: true

  defp post_line(assigns) do
    numbers = numbers(assigns.post)

    assigns =
      assigns
      |> assign(:numbers, numbers)
      |> assign(:ninety_day_note, ninety_day_note?(assigns.post, numbers))

    ~H"""
    <div id={"social-post-#{@post.id}"}>
      <p class="text-sm text-parchment truncate">
        <span :if={@post.target_name not in [nil, ""]}>{@post.target_name} · </span>{day(
          @post.posted_at
        )}
        <span
          :if={@post.media_type == "video"}
          id={"social-post-#{@post.id}-video"}
          class="ml-1 font-mono text-[0.65rem] tracking-[0.12em] uppercase text-parchment-dim border border-parchment-dim/40 rounded px-1 py-0.5"
        >
          {video_label(@post.platform)}
        </span>
        <%!-- Photo posts are tagged too, so a photo and a Reel of the same
              recipe on the same network are never confused. --%>
        <span
          :if={@post.media_type != "video" and @post.platform in ["facebook", "instagram"]}
          id={"social-post-#{@post.id}-photo"}
          class="ml-1 font-mono text-[0.65rem] tracking-[0.12em] uppercase text-parchment-dim border border-parchment-dim/40 rounded px-1 py-0.5"
        >
          {gettext("Photo")}
        </span>
      </p>
      <p
        :if={@numbers != []}
        class="mt-1 flex flex-wrap gap-x-3 gap-y-0.5 text-sm text-parchment-dim"
      >
        <span :for={{_key, label, value} <- @numbers}><.figure value={value} /> {label}</span>
      </p>
      <p :if={@ninety_day_note} class="mt-0.5 text-xs text-parchment-dim">
        {gettext("Impressions, saves and clicks: last 90 days")}
      </p>
      <p :if={@numbers == []} class="mt-1 text-sm text-parchment-dim">
        <%= cond do %>
          <% is_nil(@post.stats_fetched_at) -> %>
            {gettext("Numbers are on their way")}
          <% @post.stats_error -> %>
            {gettext("The network didn't share numbers for this post")}
          <% true -> %>
            {gettext("No activity yet")}
        <% end %>
      </p>
    </div>
    """
  end

  attr :filter, :string, required: true
  attr :active, :string, required: true
  attr :label, :string, required: true
  attr :count, :integer, required: true

  defp filter_chip(assigns) do
    ~H"""
    <button
      id={"created-filter-#{@filter}"}
      type="button"
      phx-click="set_created_filter"
      phx-value-filter={@filter}
      aria-pressed={to_string(@filter == @active)}
      class={[
        "min-h-[44px] px-4 rounded-full border text-sm transition-colors motion-reduce:transition-none",
        if(@filter == @active,
          do: "border-parchment-dim bg-ink-panel2 text-parchment",
          else: "border-ink-panel2 text-parchment-dim hover:text-parchment"
        )
      ]}
    >
      {@label} <span class="[font-variant-numeric:tabular-nums] text-basil font-bold">{@count}</span>
    </button>
    """
  end

  attr :value, :any, required: true

  # Every number on the page: basil, tabular.
  defp figure(assigns) do
    ~H"""
    <span class="[font-variant-numeric:tabular-nums] text-basil font-bold">{number(@value)}</span>
    """
  end

  # The networks this person may post to, with whether an account is connected.
  defp networks(user) do
    for {key, name} <- @networks, Social.platform_enabled?(key, user) do
      %{key: key, name: name, connected: Social.ShareDialog.account_connected?(user, key)}
    end
  end

  defp slot_state(nil, %{connected: true}), do: "empty"
  defp slot_state(nil, _network), do: "disconnected"
  defp slot_state(_post, _network), do: "posted"

  defp video_label("pinterest"), do: gettext("Video pin")
  defp video_label("tiktok"), do: gettext("Video")
  defp video_label(_reels), do: gettext("Reel")

  defp video_attempt_text(%{state: :posting} = attempt),
    do: gettext("Posting the video to %{name}…", name: attempt.name || gettext("this account"))

  defp video_attempt_text(%{state: :unknown} = attempt),
    do:
      gettext(
        "The video post to %{name} was interrupted. Check the account before posting again.",
        name: attempt.name || gettext("this account")
      )

  defp video_attempt_text(attempt),
    do:
      gettext("The video post to %{name} failed: %{reason}",
        name: attempt.name || gettext("this account"),
        reason: attempt.message || gettext("unknown reason")
      )

  # One reading order for every network — Instagram's, with Pinterest's clicks last.
  @stat_order ~w(reach views likes comments saves shares clicks)

  # Pinterest reads these three over the last 90 days; the rest are lifetime totals.
  @pinterest_90_day_keys ~w(views saves clicks)

  # The post's numbers in reading order as `{key, label, value}`, with the
  # network's own word for each. A zero is left out: a post with nothing but
  # zeros reads "No activity yet" instead of a row of them.
  defp numbers(%{stats: stats, platform: platform}) do
    stats = stats || %{}

    for key <- @stat_order,
        label = stat_label(platform, key),
        value = stats[key],
        is_number(value) and value > 0 do
      {key, label, value}
    end
  end

  defp ninety_day_note?(%{platform: "pinterest"}, numbers),
    do: Enum.any?(numbers, fn {key, _label, _value} -> key in @pinterest_90_day_keys end)

  defp ninety_day_note?(_post, _numbers), do: false

  # The network's word for a statistic; nil when the network has no such number.
  defp stat_label("facebook", "reach"), do: gettext("reached")
  defp stat_label("facebook", "views"), do: gettext("views")
  defp stat_label("facebook", "likes"), do: gettext("reactions")
  defp stat_label("facebook", "comments"), do: gettext("comments")
  defp stat_label("facebook", "shares"), do: gettext("shares")
  defp stat_label("facebook", _key), do: nil

  defp stat_label("pinterest", "views"), do: gettext("impressions")
  defp stat_label("pinterest", "likes"), do: gettext("reactions")
  defp stat_label("pinterest", "comments"), do: gettext("comments")
  defp stat_label("pinterest", "saves"), do: gettext("saves")
  defp stat_label("pinterest", "clicks"), do: gettext("clicks")
  defp stat_label("pinterest", _key), do: nil

  # No numbers are read for TikTok.
  defp stat_label("tiktok", _key), do: nil

  defp stat_label(_instagram, "reach"), do: gettext("reached")
  defp stat_label(_instagram, "views"), do: gettext("views")
  defp stat_label(_instagram, "likes"), do: gettext("likes")
  defp stat_label(_instagram, "comments"), do: gettext("comments")
  defp stat_label(_instagram, "saves"), do: gettext("saves")
  defp stat_label(_instagram, "shares"), do: gettext("shares")
  defp stat_label(_instagram, _key), do: nil

  defp empty_message("posted"), do: gettext("None of your recipes has been posted yet.")
  defp empty_message("unposted"), do: gettext("Every recipe has been posted somewhere.")
  defp empty_message(_all), do: gettext("You haven't created a recipe yet.")

  defp number(value) when is_number(value) do
    value
    |> round()
    |> Integer.to_string()
    |> String.replace(~r/\B(?=(\d{3})+$)/, ",")
  end

  defp number(_value), do: "—"

  defp day(%DateTime{} = at), do: Calendar.strftime(at, "%-d %b %Y")
  defp day(_at), do: ""

  defp clock(%DateTime{} = at), do: Calendar.strftime(at, "%-d %b, %H:%M UTC")
end
