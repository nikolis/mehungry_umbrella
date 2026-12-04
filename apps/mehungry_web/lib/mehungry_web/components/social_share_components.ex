defmodule MehungryWeb.SocialShareComponents do
  @moduledoc """
  The pieces of the "post my recipe" dialog (`MehungryWeb.SocialMediaPostComponent`)
  that are the same on every network:

    * `header/1` — which network this dialog posts to
    * `notice/1` — "not connected / reconnect / nothing to pick"
    * `share_image/1` — which image goes out (cover photo or insight graphic)
    * `target_option/1` — one selectable destination (a Facebook Page, an
      Instagram account, a Pinterest board)
    * `post_preview/1` — the post as it will be sent, from a
      `Mehungry.Social.PostPreview`

  A new network needs no new markup: give `target_option/1` its destinations and
  `post_preview/1` a `PostPreview` for it (plus one `preview_card/1` clause for
  its layout).
  """
  use Phoenix.Component

  import MehungryWeb.CoreComponents, only: [icon: 1]

  alias Mehungry.Social.PostPreview

  @eyebrow "font-mono text-[0.7rem] tracking-[0.14em] uppercase text-parchment-dim"

  # ── Header ───────────────────────────────────────────────────────────────

  attr :network, :string, required: true
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil

  def header(assigns) do
    ~H"""
    <div class="flex items-center gap-3 pb-4 pr-8 border-b border-ink-panel2">
      <.network_mark network={@network} />
      <div class="min-w-0">
        <h3 class="text-lg font-display font-medium text-parchment">{@title}</h3>
        <p :if={@subtitle} id="share-recipe" class="text-sm text-parchment-dim truncate">
          {@subtitle}
        </p>
      </div>
    </div>
    """
  end

  attr :network, :string, required: true

  defp network_mark(%{network: "pinterest"} = assigns) do
    ~H"""
    <div class="w-10 h-10 rounded-xl bg-red-600 flex items-center justify-center flex-shrink-0">
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="white" class="w-6 h-6">
        <path d="M12 0C5.373 0 0 5.373 0 12c0 5.084 3.163 9.426 7.627 11.174-.105-.949-.2-2.405.042-3.441.218-.937 1.407-5.965 1.407-5.965s-.359-.719-.359-1.782c0-1.668.967-2.914 2.171-2.914 1.023 0 1.518.769 1.518 1.69 0 1.029-.655 2.568-.994 3.995-.283 1.194.599 2.169 1.777 2.169 2.133 0 3.772-2.249 3.772-5.495 0-2.873-2.064-4.882-5.012-4.882-3.414 0-5.418 2.561-5.418 5.207 0 1.031.397 2.138.893 2.738a.36.36 0 0 1 .083.345l-.333 1.36c-.053.22-.174.267-.402.161-1.499-.698-2.436-2.889-2.436-4.649 0-3.785 2.75-7.262 7.929-7.262 4.163 0 7.398 2.967 7.398 6.931 0 4.136-2.607 7.464-6.227 7.464-1.216 0-2.359-.632-2.75-1.378l-.748 2.853c-.271 1.043-1.002 2.35-1.492 3.146C9.57 23.812 10.763 24 12 24c6.627 0 12-5.373 12-12S18.627 0 12 0z" />
      </svg>
    </div>
    """
  end

  defp network_mark(%{network: "tiktok"} = assigns) do
    ~H"""
    <div class="w-10 h-10 rounded-xl bg-black border border-ink-panel2 flex items-center justify-center flex-shrink-0">
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="white" class="w-5 h-5">
        <path d="M19.59 6.69a4.83 4.83 0 0 1-3.77-4.25V2h-3.45v13.67a2.89 2.89 0 0 1-5.2 1.74 2.89 2.89 0 0 1 2.31-4.64 2.93 2.93 0 0 1 .88.13V9.4a6.84 6.84 0 0 0-1-.05A6.33 6.33 0 0 0 5 20.1a6.34 6.34 0 0 0 10.86-4.43v-7a8.16 8.16 0 0 0 4.77 1.52v-3.4a4.85 4.85 0 0 1-1-.1z" />
      </svg>
    </div>
    """
  end

  defp network_mark(%{network: "instagram"} = assigns) do
    ~H"""
    <div class="w-10 h-10 rounded-xl bg-gradient-to-br from-purple-500 via-pink-500 to-orange-400 flex items-center justify-center flex-shrink-0">
      <img src="/images/instagram-svgrepo-com.svg" alt="" class="w-6 h-6 brightness-0 invert" />
    </div>
    """
  end

  defp network_mark(assigns) do
    ~H"""
    <div class="w-10 h-10 rounded-full bg-blue-600 flex items-center justify-center flex-shrink-0">
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="white" class="w-5 h-5">
        <path d="M22 12c0-5.523-4.477-10-10-10S2 6.477 2 12c0 4.991 3.657 9.128 8.438 9.878V14.89h-2.54V12h2.54V9.797c0-2.506 1.492-3.89 3.777-3.89 1.094 0 2.238.195 2.238.195v2.46h-1.26c-1.243 0-1.63.771-1.63 1.562V12h2.773l-.443 2.89h-2.33v6.988C18.343 21.128 22 16.991 22 12z" />
      </svg>
    </div>
    """
  end

  # ── Notice ───────────────────────────────────────────────────────────────

  attr :id, :string, default: nil
  attr :tone, :atom, default: :info, values: [:info, :warning]
  slot :inner_block, required: true

  def notice(assigns) do
    ~H"""
    <div id={@id} class="flex items-start gap-3 p-4 rounded-lg border border-ink-panel2 bg-black/20">
      <.icon
        name="hero-exclamation-circle"
        class={
          "h-5 w-5 flex-shrink-0 mt-0.5 " <>
            if(@tone == :warning, do: "text-amber-400", else: "text-parchment-dim")
        }
      />
      <p class="text-sm text-parchment-dim min-w-0">{render_slot(@inner_block)}</p>
    </div>
    """
  end

  # ── Section label ────────────────────────────────────────────────────────

  attr :id, :string, default: nil
  slot :inner_block, required: true

  def eyebrow(assigns) do
    assigns = assign(assigns, :class, @eyebrow)

    ~H"""
    <p id={@id} class={@class}>{render_slot(@inner_block)}</p>
    """
  end

  # ── TikTok's settings for one post ───────────────────────────────────────

  attr :settings, :map,
    required: true,
    doc: "`ShareDialog.post_settings/2`: the account and what it allows"

  attr :form, :map,
    required: true,
    doc:
      "the person's choices: `privacy_level` (\"\" until chosen) and the booleans " <>
        "`allow_comment`, `allow_duet`, `allow_stitch`, `disclose`, `your_brand`, `branded_content`"

  attr :target, :any, required: true

  @doc """
  What TikTok requires a person to choose for each post, with nothing chosen
  for them: who can see it (no default), comments / duet / stitch (off until
  turned on, greyed where the account has them off), and whether the post is
  commercial. Emits `"tiktok_settings"` with `%{"tiktok" => %{…}}` on every
  change; a box that is not ticked is absent from it.
  """
  def tiktok_settings(assigns) do
    assigns = assign(assigns, :eyebrow, @eyebrow)

    ~H"""
    <form
      id="share-tiktok-settings"
      phx-change="tiktok_settings"
      phx-submit="tiktok_settings"
      phx-target={@target}
      class="space-y-4"
    >
      <div class="flex items-center gap-2.5 min-w-0">
        <img
          :if={@settings.avatar}
          src={@settings.avatar}
          alt=""
          class="w-8 h-8 rounded-full bg-ink-panel2 flex-shrink-0 object-cover"
        />
        <p class="text-sm text-parchment-dim min-w-0 truncate">
          Posting as
          <span id="share-tiktok-creator" class="font-semibold text-parchment">
            {@settings.nickname}
          </span>
        </p>
      </div>

      <div class="space-y-1.5">
        <label for="share-tiktok-privacy" class={@eyebrow}>Who can see this post</label>
        <select
          id="share-tiktok-privacy"
          name="tiktok[privacy_level]"
          class="block w-full rounded-lg border border-ink-panel2 bg-ink-panel2/40 px-2.5 py-2 text-sm text-parchment focus:border-paprika focus:outline-none focus:ring-0"
        >
          <option value="" disabled selected={@form.privacy_level == ""}>Choose…</option>
          <option
            :for={option <- @settings.privacy_options}
            value={option.value}
            selected={@form.privacy_level == option.value}
            disabled={@form.branded_content and option.value == "SELF_ONLY"}
            title={
              if(@form.branded_content and option.value == "SELF_ONLY",
                do: "Branded content visibility cannot be set to private."
              )
            }
          >
            {option.label}
          </option>
        </select>
        <p :if={not @settings.audited} id="share-tiktok-unaudited" class="text-xs text-parchment-dim">
          TikTok has not yet approved this app for public posts. Until it does, your TikTok
          account must be set to private and the post goes out as "Only me".
        </p>
      </div>

      <fieldset class="space-y-1.5">
        <legend class={@eyebrow}>Allow people to</legend>
        <.tiktok_check
          id="share-tiktok-comment"
          name="tiktok[allow_comment]"
          label="Comment"
          checked={@form.allow_comment}
          disabled={@settings.comment_disabled}
        />
        <.tiktok_check
          id="share-tiktok-duet"
          name="tiktok[allow_duet]"
          label="Duet"
          checked={@form.allow_duet}
          disabled={@settings.duet_disabled}
        />
        <.tiktok_check
          id="share-tiktok-stitch"
          name="tiktok[allow_stitch]"
          label="Stitch"
          checked={@form.allow_stitch}
          disabled={@settings.stitch_disabled}
        />
      </fieldset>

      <fieldset class="space-y-1.5">
        <legend class={@eyebrow}>Commercial content</legend>
        <.tiktok_check
          id="share-tiktok-disclose"
          name="tiktok[disclose]"
          label="This post promotes a brand, product or service"
          checked={@form.disclose}
        />
        <div :if={@form.disclose} class="pl-6 space-y-1.5">
          <.tiktok_check
            id="share-tiktok-your-brand"
            name="tiktok[your_brand]"
            label="Your brand"
            note="You are promoting yourself or your own business."
            checked={@form.your_brand}
          />
          <.tiktok_check
            id="share-tiktok-branded"
            name="tiktok[branded_content]"
            label="Branded content"
            note="You are promoting another brand or a third party."
            checked={@form.branded_content}
          />
          <p id="share-tiktok-label" class="text-xs text-parchment-dim">
            {tiktok_label_text(@form)}
          </p>
        </div>
      </fieldset>
    </form>
    """
  end

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :note, :string, default: nil
  attr :checked, :boolean, required: true
  attr :disabled, :boolean, default: false

  defp tiktok_check(assigns) do
    ~H"""
    <label
      for={@id}
      class={[
        "flex items-start gap-2 text-sm",
        if(@disabled, do: "text-parchment-dim/60 cursor-not-allowed", else: "text-parchment")
      ]}
      title={if @disabled, do: "Turned off for this TikTok account."}
    >
      <input
        id={@id}
        type="checkbox"
        name={@name}
        value="true"
        checked={@checked and not @disabled}
        disabled={@disabled}
        class="mt-0.5 h-4 w-4 rounded border-ink-panel2 bg-ink-panel2 text-paprika focus:ring-paprika"
      />
      <span class="min-w-0">
        {@label}
        <span :if={@note} class="block text-xs text-parchment-dim">{@note}</span>
      </span>
    </label>
    """
  end

  # TikTok's wording for what the post will be labeled as.
  defp tiktok_label_text(%{branded_content: true}),
    do: "Your video will be labeled as \"Paid partnership\"."

  defp tiktok_label_text(%{your_brand: true}),
    do: "Your video will be labeled as \"Promotional content\"."

  defp tiktok_label_text(_form),
    do: "You need to indicate if your content promotes yourself, a third party, or both."

  attr :branded, :boolean, default: false

  @doc "The agreement TikTok requires next to the button that posts."
  def tiktok_consent(assigns) do
    ~H"""
    <p id="share-tiktok-consent" class="w-full text-xs text-parchment-dim">
      By posting, you agree to TikTok's
      <a
        :if={@branded}
        href="https://www.tiktok.com/legal/page/global/bc-policy/en"
        target="_blank"
        rel="noopener"
        class="underline hover:text-parchment"
      >Branded Content Policy</a>
      <span :if={@branded}>and</span>
      <a
        href="https://www.tiktok.com/legal/page/global/music-usage-confirmation/en"
        target="_blank"
        rel="noopener"
        class="underline hover:text-parchment"
      >Music Usage Confirmation</a>.
    </p>
    """
  end

  # ── Image choice ─────────────────────────────────────────────────────────

  attr :options, :map, default: nil

  attr :video, :map,
    default: nil,
    doc: "`ShareDialog.video_option/3`: the insight video, when it can be posted"

  attr :choice, :atom, required: true
  attr :target, :any, required: true

  @doc """
  The choice between the cover photo and the insight graphic. Rendered only
  when the recipe has both — with one image there is nothing to choose, and the
  preview already shows it. Emits `"select_share_image"` with
  `%{"choice" => "cover" | "graphic"}`.
  """
  def share_image(assigns) do
    assigns =
      assign(
        assigns,
        :has_graphic,
        not is_nil(assigns.options) and is_binary(assigns.options.cover) and
          is_binary(assigns.options.graphic)
      )

    ~H"""
    <div :if={@has_graphic or @video} id="share-image" class="space-y-2">
      <.eyebrow>{if @video, do: "Image or video", else: "Image"}</.eyebrow>
      <div class="flex gap-3">
        <.share_image_option
          :if={@options && @options.cover}
          value="cover"
          label="Cover photo"
          url={@options.cover}
          selected={@choice == :cover}
          target={@target}
        />
        <.share_image_option
          :if={@has_graphic}
          value="graphic"
          label="Insight graphic"
          url={@options.graphic}
          selected={@choice == :graphic}
          target={@target}
        />
        <.share_image_option
          :if={@video}
          value="video"
          label="Video"
          video={@video.url}
          selected={@choice == :video}
          target={@target}
        />
      </div>
      <p
        :if={@has_graphic and not @options.graphic_current?}
        id="share-image-stale"
        class="text-xs text-parchment-dim"
      >
        The insight graphic may show an earlier cover photo. Generate a new one to use the current photo.
      </p>
    </div>
    """
  end

  attr :value, :string, required: true
  attr :label, :string, required: true
  attr :url, :string, default: nil
  attr :video, :string, default: nil, doc: "a video URL, shown paused on a late frame"
  attr :selected, :boolean, required: true
  attr :target, :any, required: true

  defp share_image_option(assigns) do
    ~H"""
    <button
      id={"share-image-#{@value}"}
      type="button"
      phx-click="select_share_image"
      phx-value-choice={@value}
      phx-target={@target}
      aria-pressed={to_string(@selected)}
      class={[
        "relative w-28 text-left rounded-xl border overflow-hidden transition-colors motion-reduce:transition-none",
        "focus:outline-none focus-visible:ring-2 focus-visible:ring-paprika",
        if(@selected,
          do: "border-paprika bg-paprika/10",
          else: "border-ink-panel2 hover:border-parchment-dim"
        )
      ]}
    >
      <img
        :if={@url}
        src={MehungryWeb.ImageUrls.resized(@url, 400)}
        alt=""
        class="w-full aspect-square object-cover"
      />
      <%!-- `#t=8`: paused on a frame where the whole card is on screen. --%>
      <video
        :if={@video}
        src={@video <> "#t=8"}
        muted
        playsinline
        preload="metadata"
        class="w-full aspect-square object-cover bg-ink-panel2"
      ></video>
      <%!-- Same selection mark as a destination row. --%>
      <span
        :if={@selected}
        aria-hidden="true"
        class="absolute top-1.5 right-1.5 w-5 h-5 rounded-full bg-paprika flex items-center justify-center"
      >
        <.icon name="hero-check-mini" class="h-4 w-4 text-ink" />
      </span>
      <span class={[
        "block px-2 py-1.5 text-xs",
        if(@selected, do: "text-parchment font-semibold", else: "text-parchment-dim")
      ]}>
        {@label}
      </span>
    </button>
    """
  end

  # ── Destination ──────────────────────────────────────────────────────────

  attr :id, :string, required: true
  attr :value, :string, required: true, doc: "sent as `id` with the event"
  attr :name, :string, required: true
  attr :meta, :string, default: nil
  attr :thumb, :string, default: nil, doc: "image URL; the name's initial is shown without one"
  attr :selected, :boolean, required: true
  attr :mode, :atom, default: :single, values: [:single, :multi]
  attr :target, :any, default: nil
  attr :event, :string, default: "toggle_target"

  @doc """
  One selectable destination row. `:multi` behaves as a checkbox (several can be
  on), `:single` as a radio button. Emits `event` with `%{"id" => value}`.
  """
  def target_option(assigns) do
    ~H"""
    <button
      id={@id}
      type="button"
      role={if @mode == :multi, do: "checkbox", else: "radio"}
      aria-checked={to_string(@selected)}
      phx-click={@event}
      phx-value-id={@value}
      phx-target={@target}
      class={[
        "group flex items-center gap-3 w-full p-2.5 rounded-xl border text-left",
        "transition-colors motion-reduce:transition-none",
        "focus:outline-none focus-visible:ring-2 focus-visible:ring-paprika",
        if(@selected,
          do: "border-paprika bg-paprika/10",
          else: "border-ink-panel2 bg-black/20 hover:border-parchment-dim"
        )
      ]}
    >
      <span class="w-10 h-10 rounded-lg overflow-hidden bg-ink-panel2 flex-shrink-0 flex items-center justify-center text-sm font-semibold text-parchment-dim">
        <img :if={@thumb} src={@thumb} alt="" class="w-full h-full object-cover" />
        <span :if={!@thumb} aria-hidden="true">{initial(@name)}</span>
      </span>
      <span class="min-w-0 flex-1">
        <span class="block text-sm font-semibold text-parchment truncate">{@name}</span>
        <span :if={@meta} class="block text-xs text-parchment-dim truncate">{@meta}</span>
      </span>
      <span
        aria-hidden="true"
        class={[
          "w-5 h-5 flex-shrink-0 flex items-center justify-center border",
          if(@mode == :multi, do: "rounded-md", else: "rounded-full"),
          if(@selected,
            do: "bg-paprika border-paprika",
            else: "border-parchment-dim/60 group-hover:border-parchment-dim"
          )
        ]}
      >
        <.icon :if={@selected} name="hero-check-mini" class="h-4 w-4 text-ink" />
      </span>
    </button>
    """
  end

  defp initial(name) when is_binary(name) do
    name |> String.trim_leading("@") |> String.first() |> to_string() |> String.upcase()
  end

  defp initial(_name), do: ""

  # ── Preview ──────────────────────────────────────────────────────────────

  attr :preview, PostPreview, required: true, doc: "as it will be sent (edits applied)"
  attr :draft, :string, required: true, doc: "the text in the editor, as typed"
  attr :edited, :boolean, default: false
  attr :credit_note, :string, default: nil, doc: "a source credit that posting will add back"
  attr :image_url, :string, default: nil, doc: "the chosen image; falls back to the preview's own"
  attr :video_url, :string, default: nil, doc: "the video, when that is what is being posted"
  attr :identity, :string, default: nil, doc: "who it posts as / where: Page, @account or board"
  attr :more, :integer, default: 0, doc: "further destinations getting the same post"
  attr :target, :any, default: nil

  @doc """
  The post as it will be sent: image, text, link, and how long the text is
  against the network's limit. The text is editable in place (`"edit_text"`,
  `"reset_text"`).
  """
  def post_preview(assigns) do
    assigns = assign(assigns, :image, assigns.image_url || assigns.preview.image_url)

    ~H"""
    <section id="share-preview" class="space-y-2" aria-label="Preview">
      <.eyebrow>Preview</.eyebrow>
      <div class="rounded-xl border border-ink-panel2 bg-black/20 overflow-hidden">
        <.preview_card
          preview={@preview}
          draft={@draft}
          image={@image}
          video={@video_url}
          identity={@identity}
          more={@more}
          target={@target}
        />
      </div>
      <div class="flex items-start justify-between gap-3 text-xs text-parchment-dim">
        <p>
          <span id="share-preview-count" class="tabular-nums">{count_label(@preview)}</span>
          · you can edit the text. The layout on {network_name(@preview.platform)} may differ.
        </p>
        <button
          :if={@edited}
          id="share-text-reset"
          type="button"
          phx-click="reset_text"
          phx-target={@target}
          class="flex-shrink-0 font-semibold text-paprika-soft hover:text-paprika focus:outline-none focus-visible:underline"
        >
          Reset text
        </button>
      </div>
      <p :if={@credit_note} id="share-credit-note" class="text-xs text-parchment-dim">
        The source credit is required and will be added at the end: “{@credit_note}”
      </p>
    </section>
    """
  end

  attr :preview, PostPreview, required: true
  attr :draft, :string, required: true
  attr :image, :string, default: nil
  attr :video, :string, default: nil
  attr :identity, :string, default: nil
  attr :more, :integer, default: 0
  attr :target, :any, default: nil

  # A pin: tall image, title, description, where the link leads.
  defp preview_card(%{preview: %PostPreview{platform: "pinterest"}} = assigns) do
    ~H"""
    <div class="p-3 space-y-2.5">
      <.preview_image
        url={@image}
        video={@video}
        class="aspect-[2/3] max-w-[10rem] mx-auto rounded-2xl"
      />
      <p
        :if={@preview.title not in [nil, ""]}
        id="share-preview-title"
        class="text-sm font-semibold text-parchment break-words"
      >
        {@preview.title}
      </p>
      <.preview_text draft={@draft} limit={@preview.limit} rows={4} target={@target} />
      <p :if={@preview.link} class="flex items-center gap-1.5 text-xs text-parchment-dim min-w-0">
        <.icon name="hero-arrow-top-right-on-square-mini" class="h-3.5 w-3.5 flex-shrink-0" />
        <span id="share-preview-link" class="truncate">{link_label(@preview.link)}</span>
      </p>
      <p class="text-xs text-parchment-dim min-w-0 truncate">
        <span :if={@identity}>
          Saved to <span id="share-preview-identity" class="text-parchment">{@identity}</span>
        </span>
        <span :if={!@identity} id="share-preview-identity">Choose a board</span>
      </p>
    </div>
    """
  end

  # An Instagram post: account, square image, caption under it.
  defp preview_card(%{preview: %PostPreview{platform: "instagram"}} = assigns) do
    ~H"""
    <.preview_identity identity={@identity} more={@more} placeholder="Your Instagram account" />
    <.preview_image url={@image} video={@video} class="h-56" />
    <div class="p-3">
      <.preview_text draft={@draft} limit={@preview.limit} rows={4} target={@target} />
    </div>
    """
  end

  # A TikTok post: the account, the video, the text under it.
  defp preview_card(%{preview: %PostPreview{platform: "tiktok"}} = assigns) do
    ~H"""
    <.preview_identity identity={@identity} more={@more} placeholder="Your TikTok account" />
    <.preview_image url={@image} video={@video} class="h-56" />
    <div class="p-3">
      <.preview_text draft={@draft} limit={@preview.limit} rows={4} target={@target} />
    </div>
    """
  end

  # A Facebook Page post: Page, text, then the photo.
  defp preview_card(assigns) do
    ~H"""
    <.preview_identity identity={@identity} more={@more} placeholder="Choose a Page" />
    <div class="px-3 pb-3">
      <.preview_text draft={@draft} limit={@preview.limit} rows={6} target={@target} />
    </div>
    <.preview_image url={@image} video={@video} class="max-h-56" />
    """
  end

  attr :identity, :string, default: nil
  attr :more, :integer, default: 0
  attr :placeholder, :string, required: true

  defp preview_identity(assigns) do
    ~H"""
    <div class="flex items-center gap-2.5 p-3 min-w-0">
      <span
        :if={@identity}
        aria-hidden="true"
        class="w-8 h-8 rounded-full bg-ink-panel2 flex-shrink-0 flex items-center justify-center text-xs font-semibold text-parchment-dim"
      >
        {initial(@identity)}
      </span>
      <span class="min-w-0">
        <span
          id="share-preview-identity"
          class={[
            "block text-sm truncate",
            if(@identity, do: "font-semibold text-parchment", else: "text-parchment-dim")
          ]}
        >
          {@identity || @placeholder}
        </span>
        <span :if={@more > 0} id="share-preview-more" class="block text-xs text-parchment-dim">
          and {@more} more, same post
        </span>
      </span>
    </div>
    """
  end

  attr :url, :string, default: nil
  attr :video, :string, default: nil
  attr :class, :string, default: nil

  # A video is shown whole (it is vertical; cropping it to the image box would
  # hide most of the card).
  defp preview_image(%{video: video} = assigns) when is_binary(video) and video != "" do
    ~H"""
    <video
      id="share-preview-video"
      src={@video}
      controls
      muted
      loop
      playsinline
      preload="metadata"
      class="w-full max-h-96 object-contain bg-black"
    ></video>
    """
  end

  defp preview_image(assigns) do
    ~H"""
    <img
      :if={@url not in [nil, ""]}
      id="share-preview-image"
      src={MehungryWeb.ImageUrls.resized(@url, 800)}
      data-source={@url}
      alt=""
      class={["w-full object-cover bg-ink-panel2", @class]}
    />
    <div
      :if={@url in [nil, ""]}
      id="share-preview-no-image"
      class={[
        "w-full min-h-32 bg-ink-panel2 flex items-center justify-center p-4 text-center text-xs text-parchment-dim",
        @class
      ]}
    >
      This recipe has no photo. Add one before posting.
    </div>
    """
  end

  attr :draft, :string, required: true
  attr :limit, :integer, default: nil
  attr :rows, :integer, default: 5
  attr :target, :any, default: nil

  # The post text, editable in place. Emits `"edit_text"` with `%{"text" => …}`
  # as the person types.
  defp preview_text(assigns) do
    ~H"""
    <form id="share-text-form" phx-change="edit_text" phx-submit="edit_text" phx-target={@target}>
      <label for="share-preview-text" class="sr-only">Post text</label>
      <%!-- No template whitespace inside the textarea: it would become part of the text. --%>
      <textarea
        id="share-preview-text"
        name="text"
        rows={@rows}
        maxlength={@limit}
        phx-debounce="200"
        placeholder="Write the post text"
        class="block w-full resize-y rounded-lg border border-ink-panel2 bg-ink-panel2/40 px-2.5 py-2 text-sm leading-relaxed text-parchment placeholder-parchment-dim hover:border-parchment-dim/60 focus:border-paprika focus:outline-none focus:ring-0"
        phx-no-format
      >{@draft}</textarea>
    </form>
    """
  end

  defp count_label(%PostPreview{length: length, limit: nil}), do: "#{delimit(length)} characters"

  defp count_label(%PostPreview{length: length, limit: limit}),
    do: "#{delimit(length)} / #{delimit(limit)} characters"

  defp delimit(number) do
    number
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  defp link_label(link) do
    case URI.parse(link) do
      %URI{host: host, path: path} when is_binary(host) -> host <> (path || "")
      _ -> link
    end
  end

  defp network_name("pinterest"), do: "Pinterest"
  defp network_name("instagram"), do: "Instagram"
  defp network_name("tiktok"), do: "TikTok"
  defp network_name(_platform), do: "Facebook"
end
