defmodule MehungryWeb.CoreComponents do
  @moduledoc """
  Provides core UI components.

  At first glance, this module may seem daunting, but its goal is to provide
  core building blocks for your application, such as modals, tables, and
  forms. The components consist mostly of markup and are well-documented
  with doc strings and declarative assigns. You may customize and style
  them in any way you want, based on your application growth and needs.

  The default components use Tailwind CSS, a utility-first CSS framework.
  See the [Tailwind CSS documentation](https://tailwindcss.com) to learn
  how to customize them or feel free to swap in another framework altogether.

  Icons are provided by [heroicons](https://heroicons.com). See `icon/1` for usage.
  """
  use MehungryWeb, :stateless_component
  alias Phoenix.LiveView.JS
  alias Mehungry.Food
  alias Mehungry.Accounts
  alias Mehungry.Subscriptions
  use Gettext, backend: MehungryWeb.Gettext

  def drop_down(assigns) do
    ~H"""
    <div style="margin-bottom: 0.75rem;" class="mx-8 sm:mx-0">
      <div class="flex gap-2">
        <.link
          patch={"/profile/"<>Integer.to_string(@user.id)}
          style="min-height: 50px; min-width: 50px;"
        >
          <%= if @user.profile_pic do %>
            <img src={@user.profile_pic} , style="width: 50px; height: 50px; border-radius: 50%;" />
          <% else %>
            <.icon name="hero-user-circle" class="h-12 w-12" />
          <% end %>
        </.link>
        <div class="flex flex-col justify-center w-full">
          <div class="text-sm font-bold leading-4">
            <.link patch={"/profile/"<>Integer.to_string(@user.id)}>
              {@user.email}
            </.link>
            <div class="cursor-pointer" phx-click="save_user_follow" phx-value-follow_id={@user.id}>
            </div>
          </div>
          <div class="text-sm leading-4">
            {"#{count_user_created_recipes(@user.id)} posted recipes"}
          </div>
        </div>
      </div>
    </div>
    """
  end

  def count_user_created_recipes(user_id) do
    Food.count_user_created_recipes(user_id)
  end

  def count_user_followers(user_id) do
    Accounts.count_user_followers(user_id)
  end

  def count_user_following(user_id) do
    Accounts.count_user_following(user_id)
  end

  @doc """
  Copy-link share control for a person's profile. For any other public page
  use `share_links/1`.
  """
  def share_button(%{user: _user, socket: _socket} = assigns) do
    ~H"""
    <div
      class="relative w-full h-full"
      id={"share_utils_toggle" <> Integer.to_string(@user.id) }
      phx-click-away={
        Phoenix.LiveView.JS.remove_class("drop_down_visible ",
          to: "#share_items_list" <> Integer.to_string(@user.id)
        )
      }
      phx-click={
        Phoenix.LiveView.JS.toggle_class("drop_down_visible ",
          to: "#share_items_list" <> Integer.to_string(@user.id)
        )
      }
    >
      <.icon name="hero-share" class="stroke-white w-10 h-10" />
      <div
        phx-hook="Copy"
        class="drop_down_home   m-auto pr-4 w-fit"
        data-to={"#control-codes" <> Integer.to_string(@user.id)}
        id={"share_items_list"<> Integer.to_string(@user.id)}
      >
        <input
          type="text"
          class="hidden"
          id={"control-codes"<> Integer.to_string(@user.id)}
          value={MehungryWeb.Endpoint.url() <> ~p"/profile/#{Integer.to_string(@user.id)}"}
        />
        <.icon
          name="hero-link"
          style="width: 40px;"
          class="m-auto h-7 w-9 bg-white  text-white cursor-pointer"
        />
      </div>
    </div>
    """
  end

  @doc """
  Link-share control: share / copy the canonical URL of a public page, plus a
  Facebook share link and (when the page has an image) a Pinterest pin link.

  Sharing is always a link back to the page, so the author's credit travels
  with it. Publishing a copy to one's own social accounts is a separate,
  author-only action (`Mehungry.Social.share_recipe/4`).
  """
  attr(:id, :string, required: true)
  attr(:url, :string, required: true, doc: "absolute canonical URL of the page")
  attr(:title, :string, required: true)
  attr(:image, :string, default: nil)
  attr(:class, :string, default: nil)

  def share_links(assigns) do
    assigns = assign(assigns, :encoded_url, URI.encode_www_form(assigns.url))

    ~H"""
    <div class={["flex flex-wrap items-center gap-2", @class]}>
      <button
        id={@id}
        type="button"
        phx-hook="WebShare"
        data-url={@url}
        data-title={@title}
        data-copy-label={gettext("Copy link")}
        data-copied-label={gettext("Copied!")}
        data-shared-label={gettext("Shared!")}
        class="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-ink-panel2 hover:bg-ink text-parchment text-xs font-semibold transition"
      >
        <.icon name="hero-share" class="w-4 h-4" />
        <span>{gettext("Share link")}</span>
      </button>
      <a
        href={"https://www.facebook.com/sharer/sharer.php?u=" <> @encoded_url}
        target="_blank"
        rel="noopener"
        class="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-ink-panel2 hover:bg-ink text-parchment text-xs font-semibold transition"
      >
        Facebook
      </a>
      <a
        :if={is_binary(@image) and String.starts_with?(@image, "http")}
        href={
          "https://www.pinterest.com/pin/create/button/?url=" <>
            @encoded_url <>
            "&media=" <>
            URI.encode_www_form(@image) <> "&description=" <> URI.encode_www_form(@title)
        }
        target="_blank"
        rel="noopener"
        class="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-ink-panel2 hover:bg-ink text-parchment text-xs font-semibold transition"
      >
        Pinterest
      </a>
    </div>
    """
  end

  @doc """
  Renders a small pill badge for a user's subscription tier ("m3hungry_plus" / "pro").
  Renders nothing for the free tier.
  """
  attr(:tier, :string, required: true)

  def subscription_badge(assigns) do
    ~H"""
    <%= if @tier in ["m3hungry_plus", "pro"] do %>
      <span class={[
        "inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-semibold self-center",
        if(@tier == "pro", do: "bg-paprika text-ink", else: "bg-basil text-ink")
      ]}>
        <.icon name="hero-sparkles" class="w-3 h-3" />
        {tier_label(@tier)}
      </span>
    <% end %>
    """
  end

  defp tier_label("m3hungry_plus"), do: "Plus"
  defp tier_label("pro"), do: "Pro"

  @doc """
  Renders a user details presentation for the moment just in profile maybe needs to be moved in more speicic context.
  """
  def user_details_card(
        %{
          user_follows: _user_follows,
          user: %Mehungry.Accounts.User{} = _user
        } = assigns
      ) do
    ~H"""
    <div style="margin-bottom: 0.75rem; " class="w-full ">
      <div class=" flex justify-center gap-2 xl:gap-28 w-11/12 m-auto sm:w-full m-0 flex-wrap ">
        <.link
          patch={"/profile/"<>Integer.to_string(@user.id)}
          style="min-height: 100px; min-width: 100px;"
        >
          <%= if @user.profile_pic do %>
            <img src={@user.profile_pic} , style="width: 130px; height: 130px; border-radius: 50%;" />
          <% else %>
            <.icon name="hero-user-circle" class="w-full h-full" />
          <% end %>
        </.link>
        <div class="flex flex-col justify-center w-fit h-full">
          <div class="text-sm  font-bold leading-4 flex">
            <.link
              patch={"/profile/"<>Integer.to_string(@user.id)}
              class="flex flex-wrap items-center gap-2"
            >
              <span class="w-full text-center sm:w-fit m-auto text-lg md:text-2xl mr-4 font-display font-medium text-parchment">
                {@user.email}
              </span>
              <.subscription_badge tier={Subscriptions.get_subscription(@user.id).tier} />
            </.link>
            <%= if @current_user == @user do %>
              <div class="py-2 pr-4">
                <.share_button user={@user} socket={@socket}></.share_button>
              </div>
            <% end %>

            <%= if @current_user != @user do %>
              <div class="">
                <%= if @user.id not in @user_follows do %>
                  <div class="m-auto h-full  sm:m-0  mt-4">
                    <button
                      class="primary_button  h-full text-2xl  font-semibold"
                      type="button"
                      id={"toggle_user_follow#{@user.id}"}
                      phx-click="save_user_follow"
                      phx-value-follow_id={@user.id}
                    >
                      Follow
                    </button>
                  </div>
                <% else %>
                  <div class="mt-auto mb-auto self-end w-full h-full">
                    <button
                      class="primary_button_complementary  m-auto h-full"
                      phx-click="save_user_follow"
                      phx-value-follow_id={@user.id}
                    >
                      <span class="text-2xl px-2 font-semibold h-full"> Following </span>
                    </button>
                  </div>
                <% end %>
              </div>
            <% end %>
            <div class="cursor-pointer" phx-click="save_user_follow" phx-value-follow_id={@user.id}>
            </div>
          </div>
          <div class="flex gap-6 mt-2 flex-wrap justify-center sm:justify-start">
            <div class="text-sm leading-4">
              <span class="font-bold text-lg text-basil [font-variant-numeric:tabular-nums]">
                {"#{count_user_created_recipes(@user.id)}"}
              </span>
              <span class="text-lg text-parchment-dim"> Posted recipes </span>
            </div>
            <div class="text-sm leading-4">
              <span class="font-bold text-lg text-basil [font-variant-numeric:tabular-nums]">{"#{count_user_followers(@user.id)}"}</span>
              <span class="text-lg text-parchment-dim"> Followers </span>
            </div>

            <div class="text-sm leading-4">
              <span class="font-bold text-lg text-basil [font-variant-numeric:tabular-nums]">{"#{count_user_following(@user.id)}"}</span>
              <span class="text-lg text-parchment-dim"> Following </span>
            </div>
          </div>

          <div class="mt-2 w-fit m-auto sm:m-0">
            <div class="font-semibold text-center sm:text-left text-parchment">
              {@user_profile.alias}
            </div>
            <div class="text-center sm:text-left text-parchment-dim">{@user_profile.intro}</div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  def user_overview_card(%{user: %Mehungry.Accounts.User{}, user_follows: nil} = assigns) do
    ~H"""
    <div class="mx-8 sm:mx-0">
      <div class="flex gap-2">
        <.link
          patch={"/profile/"<>Integer.to_string(@user.id)}
          style="min-height: 50px; min-width: 50px;"
        >
          <%= if @user.profile_pic do %>
            <img src={@user.profile_pic} , style="width: 50px; height: 50px; border-radius: 50%;" />
          <% else %>
            <.icon name="hero-user-circle" class="h-12 w-12" />
          <% end %>
        </.link>
        <div class="flex flex-col justify-center w-full">
          <div class="text-sm font-bold leading-4">
            <.link patch={"/profile/"<>Integer.to_string(@user.id)}>
              {@user.email}
            </.link>
            <div class="cursor-pointer" phx-click="save_user_follow" phx-value-follow_id={@user.id}>
            </div>
          </div>
          <div class="text-sm leading-4">
            {"#{count_user_created_recipes(@user.id)} posted recipes"}
          </div>
          <div class="text-sm leading-4">
            {"#{count_user_created_recipes(@user.id)} posted recipesfasdafsdafsafsd"}
          </div>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Renders a user overview card to be used to present the user on their activities such as a recipe post or a comment.
  """
  def user_overview_card(
        %{
          user_follows: _user_follows,
          user: %Mehungry.Accounts.User{} = _user
        } = assigns
      ) do
    post = Map.get(assigns, :post, nil)
    current_user = Map.get(assigns, :current_user, nil)
    assigns = Map.put(assigns, :post, post)
    assigns = Map.put(assigns, :current_user, current_user)

    ~H"""
    <div class="flex items-center justify-between p-4">
      <div class="flex items-center gap-3">
        <!-- Avatar -->
        <a href={"/profile/"<>Integer.to_string(@user.id)} class="flex-shrink-0">
          <%= if @user.profile_pic do %>
            <img src={@user.profile_pic} alt={@user.name} class="w-11 h-11 rounded-full object-cover" />
          <% else %>
            <div class="w-11 h-11 rounded-full bg-primary-500/20 flex items-center justify-center">
              <span class="text-primary-500 font-semibold text-lg">
                {String.at(@user.email, 0) |> String.upcase()}
              </span>
            </div>
          <% end %>
        </a>
        <div>
          <div class="flex items-center gap-2">
            <a
              href={"/profile/#{@user.id}"}
              class="text-parchment font-semibold hover:text-primary-500 transition"
            >
              {@user.name}
            </a>
            <span class="text-parchment-dim text-xs">• {get_post_age(@post)}</span>
          </div>
          <p class="text-parchment-dim text-xs">{count_user_created_recipes(@user.id)} recipes</p>
        </div>
        <%= if is_nil(@current_user) or @current_user.id != @user.id do %>
          <%= if @user.id in @user_follows do %>
            <button
              phx-click="save_user_follow"
              phx-value-follow_id={@user.id}
              class={[
                "px-2 py-1.5 rounded-full text-sm font-medium transition",
                "bg-ink-panel2 text-parchment hover:bg-hover"
              ]}
            >
              Following
            </button>
          <% else %>
            <button
              phx-click="save_user_follow"
              phx-value-follow_id={@user.id}
              class={[
                "px-4 py-1.5 rounded-full text-sm font-medium transition",
                "bg-primary-500 text-white hover:bg-primary-600"
              ]}
            >
              Follow
            </button>
          <% end %>
        <% end %>
      </div>
    </div>
    """
  end

  def get_post_age(%Mehungry.Posts.Post{} = post) do
    diff = NaiveDateTime.diff(NaiveDateTime.local_now(), post.updated_at, :second)
    get_diff(diff)
  end

  defp get_diff(diff) do
    if diff < 60 do
      Integer.to_string(round(diff)) <> "s"
    else
      get_diff(diff / 60, "min")
    end
  end

  defp get_diff(diff, "min") do
    if diff < 60 do
      Integer.to_string(round(diff)) <> "m"
    else
      get_diff(diff / 60, "hour")
    end
  end

  defp get_diff(diff, "hour") do
    if diff < 24 do
      Integer.to_string(round(diff)) <> "h"
    else
      get_diff(diff / 24, "day")
    end
  end

  defp get_diff(diff, "day") do
    if diff < 7 do
      Integer.to_string(round(diff)) <> "d"
    else
      get_diff(diff / 7, "week")
    end
  end

  defp get_diff(diff, "week") do
    if diff < 4 do
      Integer.to_string(round(diff)) <> "w"
    else
      get_diff(diff / 4, "month")
    end
  end

  defp get_diff(diff, "month") do
    Integer.to_string(round(diff)) <> "m"
  end

  @doc """
  Recipe Hedder
  """
  def recipe_header_card(
        %{
          user_follows: _user_follows,
          user: %Mehungry.Accounts.User{} = _user
        } = assigns
      ) do
    ~H"""
    <div class="footer_user_overview w-fit absolute top-10 right-0 left-0 m-auto rounded-full z-10">
      <div class=" flex gap-2 w-fit m-auto sm:w-full m-0 ">
        <div class="flex flex-col justify-center w-full">
          <div class="text-sm font-semibold leading-4 text-parchment">
            <div class="text-center text-2xl px-6 max-h-16 overflow-hidden">
              {@post.reference.title}
            </div>
            <div class="text-center text-base px-6 pb-2">{@post.reference.description}</div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  def follow_button(%{user_follows: nil} = assigns) do
    ~H"""
    <div class="self-end m-auto">
      <a
        href={~p"/users/log_in"}
        class="primary_button px-2 py-1  sm:px-4 sm:py-3 m-auto sm:font-semibold h-full w-full"
        phx-click="save_user_follow"
        phx-value-follow_id={@user.id}
      >
        Follow
      </a>
    </div>
    """
  end

  def follow_button(assigns) do
    ~H"""
    <%= if @user.id in @user_follows do %>
      <div class="my-auto self-end w-fit relative mx-2">
        <button
          class="primary_button_complementary px-2 py-1  sm:px-4 sm:py-3 m-auto sm:font-bold h-full w-full"
          phx-click="save_user_follow"
          phx-value-follow_id={@user.id}
        >
          Following
        </button>
      </div>
    <% else %>
      <div class="self-end m-auto">
        <button
          class="primary_button px-2 py-1  sm:px-4 sm:py-3 m-auto sm:font-semibold h-full w-full"
          phx-click="save_user_follow"
          phx-value-follow_id={@user.id}
        >
          Follow
        </button>
      </div>
    <% end %>
    """
  end

  def dialog_button(assigns) do
    ~H"""
    <div
      id={@id}
      phx-mounted={@show && show_modal(@id)}
      phx-remove={hide_modal(@id)}
      data-cancel={JS.exec(@on_cancel, "phx-remove")}
      class="relative z-50 hidden"
    >
      <div
        id={"#{@id}-bg"}
        class="bg-ink/80 fixed inset-0 transition-opacity"
        aria-hidden="true"
      />
      <div
        class="fixed inset-0 overflow-y-auto"
        aria-labelledby={"#{@id}-title"}
        aria-describedby={"#{@id}-description"}
        role="dialog"
        aria-modal="true"
        tabindex="0"
      >
        <div class="flex min-h-full items-center justify-center p-4 sm:p-6">
          <div class="w-full max-w-3xl">
            <.focus_wrap
              id={"#{@id}-container"}
              phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
              phx-key="escape"
              phx-click-away={JS.exec("data-cancel", to: "##{@id}")}
              class="relative hidden rounded-2xl bg-ink-panel p-6 shadow-2xl shadow-black/50 ring-1 ring-ink-panel2 transition"
            >
              <div class="absolute top-4 right-4">
                <button
                  phx-click={JS.exec("data-cancel", to: "##{@id}")}
                  type="button"
                  class="rounded-lg p-1.5 text-parchment-dim hover:text-parchment hover:bg-ink-panel2 transition-colors"
                  aria-label={gettext("close")}
                >
                  <.icon name="hero-x-mark-solid" class="h-5 w-5" />
                </button>
              </div>
              <div id={"#{@id}-content"} class="text-parchment">
                {render_slot(@inner_block)}
              </div>
            </.focus_wrap>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # Modal (worklist 3-B): sized to its content — `size` :sm | :md (default) |
  # :lg — and a full-screen sheet on phones. Pass `title` to render the heading
  # that `aria-labelledby` points at; without it the caller's own heading must
  # carry id="<modal id>-title".
  def modal(assigns) do
    assigns =
      assigns
      |> assign_new(:size, fn -> :md end)
      |> assign_new(:title, fn -> nil end)
      |> assign_new(:show, fn -> false end)
      |> assign_new(:on_cancel, fn -> %JS{} end)

    ~H"""
    <div
      id={@id}
      phx-mounted={@show && show_modal(@id)}
      phx-remove={hide_modal(@id)}
      data-cancel={JS.exec(@on_cancel, "phx-remove")}
      class="relative z-50 hidden"
    >
      <div
        id={"#{@id}-bg"}
        class="bg-ink/80 fixed inset-0 transition-opacity"
        aria-hidden="true"
      />
      <div
        class="fixed inset-0 overflow-y-auto"
        aria-labelledby={"#{@id}-title"}
        aria-describedby={"#{@id}-description"}
        role="dialog"
        aria-modal="true"
        tabindex="0"
      >
        <div class="flex min-h-full items-stretch sm:items-center justify-center">
          <div class={["w-full sm:p-6 lg:py-8", modal_width(@size)]}>
            <.focus_wrap
              id={"#{@id}-container"}
              phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
              phx-key="escape"
              phx-click-away={JS.exec("data-cancel", to: "##{@id}")}
              class="relative hidden min-h-screen sm:min-h-0 sm:rounded-2xl bg-ink-panel p-5 sm:p-6 shadow-2xl shadow-black/50 ring-1 ring-ink-panel2 transition"
            >
              <h2
                :if={@title}
                id={"#{@id}-title"}
                class="pr-10 mb-4 text-lg font-semibold text-parchment"
              >
                {@title}
              </h2>
              <div class="absolute top-4 right-4">
                <button
                  phx-click={JS.exec("data-cancel", to: "##{@id}")}
                  type="button"
                  class="rounded-lg p-1.5 text-parchment-dim hover:text-parchment hover:bg-ink-panel2 transition-colors"
                  aria-label={gettext("close")}
                >
                  <.icon name="hero-x-mark-solid" class="h-5 w-5" />
                </button>
              </div>
              <div id={"#{@id}-content"} class="text-parchment">
                {render_slot(@inner_block)}
              </div>
            </.focus_wrap>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp modal_width(:sm), do: "sm:max-w-md"
  defp modal_width(:lg), do: "sm:max-w-5xl"
  # :md keeps the old width so existing modals (consumer ones too) don't shrink.
  defp modal_width(_), do: "sm:max-w-3xl"

  @doc """
  Renders flash notices.

  ## Examples

      <.flash kind={:info} flash={@flash} />
      <.flash kind={:info} phx-mounted={show("#flash")}>Welcome Back!</.flash>
  """
  attr(:id, :string, doc: "the optional id of flash container")
  attr(:flash, :map, default: %{}, doc: "the map of flash messages to display")
  attr(:title, :string, default: nil)
  attr(:kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup")
  attr(:rest, :global, doc: "the arbitrary HTML attributes to add to the flash container")

  slot(:inner_block, doc: "the optional inner block that renders the flash message")

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <div
      :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)}
      id={@id}
      phx-click={JS.push("lv:clear-flash", value: %{key: @kind}) |> hide("##{@id}")}
      role="alert"
      class={[
        "fixed top-2 right-2 mr-2 w-80 sm:w-96 z-50 rounded-lg p-3 ring-1",
        @kind == :info && "bg-emerald-50 text-emerald-800 ring-emerald-500 fill-cyan-900",
        @kind == :error && "bg-rose-50 text-rose-900 shadow-md ring-rose-500 fill-rose-900"
      ]}
      {@rest}
    >
      <p :if={@title} class="flex items-center gap-1.5 text-sm font-semibold leading-6">
        <.icon :if={@kind == :info} name="hero-information-circle-mini" class="h-4 w-4" />
        <.icon :if={@kind == :error} name="hero-exclamation-circle-mini" class="h-4 w-4" />
        {@title}
      </p>
      <p class="mt-2 text-sm leading-5">{msg}</p>
      <button type="button" class="group absolute top-1 right-1 p-2" aria-label={gettext("close")}>
        <.icon name="hero-x-mark-solid" class="h-5 w-5 opacity-40 group-hover:opacity-70" />
      </button>
    </div>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr(:flash, :map, required: true, doc: "the map of flash messages")
  attr(:id, :string, default: "flash-group", doc: "the optional id of flash container")

  def flash_group(assigns) do
    ~H"""
    <div id={@id}>
      <.flash kind={:info} title="Success!" flash={@flash} />
      <.flash kind={:error} title="Error!" flash={@flash} />
      <.flash
        id="client-error"
        kind={:error}
        title="We can't find the internet"
        phx-disconnected={show(".phx-client-error #client-error")}
        phx-connected={hide("#client-error")}
        hidden
      >
        Attempting to reconnect <.icon name="hero-arrow-path" class="ml-1 h-3 w-3 animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title="Something went wrong!"
        phx-disconnected={show(".phx-server-error #server-error")}
        phx-connected={hide("#server-error")}
        hidden
      >
        Hang in there while we get back on track
        <.icon name="hero-arrow-path" class="ml-1 h-3 w-3 animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Renders a simple form.

  ## Examples

      <.simple_form for={@form} phx-change="validate" phx-submit="save">
        <.input field={@form[:email]} label="Email"/>
        <.input field={@form[:username]} label="Username" />
        <:actions>
          <.button>Save</.button>
        </:actions>
      </.simple_form>
  """
  attr(:for, :any, required: true, doc: "the datastructure for the form")
  attr(:as, :any, default: nil, doc: "the server side parameter to collect all input under")

  attr(:rest, :global,
    include: ~w(autocomplete name rel action enctype method novalidate target multipart),
    doc: "the arbitrary HTML attributes to apply to the form tag"
  )

  slot(:inner_block, required: true)
  slot(:actions, doc: "the slot for form actions, such as a submit button")

  def simple_form(assigns) do
    ~H"""
    <.form :let={f} for={@for} as={@as} {@rest}>
      {render_slot(@inner_block, f)}
      <div :for={action <- @actions} class="mt-6 flex items-center justify-between gap-6">
        {render_slot(action, f)}
      </div>
    </.form>
    """
  end

  @doc """
  Renders a button.

  ## Examples

      <.button>Send!</.button>
      <.button phx-click="go" class="ml-2">Send!</.button>
  """
  attr(:type, :string, default: nil)
  attr(:class, :string, default: nil)
  attr(:rest, :global, include: ~w(disabled form name value myself))
  slot(:inner_block, required: true)

  def button(%{type: "primary"} = assigns) do
    ~H"""
    <button
      type={@type}
      style="margin-inline: auto; position: absolute; bottom: 1.2rem; right: 1.2rem;"
      class={[
        "primary_button",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  def button(assigns) do
    ~H"""
    <button
      type={@type}
      class={[
        "absolute right-5 button_outline_primary modal-submit-button",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  @doc """
  A design-system action control for the warm `ink`/`paprika`/`basil` surfaces
  (nutritionist panel, profile, and the rest of the customer app).

  Encodes the two rules from `docs/implementation/infrastructure/design_system.md`: exactly one
  `:primary` (solid paprika) action per screen; everything else is a quiet
  `:secondary` (outline), `:ghost` (text), or `:danger` (muted red) control.
  `basil` is reserved for data and is deliberately never a button color here.

  Renders an `<a>` (via `<.link>`) when given `navigate`/`patch`/`href`, else a
  `<button>` — so the same call site works for navigation and for `phx-click`.

      <.action navigate={~p"/nutritionist/clients"}>My clients</.action>
      <.action variant={:secondary} patch={~p"/nutritionist/clients/import"}>Import CSV</.action>
      <.action variant={:danger} phx-click="delete" data-confirm="Delete this?">Delete</.action>
  """
  attr(:variant, :atom, default: :primary, values: [:primary, :secondary, :ghost, :danger])
  attr(:size, :atom, default: :md, values: [:sm, :md])
  attr(:navigate, :string, default: nil)
  attr(:patch, :string, default: nil)
  attr(:href, :string, default: nil)
  attr(:class, :string, default: nil)
  attr(:rest, :global, include: ~w(type disabled name value form onclick))
  slot(:inner_block, required: true)

  def action(assigns) do
    assigns =
      assign(assigns, :computed_class, [
        action_base(),
        action_size(assigns.size),
        action_variant(assigns.variant),
        assigns.class
      ])

    ~H"""
    <.link
      :if={@navigate || @patch || @href}
      navigate={@navigate}
      patch={@patch}
      href={@href}
      class={@computed_class}
      {@rest}
    >
      {render_slot(@inner_block)}
    </.link>
    <button
      :if={is_nil(@navigate) and is_nil(@patch) and is_nil(@href)}
      class={@computed_class}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  defp action_base do
    "inline-flex items-center justify-center gap-1.5 rounded-lg font-medium " <>
      "transition-colors disabled:opacity-50 disabled:pointer-events-none " <>
      "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-focus " <>
      "focus-visible:ring-offset-2 focus-visible:ring-offset-ink"
  end

  defp action_size(:sm), do: "text-xs px-3 py-1.5"
  defp action_size(_), do: "text-sm px-4 py-2"

  defp action_variant(:primary), do: "bg-paprika text-ink hover:bg-paprika-soft"

  # The border must read as a control in the light theme too: ink-panel2 and
  # line are ~1.3:1 on white (7-E, WCAG 1.4.11 wants 3:1).
  defp action_variant(:secondary),
    do: "border border-parchment-dim/70 text-parchment hover:border-paprika-soft bg-transparent"

  defp action_variant(:ghost), do: "text-parchment-dim hover:text-parchment bg-transparent"
  # Destructive actions are red by default (worklist 3-B), not grey-until-hover.
  defp action_variant(:danger),
    do: "border border-status-crit/40 text-status-crit hover:bg-status-crit/10 bg-transparent"

  @doc """
  A page/section header: a `font-display` title (optional subtitle) on the left,
  and an optional right-aligned actions slot. Keeps every panel screen's heading
  and its one primary action laid out the same way.

      <.page_header title="My Clients">
        <:actions>
          <.action variant={:secondary} patch={~p"/nutritionist/clients/import"}>Import CSV</.action>
          <.action navigate={~p"/nutritionist/invitations"}>Invite client</.action>
        </:actions>
      </.page_header>
  """
  attr(:title, :string, required: true)
  attr(:subtitle, :string, default: nil)
  attr(:class, :string, default: nil)

  attr(:breadcrumbs, :list,
    default: [],
    doc: "`{label, path}` trail above the title, ending with this page (worklist 7-G)"
  )

  attr(:id, :string, default: nil)
  slot(:actions)

  def page_header(assigns) do
    ~H"""
    <%!-- The actions wrap under the title on a narrow screen instead of running
         off its edge. --%>
    <div
      id={@id}
      class={["flex flex-wrap items-start justify-between gap-x-4 gap-y-3 mb-6", @class]}
    >
      <div class="min-w-0">
        <MehungryWeb.NutritionistNav.breadcrumbs
          :if={@breadcrumbs != []}
          class="mb-1"
          items={@breadcrumbs}
        />
        <h1 class="text-2xl font-display font-bold text-parchment">{@title}</h1>
        <p :if={@subtitle} class="text-parchment-dim text-sm mt-1">{@subtitle}</p>
      </div>
      <div :if={@actions != []} class="flex flex-wrap items-center gap-2">
        {render_slot(@actions)}
      </div>
    </div>
    """
  end

  @doc """
  A panel surface card — the standard bordered container for grouping related
  content on the dark tokens (`bg-ink-panel border border-ink-panel2`).

      <.panel_card>…</.panel_card>
      <.panel_card class="mb-6">…</.panel_card>
  """
  attr(:class, :string, default: nil)
  attr(:rest, :global)
  slot(:inner_block, required: true)

  def panel_card(assigns) do
    ~H"""
    <div class={["bg-ink-panel border border-ink-panel2 rounded-2xl p-5", @class]} {@rest}>
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  Renders an input with label and error messages.

  A `Phoenix.HTML.FormField` may be passed as argument,
  which is used to retrieve the input name, id, and values.
  Otherwise all attributes may be passed explicitly.

  ## Types

  This function accepts all HTML input types, considering that:

    * You may also set `type="select"` to render a `<select>` tag

    * `type="checkbox"` is used exclusively to render boolean values

    * For live file uploads, see `Phoenix.Component.live_file_input/1`

  See https://developer.mozilla.org/en-US/docs/Web/HTML/Element/input
  for more information.

  ## Examples

      <.input field={@form[:email]} type="email" />
      <.input name="my-input" errors={["oh no!"]} />
  """
  attr(:id, :any, default: nil)
  attr(:name, :any)
  attr(:label, :string, default: nil)
  attr(:value, :any)

  attr(:subscript, :string, default: nil)

  attr(:type, :string,
    default: "text",
    values:
      ~w(readonly checkbox color date datetime-local email file hidden month number password select_component
               range radio search select tel text textarea time url week full-text comment checkbox_covered number_subscript)
  )

  attr(:field, Phoenix.HTML.FormField,
    doc: "a form field struct retrieved from the form, for example: @form[:email]"
  )

  attr(:errors, :list, default: [])

  attr(:index, :integer,
    required: false,
    doc: "The index in case the input exists within form_for kind of setup"
  )

  attr(:checked, :boolean, doc: "the checked flag for checkbox inputs")
  attr(:prompt, :string, default: nil, doc: "the prompt for select inputs")
  attr(:options, :list, doc: "the options to pass to Phoenix.HTML.Form.options_for_select/2")
  attr(:multiple, :boolean, default: false, doc: "the multiple flag for select inputs")

  attr(:rest, :global,
    include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step myself)
  )

  slot(:inner_block)

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    # Errors only once the person has used the field (LiveView 1.x — the old
    # phx-feedback-for / phx-no-feedback classes no longer do anything).
    |> assign(:errors, field_errors(field))
    |> assign_new(:name, fn -> if assigns.multiple, do: field.name <> "[]", else: field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  # All type readonly are handled here...
  def input(%{type: "readonly"} = assigns) do
    ~H"""
    <div phx-feedback-for={@name} class="input-form w-full h-full">
      <input
        type="text"
        name={@name}
        id={@id}
        readonly
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class={
          [Map.get(assigns.rest, :class, "")] ++
            [
              " w-full sm:w-fit text-2xl text-center w-fit m-auto uppercase	font-medium	mb-4 rounded-lg border-greyfriend2 border-2 border-transparent ring-complementaryl ring-2	h-full",
              @errors == [] && "",
              @errors != [] && " ring-rose-500  focus:ring-rose-500 border-rose-500"
            ]
        }
        {@rest}
      />
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "checkbox"} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn ->
        Phoenix.HTML.Form.normalize_value("checkbox", assigns[:value])
      end)

    ~H"""
    <div phx-feedback-for={@name}>
      <label class="flex items-center gap-4 text-md font-medium leading-6 text-parchment">
        <input type="hidden" name={@name} value="false" />
        <input
          type="checkbox"
          id={@id}
          name={@name}
          value="true"
          checked={@checked}
          class="rounded border-complementaryl text-complementary focus:ring-0 font-medium"
          {@rest}
        />
        {@label}
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "checkbox_covered"} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn ->
        Phoenix.HTML.Form.normalize_value("checkbox", assigns[:value])
      end)

    ~H"""
    <div phx-feedback-for={@name} style="height: 100%; margin: auto" class="">
      <label
        id={"button_remove_ingredient"<> Integer.to_string(@index)}
        class="w-full relative "
        style="background-image: url('/images/remove.svg'); height: 10px; background-position: center; background-repeat: no-repeat; background-size: 25px 40%; height: 60px; display: block; margin: auto;"
      >
        <input type="hidden" name={@name} value="false" />
        <input
          type="checkbox"
          id={@id}
          name={@name}
          value="true"
          checked={@checked}
          class="rounded border-complementaryl text-complementary focus:ring-0 font-medium w-full h-full  invisible "
          {@rest}
        />
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "hidden"} = assigns) do
    ~H"""
    <input
      type={@type}
      name={@name}
      style="display: none;"
      id={@id}
      value={Phoenix.HTML.Form.normalize_value(@type, @value)}
    />
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <div phx-feedback-for={@name} class="input-form">
      <textarea
        id={@id}
        name={@name}
        class={
          [Map.get(assigns.rest, :class, "")] ++
            [
              "w-full px-3 py-2 bg-ink border border-line rounded-lg text-parchment text-sm focus:outline-none focus:border-primary-500"
            ]
        }
        {@rest}
      ><%= Phoenix.HTML.Form.normalize_value("textarea", @value) %></textarea>
      <.label for={@id}>{@label}</.label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "full-text"} = assigns) do
    ~H"""
    <div phx-feedback-for={@name} class="input-form">
      <input
        type={@type}
        name={@name}
        id={@id}
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class={
          [Map.get(assigns.rest, :class, "")] ++
            [
              "input_full",
              "phx-no-feedback:focus:border-zinc-400",
              @errors == [] && "border-zinc-300 focus:border-zinc-400",
              @errors != [] && "border-rose-400 focus:border-rose-400"
            ]
        }
        {@rest}
      />
      <.label for={@id} class="placeholder">{@label}</.label>

      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "flatpicker"} = assigns) do
    ~H"""
    <div
      phx-feedback-for={@name}
      class="input-form flatpickr"
      phx-hook="DatePicker"
      id={(@id || @name) <> "as"}
      style=""
    >
      <input
        type="hidden"
        name={@name}
        id={@id}
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class={[
          "input_full",
          "phx-no-feedback:border-zinc-300 phx-no-feedback:focus:border-zinc-400",
          @errors == [] && "border-zinc-300 focus:border-zinc-400",
          @errors != [] && "border-rose-400 focus:border-rose-400"
        ]}
        {@rest}
      />

      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  # Input type for select component
  def input(%{type: "select_component"} = assigns) do
    ~H"""
    <div phx-feedback-for={@name} class=" input-form  relative h-full">
      <svg
        phx-click="toggle-listing"
        phx-target={assigns.rest.myself}
        width="24"
        height="24"
        stroke-width="0"
        fill="#ccc"
        class="absolute right-2 top-1/2 -translate-y-1/2 cursor-pointer focus:outline-none"
        tabindex="-1"
      >
        <path d="M12 17.414 3.293 8.707l1.414-1.414L12 14.586l7.293-7.293 1.414 1.414L12 17.414z" />
      </svg>

      <input
        type={@type}
        name={@name}
        id={@id}
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class={
          [Map.get(assigns.rest, :class, "")] ++
            [
              "h-full rounded-lg border-greyfriend2 border-2 focus:border-transparent focus:ring-complementarym focus:ring-2	",
              "phx-no-feedback:transparent phx-no-feedback:focus:border-complementarym",
              @errors == [] && "",
              @errors != [] && " ring-rose-400  focus:ring-rose-400"
            ]
        }
        {@rest}
      />
      <.label for={@id} class="placeholder">{@label}</.label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "number_subscript"} = assigns) do
    ~H"""
    <div phx-feedback-for={@name} class="input-form w-full h-full">
      <input
        type={@type}
        name={@name}
        id={@id}
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class={
          [Map.get(assigns.rest, :class, "")] ++
            [
              "w-full px-4 py-2 bg-ink border border-line rounded-lg text-parchment focus:outline-none  ",
              "phx-no-feedback:transparent phx-no-feedback:focus:border-complementarym text-sm sm:text-base p-1 sm:p-4",
              @errors == [] && "",
              @errors != [] && " ring-rose-400  focus:ring-rose-400 bg-rose-300"
            ]
        }
        {@rest}
      />
      <%= if @label do %>
        <%= if(@errors == []) do %>
          <.label for={@id} class="text-primary-500">{@label}</.label>
        <% else %>
          <.label for={@id} class="text-rose-400">{@label}</.label>
        <% end %>
      <% end %>
    </div>
    """
  end

  # Comment Input
  def input(%{type: "comment"} = assigns) do
    ~H"""
    <div phx-feedback-for={@name} class="input-form w-full h-full">
      <input
        type={@type}
        name={@name}
        id={@id}
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        style="height: 40px; padding-right: 44px; padding-left: 12px; overflow: hidden"
        class={
          [Map.get(assigns.rest, :class, "")] ++
            [
              "rounded-full border-greyfriend2 border-2 relative text-sm leading-4	"
            ]
        }
        {@rest}
      />
      <.label for={@id} class="placeholder">{@label}</.label>
    </div>
    """
  end

  def input(%{type: "select_plain"} = assigns) do
    ~H"""
    <div phx-feedback-for={@name}>
      <input
        id={@id}
        name={@name}
        class="hidden rounded-lg border-greyfriend2 border-2 focus:border-transparent focus:ring-complementarym focus:ring-2	h-full w-full  text-greyfriend3 font-semibold"
        ,
      />
    </div>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <div phx-feedback-for={@name}>
      <.label for={@id}>{@label}</.label>
      <select
        id={@id}
        name={@name}
        class="w-full px-3 py-2 bg-ink border border-line rounded-lg text-parchment text-sm focus:outline-none focus:border-primary-500"
        ,
        multiple={@multiple}
        {@rest}
      >
        <option :if={@prompt} value="">{@prompt}</option>
        {Phoenix.HTML.Form.options_for_select(@options, @value)}
      </select>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  # All other inputs text, datetime-local, url, password, etc. are handled here...
  def input(%{type: "noautocomplete"} = assigns) do
    ~H"""
    <div phx-feedback-for={@name} class="input-form w-full h-full">
      <input
        type={@type}
        name={@name}
        id={@id}
        autocomplete="off"
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class={
          [Map.get(assigns.rest, :class, "")] ++
            [
              "rounded-lg border-greyfriend2 border-2 focus:border-transparent focus:ring-complementarym focus:ring-2	h-full",
              "phx-no-feedback:transparent phx-no-feedback:focus:border-primary-500",
              @errors == [] && "",
              @errors != [] && " ring-rose-400  focus:ring-rose-400"
            ]
        }
        {@rest}
      />
      <.label :if={@label} for={@id} class="placeholder px-4">{@label}</.label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  # All other inputs text, datetime-local, url, password, etc. are handled here...
  def input(assigns) do
    ~H"""
    <div phx-feedback-for={@name} class="input-form w-full ">
      <input
        type={@type}
        name={@name}
        id={@id}
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class={
          [Map.get(assigns.rest, :class, "")] ++
            [
              "w-full px-4 py-2 bg-ink border border-line rounded-lg text-parchment focus:outline-none ",
              "phx-no-feedback:transparent phx-no-feedback:focus:border-primary-500",
              @errors == [] && "",
              @errors != [] && " ring-rose-400  focus:ring-rose-400"
            ]
        }
        {@rest}
      />
      <.label :if={@label} for={@id} class="block text-md font-lg text-slate-100 mb-2 ">
        {@label}
      </.label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  defp field_errors(field) do
    if Phoenix.Component.used_input?(field),
      do: Enum.map(field.errors, &translate_error(&1)),
      else: []
  end

  @doc """
  The confirm dialog for destructive actions (worklist 3-B). Render it once in
  a layout; every `data-confirm` control on the page then asks here instead of
  the browser's `confirm()` (`assets/js/confirm_dialog.js`). The red button is
  named after the control that was clicked.
  """
  def confirm_dialog(assigns) do
    ~H"""
    <dialog
      id="confirm-dialog"
      phx-update="ignore"
      aria-labelledby="confirm-dialog-title"
      class="w-[calc(100%-2rem)] max-w-md rounded-xl border border-line bg-ink-panel p-0 text-parchment shadow-2xl backdrop:bg-black/50"
    >
      <div class="p-5">
        <h2 id="confirm-dialog-title" class="text-base font-semibold">
          {gettext("Are you sure?")}
        </h2>
        <p data-confirm-message class="mt-2 text-sm text-parchment-dim"></p>
        <div class="mt-5 flex justify-end gap-2">
          <button
            type="button"
            data-confirm-cancel
            class="rounded-lg border border-line px-4 py-2 text-sm font-medium text-parchment hover:bg-ink-panel2"
          >
            <%!-- Not "Cancel": beside "Cancel appointment" it read as two cancels (7-F). --%>
            {gettext("Go back")}
          </button>
          <button
            type="button"
            data-confirm-ok
            data-default-label={gettext("Confirm")}
            class="rounded-lg bg-status-crit px-4 py-2 text-sm font-semibold text-white hover:bg-status-crit/90"
          >
            {gettext("Confirm")}
          </button>
        </div>
      </div>
    </dialog>
    """
  end

  @doc """
  A form field: label, the control, an optional hint and errors (worklist 3-B).
  Without `for`, the label wraps the control so they stay associated.

      <.field label={gettext("Price")} hint={gettext("In euros")}>
        <input type="number" name="price" />
      </.field>
  """
  attr(:label, :string, required: true)
  attr(:for, :string, default: nil)
  attr(:hint, :string, default: nil)
  attr(:errors, :list, default: [])
  attr(:class, :string, default: nil)
  slot(:inner_block, required: true)

  def field(%{for: nil} = assigns) do
    ~H"""
    <div class={@class}>
      <label class="block">
        <span class="block text-sm font-medium text-parchment mb-1">{@label}</span>
        {render_slot(@inner_block)}
      </label>
      <.field_notes hint={@hint} errors={@errors} />
    </div>
    """
  end

  def field(assigns) do
    ~H"""
    <div class={@class}>
      <label for={@for} class="block text-sm font-medium text-parchment mb-1">{@label}</label>
      {render_slot(@inner_block)}
      <.field_notes hint={@hint} errors={@errors} />
    </div>
    """
  end

  attr(:hint, :string, default: nil)
  attr(:errors, :list, default: [])

  defp field_notes(assigns) do
    ~H"""
    <p :if={@hint} class="mt-1 text-xs text-parchment-dim">{@hint}</p>
    <p :for={msg <- @errors} class="mt-1 flex items-center gap-1 text-xs text-status-crit">
      <.icon name="hero-exclamation-circle" class="w-3.5 h-3.5 flex-none" /> {msg}
    </p>
    """
  end

  @doc """
  Renders a label.
  """
  attr(:for, :string, default: nil)
  attr(:class, :string, default: "")
  slot(:inner_block, required: true)

  def label(assigns) do
    ~H"""
    <label for={@for} class="placeholder">
      {render_slot(@inner_block)}
    </label>
    """
  end

  @doc """
  Generates a generic error message.
  """
  slot(:inner_block, required: true)

  def error(assigns) do
    ~H"""
    <div class="input-error text-right text-xs font-small leading-6 text-rose-600 phx-no-feedback:hidden ">
      {render_slot(@inner_block)}
    </div>
    """
  end

  def my_error(assigns) do
    ~H"""
    <div class="" style="position: absolute; top: 0; left: 0; z-index: 600">
      <.icon name="hero-exclamation-circle-mini" class="mt-0.5 h-5 w-5 flex-none" />
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  Renders a header with title.
  """
  attr(:class, :string, default: nil)

  slot(:inner_block, required: true)
  slot(:subtitle)
  slot(:actions)

  def header(assigns) do
    ~H"""
    <header
      style="font-size: 2rem;"
      class={[@actions != [] && "flex items-center justify-between gap-6", @class]}
    >
      <div>
        <h1
          class="text-lg font-semibold leading-8 text-parchment"
          style="margin-inline: auto; text-align: center; font-size: 1.6rem;"
        >
          {render_slot(@inner_block)}
        </h1>
        <p :if={@subtitle != []} class="subtitle">
          {render_slot(@subtitle)}
        </p>
      </div>
      <div class="flex-none">{render_slot(@actions)}</div>
    </header>
    """
  end

  # ── Workspace building blocks (worklist 3-B) ─────────────────────────────────

  @doc """
  A person's initial in a circle — the name's first letter, else the email's,
  never "?" for a person who has an email. Decorative (`aria-hidden`): the name
  is always written next to it.
  """
  attr(:name, :string, default: nil)
  attr(:email, :string, default: nil)
  attr(:size, :atom, default: :md, values: [:sm, :md, :lg])
  attr(:class, :string, default: nil)

  def avatar(assigns) do
    assigns = assign(assigns, :initial, initial(assigns.name, assigns.email))

    ~H"""
    <span
      aria-hidden="true"
      class={[
        "inline-flex shrink-0 items-center justify-center rounded-full bg-basil font-bold uppercase text-ink",
        avatar_size(@size),
        @class
      ]}
    >
      {@initial}
    </span>
    """
  end

  @doc false
  def initial(name, email) do
    [name, email]
    |> Enum.find_value("?", fn
      v when is_binary(v) -> v |> String.trim() |> String.first()
      _ -> nil
    end)
  end

  defp avatar_size(:sm), do: "h-9 w-9 text-sm"
  defp avatar_size(:lg), do: "h-16 w-16 text-2xl"
  defp avatar_size(_), do: "h-12 w-12 text-base"

  @doc """
  A status shown by icon and word, never colour alone. `tone` is one of
  :ok, :warn, :crit, :info or :neutral.

      <.status_badge tone={:ok} icon="hero-check-circle">Accepted</.status_badge>
  """
  attr(:tone, :atom, default: :neutral, values: [:ok, :warn, :crit, :info, :neutral])
  attr(:icon, :string, default: nil)
  attr(:class, :string, default: nil)
  slot(:inner_block, required: true)

  def status_badge(assigns) do
    ~H"""
    <span class={[
      "inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-xs font-medium",
      status_tone(@tone),
      @class
    ]}>
      <.icon :if={@icon} name={@icon} class="h-3.5 w-3.5 flex-none" />
      {render_slot(@inner_block)}
    </span>
    """
  end

  defp status_tone(:ok), do: "bg-status-ok/10 text-status-ok"
  defp status_tone(:warn), do: "bg-status-warn/10 text-status-warn"
  defp status_tone(:crit), do: "bg-status-crit/10 text-status-crit"
  defp status_tone(:info), do: "bg-status-info/10 text-status-info"
  defp status_tone(_), do: "bg-ink-panel2 text-parchment-dim"

  @doc """
  One number with its label: data colour, tabular digits, the unit muted, and
  an optional signed change coloured by whether it moves toward the goal
  (`good?`: true / false / nil for "no judgement").
  """
  attr(:label, :string, required: true)
  attr(:value, :any, required: true)
  attr(:unit, :string, default: nil)
  attr(:delta, :string, default: nil)
  attr(:good?, :any, default: nil)
  attr(:id, :string, default: nil)
  attr(:class, :string, default: nil)

  def stat_card(assigns) do
    ~H"""
    <div id={@id} class={["rounded-xl border border-line bg-ink-panel p-4", @class]}>
      <p class="text-xs font-medium text-parchment-dim">{@label}</p>
      <p class="mt-1 tabular-nums">
        <span class="text-2xl font-semibold text-basil">{@value}</span>
        <span :if={@unit} class="ml-0.5 text-sm text-parchment-dim">{@unit}</span>
      </p>
      <p
        :if={@delta}
        class={[
          "mt-1 text-xs tabular-nums",
          case @good? do
            true -> "text-status-ok"
            false -> "text-status-crit"
            _ -> "text-parchment-dim"
          end
        ]}
      >
        {@delta}
      </p>
    </div>
    """
  end

  @doc """
  A table from `md` up and a stack of cards below it (worklist rule 3).

      <.data_table id="clients" rows={@rows} row_id={&"client-\#{&1.id}"}>
        <:col :let={c} label="Name">{c.name}</:col>
        <:action :let={c}><.link navigate={...}>Open</.link></:action>
      </.data_table>
  """
  attr(:id, :string, required: true)
  attr(:rows, :list, required: true)
  attr(:row_id, :any, default: nil)
  attr(:empty, :string, default: nil)

  slot :col, required: true do
    attr(:label, :string, required: true)
    attr(:class, :string)
  end

  slot(:action)

  def data_table(assigns) do
    ~H"""
    <div id={@id}>
      <p :if={@rows == [] and @empty} class="py-6 text-sm text-parchment-dim">{@empty}</p>
      <table :if={@rows != []} class="hidden w-full text-sm md:table">
        <thead class="bg-ink-panel2 text-left text-xs font-semibold text-parchment-dim">
          <tr>
            <th :for={col <- @col} scope="col" class={["px-3 py-2", col[:class]]}>
              {col.label}
            </th>
            <th :if={@action != []} scope="col" class="px-3 py-2">
              <span class="sr-only">{gettext("Actions")}</span>
            </th>
          </tr>
        </thead>
        <tbody class="divide-y divide-line">
          <tr
            :for={row <- @rows}
            id={@row_id && @row_id.(row)}
            class="h-10 hover:bg-ink-panel2/50"
          >
            <td :for={col <- @col} class={["px-3 py-2 text-parchment", col[:class]]}>
              {render_slot(col, row)}
            </td>
            <td :if={@action != []} class="px-3 py-2 text-right whitespace-nowrap">
              <span :for={action <- @action} class="ml-3 first:ml-0">
                {render_slot(action, row)}
              </span>
            </td>
          </tr>
        </tbody>
      </table>
      <ul :if={@rows != []} class="space-y-2 md:hidden">
        <li
          :for={row <- @rows}
          id={@row_id && "#{@row_id.(row)}-card"}
          class="rounded-xl border border-line bg-ink-panel p-3 text-sm"
        >
          <dl class="grid grid-cols-[auto_1fr] gap-x-3 gap-y-1">
            <%= for col <- @col do %>
              <dt class="text-parchment-dim">{col.label}</dt>
              <dd class="text-parchment">{render_slot(col, row)}</dd>
            <% end %>
          </dl>
          <div :if={@action != []} class="mt-2 flex gap-3">
            <span :for={action <- @action}>{render_slot(action, row)}</span>
          </div>
        </li>
      </ul>
    </div>
    """
  end

  @doc """
  The first `limit` items, then the rest behind a "Show N more" disclosure —
  instead of a scrolling box inside the page (worklist rule 7).

      <.show_more :let={visit} items={@visits} label={&ngettext("Show %{count} older visit", "Show %{count} older visits", &1)}>
        <.visit_row visit={visit} />
      </.show_more>
  """
  attr(:items, :list, required: true)
  attr(:limit, :integer, default: 5)
  attr(:label, :any, required: true, doc: "fn count -> the summary text")
  attr(:class, :string, default: "space-y-2")
  attr(:id, :string, default: nil)
  slot(:inner_block, required: true)

  def show_more(assigns) do
    {shown, more} = Enum.split(assigns.items, assigns.limit)
    assigns = assign(assigns, shown: shown, more: more)

    ~H"""
    <div id={@id} class={@class}>
      <%= for item <- @shown do %>
        {render_slot(@inner_block, item)}
      <% end %>
      <details :if={@more != []} class="group">
        <summary class="cursor-pointer select-none list-none w-fit text-sm text-paprika hover:underline">
          <span class="group-open:hidden">{@label.(length(@more))}</span>
          <span class="hidden group-open:inline">{gettext("Show fewer")}</span>
        </summary>
        <div class={[@class, "mt-2"]}>
          <%= for item <- @more do %>
            {render_slot(@inner_block, item)}
          <% end %>
        </div>
      </details>
    </div>
    """
  end

  @doc """
  Copies `text` to the clipboard through the `Copy` hook, then says so.
  """
  attr(:id, :string, required: true)
  attr(:text, :string, required: true)
  attr(:label, :string, default: nil)
  attr(:class, :string, default: nil)

  def copy_button(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      phx-hook="Copy"
      data-text={@text}
      data-copied-label={gettext("Copied!")}
      class={[
        "inline-flex items-center gap-1.5 rounded-lg border border-line px-3 py-2 text-sm text-parchment transition-colors hover:bg-ink-panel2",
        @class
      ]}
    >
      <.icon name="hero-clipboard-document" class="h-4 w-4" />
      <span>{@label || gettext("Copy")}</span>
    </button>
    """
  end

  @doc ~S"""
  Renders a table with generic styling.

  ## Examples

      <.table id="users" rows={@users}>
        <:col :let={user} label="id"><%= user.id %></:col>
        <:col :let={user} label="username"><%= user.username %></:col>
      </.table>
  """
  attr(:id, :string, required: true)
  attr(:rows, :list, required: true)
  attr(:row_id, :any, default: nil, doc: "the function for generating the row id")
  attr(:row_click, :any, default: nil, doc: "the function for handling phx-click on each row")

  attr(:row_item, :any,
    default: &Function.identity/1,
    doc: "the function for mapping each row before calling the :col and :action slots"
  )

  slot :col, required: true do
    attr(:label, :string)
  end

  slot(:action, doc: "the slot for showing user actions in the last table column")

  def table(assigns) do
    assigns =
      with %{rows: %Phoenix.LiveView.LiveStream{}} <- assigns do
        assign(assigns, row_id: assigns.row_id || fn {id, _item} -> id end)
      end

    ~H"""
    <div class=" px-4 sm:overflow-visible sm:px-0">
      <table class="w-[40rem] mt-11 sm:w-full">
        <thead class="text-sm text-left leading-6 text-zinc-500">
          <tr>
            <th :for={col <- @col} class="p-0 pb-4 pr-6 font-normal w-fit">{col[:label]}</th>
            <th :if={@action != []} class="relative p-0 pb-4 w-fit">
              <span class="sr-only">{gettext("Actions")}</span>
            </th>
          </tr>
        </thead>
        <tbody
          id={@id}
          phx-update={match?(%Phoenix.LiveView.LiveStream{}, @rows) && "stream"}
          class="relative divide-y divide-zinc-100 border-t border-zinc-200 text-sm leading-6 text-zinc-700"
        >
          <tr :for={row <- @rows} id={@row_id && @row_id.(row)} class="group hover:bg-zinc-50">
            <td
              :for={{col, i} <- Enum.with_index(@col)}
              phx-click={@row_click && @row_click.(row)}
              class={["relative p-0", @row_click && "hover:cursor-pointer"]}
            >
              <div class="block py-4 pr-6">
                <span class="absolute -inset-y-px right-0 -left-4 group-hover:bg-zinc-50 sm:rounded-l-xl" />
                <span class={["relative", i == 0 && "font-semibold text-zinc-900"]}>
                  {render_slot(col, @row_item.(row))}
                </span>
              </div>
            </td>
            <td :if={@action != []} class="relative w-14 p-0">
              <div class="relative whitespace-nowrap py-4 text-right text-sm font-medium">
                <span class="absolute -inset-y-px -right-4 left-0 group-hover:bg-zinc-50 sm:rounded-r-xl" />
                <span
                  :for={action <- @action}
                  class="relative ml-4 font-semibold leading-6 text-zinc-900 hover:text-zinc-700"
                >
                  {render_slot(action, @row_item.(row))}
                </span>
              </div>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  @doc """
  Renders a data list.

  ## Examples

      <.list>
        <:item title="Title"><%= @post.title %></:item>
        <:item title="Views"><%= @post.views %></:item>
      </.list>
  """
  slot :item, required: true do
    attr(:title, :string, required: true)
  end

  def list(assigns) do
    ~H"""
    <div class="mt-14">
      <dl class="-my-4 divide-y divide-zinc-100">
        <div :for={item <- @item} class="flex gap-4 py-4 text-sm leading-6 sm:gap-8">
          <dt class="w-1/4 flex-none text-zinc-500">{item.title}</dt>
          <dd class="text-zinc-700">{render_slot(item)}</dd>
        </div>
      </dl>
    </div>
    """
  end

  @doc """
  Renders a back navigation link.

  ## Examples

      <.back navigate={~p"/posts"}>Back to posts</.back>
  """
  attr(:navigate, :any, required: true)
  slot(:inner_block, required: true)

  def back(assigns) do
    ~H"""
    <div class="mt-16">
      <.link
        navigate={@navigate}
        class="text-sm font-semibold leading-6 text-zinc-900 hover:text-zinc-700"
      >
        <.icon name="hero-arrow-left-solid" class="h-3 w-3" />
        {render_slot(@inner_block)}
      </.link>
    </div>
    """
  end

  @doc """
  An attempt to make a stepper component  with references to 
  https://verpex.com/blog/website-tips/a-css-only-responsive-stepper-component
  https://codepen.io/t_afif/pen/gOjJpeq
  """
  def stepper(assigns) do
    steps = [gettext("Details"), gettext("Ingredients"), gettext("Steps"), gettext("Save")]
    assigns = Map.put(assigns, :steps, steps)

    ~H"""
    <ol class="stepper">
      <%= for {step, index} <- Enum.with_index(@steps) do %>
        <%= if index == 0 do %>
          <.stepper_step
            class="stepper_step active pr-6 cursor-pointer"
            id={"step"<> Integer.to_string(index)}
            step={step}
            index={index}
            extra_show="#ai-section"
          >
          </.stepper_step>
        <% else %>
          <%= if index == length(@steps) -1 do %>
            <.stepper_step
              class="stepper_step  cursor-pointer "
              step={step}
              index={index}
              id={"step"<> Integer.to_string(index)}
            >
            </.stepper_step>
          <% else %>
            <.stepper_step
              class="stepper_step pr-6 cursor-pointer"
              step={step}
              index={index}
              id={"step"<> Integer.to_string(index)}
            >
            </.stepper_step>
          <% end %>
        <% end %>
      <% end %>
    </ol>
    """
  end

  defp stepper_step(assigns) do
    assigns = Map.put_new(assigns, :extra_show, nil)

    ~H"""
    <li
      id={@id}
      class={@class}
      title={@step}
      aria-label={@step}
      phx-click={
        JS.remove_class("active", to: ".stepper_step")
        |> JS.add_class("active", to: "#step#{@index}")
        |> JS.add_class("hidden", to: ".content_container")
        |> JS.remove_class("hidden", to: "#content-#{@index}")
        |> then(fn js ->
          if @extra_show, do: JS.remove_class(js, "hidden", to: @extra_show), else: js
        end)
      }
    >
    </li>
    """
  end

  @doc """
  The official "Get it on Google Play" badge, linking to the Android app's
  listing. Google's artwork, unmodified (English or Greek by the current
  locale) — the PNG carries its own clear space, so size it by height only and
  never recolor or crop it. For marketing surfaces only; in app chrome and
  emails use a plain text link to `MehungryWeb.AppLinks.android_url/2`. A page
  showing the badge must also carry `google_play_trademark/1`.

  `placement` names the surface for install attribution.
  """
  attr(:placement, :string, required: true)
  attr(:class, :string, default: "h-16")
  attr(:rest, :global)

  def google_play_badge(assigns) do
    locale = Gettext.get_locale(MehungryWeb.Gettext)
    assigns = assign(assigns, :lang, if(locale == "el", do: "el", else: "en"))

    ~H"""
    <a
      href={MehungryWeb.AppLinks.android_url(@placement)}
      target="_blank"
      rel="noopener"
      class="inline-block rounded-lg focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika"
      {@rest}
    >
      <img
        src={"/images/google-play-badge-#{@lang}.png"}
        alt={gettext("Get it on Google Play")}
        width="646"
        height="250"
        loading="lazy"
        class={["w-auto", @class]}
      />
    </a>
    """
  end

  @doc """
  Apple's official "Download on the App Store" badge (English or Greek by the
  current locale, `priv/static/images/app-store-badge-{en,el}.svg`, unmodified
  from Apple's marketing tools), linking to the iOS app's listing. Same rules
  as `google_play_badge/1`: marketing surfaces only, a page showing it carries
  `app_store_trademark/1`.

  Give it the same height `class` as the Google badge beside it: Google's PNG
  holds its own clear space (the artwork is 67% of the PNG's height in English,
  77% in Greek), so the Apple artwork fills the same share of the box — the
  same visible height — and the rest is clear space above and below.
  """
  attr(:placement, :string, required: true)
  attr(:class, :string, default: "h-16")
  attr(:rest, :global)

  def app_store_badge(assigns) do
    locale = Gettext.get_locale(MehungryWeb.Gettext)
    assigns = assign(assigns, :lang, if(locale == "el", do: "el", else: "en"))

    ~H"""
    <a
      href={MehungryWeb.AppLinks.ios_url(@placement)}
      target="_blank"
      rel="noopener"
      class={[
        "inline-flex items-center rounded-lg focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-paprika",
        @class
      ]}
      {@rest}
    >
      <img
        src={"/images/app-store-badge-#{@lang}.svg"}
        alt={gettext("Download on the App Store")}
        width="120"
        height="40"
        loading="lazy"
        class={["w-auto", if(@lang == "el", do: "h-[77%]", else: "h-2/3")]}
      />
    </a>
    """
  end

  @doc "The attribution line Google requires wherever its badge is shown."
  attr(:class, :string, default: nil)

  def google_play_trademark(assigns) do
    ~H"""
    <span class={@class}>
      {gettext("Google Play and the Google Play logo are trademarks of Google LLC.")}
    </span>
    """
  end

  @doc "The trademark line for Apple's App Store badge."
  attr(:class, :string, default: nil)

  def app_store_trademark(assigns) do
    ~H"""
    <span class={@class}>
      {gettext(
        "Apple and the Apple logo are trademarks of Apple Inc., registered in the U.S. and other countries. App Store is a service mark of Apple Inc."
      )}
    </span>
    """
  end

  @doc """
  Renders a [Heroicon](https://heroicons.com).

  Heroicons come in three styles – outline, solid, and mini.
  By default, the outline style is used, but solid and mini may
  be applied by using the `-solid` and `-mini` suffix.

  You can customize the size and colors of the icons by setting
  width, height, and background color classes.

  Icons are extracted from your `assets/vendor/heroicons` directory and bundled
  within your compiled app.css by the plugin in your `assets/tailwind.config.js`.

  ## Examples

      <.icon name="hero-x-mark-solid" />
      <.icon name="hero-arrow-path" class="ml-1 w-3 h-3 animate-spin" />
  """
  attr(:name, :string, required: true)
  attr(:class, :string, default: nil)
  attr(:rest, :global)

  def icon(%{name: "hero-" <> _} = assigns) do
    ~H"""
    <span class={[@name, @class]} {@rest} />
    """
  end

  @doc """
  Light / dark theme toggle. A plain button handled by document-level JS
  (`assets/js/theme.js`, `[data-theme-toggle]`), so it works in dead views and
  LiveViews alike. Shows a sun in dark mode and a moon in light mode
  (`assets/css/theme.css`).
  """
  attr(:class, :string, default: nil)

  def theme_toggle(assigns) do
    ~H"""
    <button
      type="button"
      data-theme-toggle
      aria-pressed="false"
      aria-label={gettext("Switch between light and dark theme")}
      title={gettext("Light / dark theme")}
      class={[
        "theme-toggle inline-flex h-9 w-9 min-h-[36px] flex-shrink-0 items-center justify-center rounded-full text-parchment-dim transition-colors hover:bg-ink-panel2 hover:text-paprika-soft focus-visible:outline focus-visible:outline-2 focus-visible:outline-paprika",
        @class
      ]}
    >
      <svg
        class="theme-icon-sun h-5 w-5"
        fill="none"
        stroke="currentColor"
        stroke-width="2"
        viewBox="0 0 24 24"
        aria-hidden="true"
      >
        <circle cx="12" cy="12" r="4" />
        <path
          stroke-linecap="round"
          d="M12 2v2m0 16v2M4.93 4.93l1.41 1.41m11.32 11.32 1.41 1.41M2 12h2m16 0h2M4.93 19.07l1.41-1.41m11.32-11.32 1.41-1.41"
        />
      </svg>
      <svg
        class="theme-icon-moon h-5 w-5"
        fill="none"
        stroke="currentColor"
        stroke-width="2"
        viewBox="0 0 24 24"
        aria-hidden="true"
      >
        <path
          stroke-linecap="round"
          stroke-linejoin="round"
          d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"
        />
      </svg>
    </button>
    """
  end

  @doc """
  Appearance picker (Dark / Light / System) for settings pages, where there is
  no sidebar toggle (phones). Radios carry `data-theme-select`; `assets/js/theme.js`
  applies and remembers the choice and paints the checked state, so the group is
  `phx-update="ignore"` to keep LiveView from resetting it.
  """
  attr(:id, :string, default: "theme-select")

  def theme_select(assigns) do
    ~H"""
    <fieldset
      id={@id}
      phx-update="ignore"
      class="inline-flex items-center gap-1 rounded-full bg-ink-panel2 p-1"
    >
      <legend class="sr-only">{gettext("Appearance")}</legend>
      <label
        :for={
          {value, label} <- [
            {"dark", gettext("Dark")},
            {"light", gettext("Light")},
            {"system", gettext("System")}
          ]
        }
        class="cursor-pointer"
      >
        <input
          type="radio"
          name={"#{@id}-choice"}
          value={value}
          data-theme-select
          class="peer sr-only"
        />
        <span class="block px-4 py-1.5 rounded-full text-sm text-parchment-dim transition-colors hover:text-parchment peer-checked:bg-ink/60 peer-checked:font-semibold peer-checked:text-parchment peer-focus-visible:outline peer-focus-visible:outline-2 peer-focus-visible:outline-paprika motion-reduce:transition-none">
          {label}
        </span>
      </label>
    </fieldset>
    """
  end

  ## JS Commands

  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      transition:
        {"transition-all transform ease-out duration-300",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95",
         "opacity-100 translate-y-0 sm:scale-100"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 200,
      transition:
        {"transition-all transform ease-in duration-200",
         "opacity-100 translate-y-0 sm:scale-100",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95"}
    )
  end

  def show_modal(js \\ %JS{}, id) when is_binary(id) do
    js
    |> JS.show(to: "##{id}")
    |> JS.show(
      to: "##{id}-bg",
      transition: {"transition-all transform ease-out duration-300", "opacity-0", "opacity-100"}
    )
    |> show("##{id}-container")
    |> JS.add_class("overflow-hidden", to: "body")
    |> JS.focus_first(to: "##{id}-content")
  end

  def hide_modal(js \\ %JS{}, id) do
    js
    |> JS.hide(
      to: "##{id}-bg",
      transition: {"transition-all transform ease-in duration-200", "opacity-100", "opacity-0"}
    )
    |> hide("##{id}-container")
    |> JS.hide(to: "##{id}", transition: {"block", "block", "hidden"})
    |> JS.remove_class("overflow-hidden", to: "body")
    |> JS.pop_focus()
  end

  @doc """
  Renders a panel of nutrient interaction badges for a set of ingredients.

  Pass the list returned by `Food.get_interactions_for_ingredients/1` or
  `Food.get_interactions_for_recipe/1`.  Renders nothing when the list is empty.

  ## Example

      <.nutrient_interaction_panel interactions={@interactions} />
  """
  attr(:interactions, :list, required: true)
  attr(:class, :string, default: "")

  def nutrient_interaction_panel(%{interactions: []} = assigns), do: ~H""

  def nutrient_interaction_panel(assigns) do
    ~H"""
    <div class={["space-y-3", @class]}>
      <.nutrient_interaction_badge :for={interaction <- @interactions} interaction={interaction} />
    </div>
    """
  end

  @doc """
  Renders a single nutrient interaction badge card.

  Badge types:
  - `:positive` — green, enhancing interaction
  - `:warning`  — amber, inhibiting interaction
  - `:tip`      — blue, missing helper nutrient
  """
  attr(:interaction, :map, required: true)

  def nutrient_interaction_badge(assigns) do
    ~H"""
    <div class={[
      "flex gap-3 rounded-xl border p-4",
      badge_colors(@interaction.badge)
    ]}>
      <div class="flex-shrink-0 mt-0.5">
        <span class="text-lg">{badge_icon(@interaction.badge)}</span>
      </div>
      <div class="min-w-0">
        <p class={["text-sm font-semibold leading-snug", badge_label_color(@interaction.badge)]}>
          {@interaction.label}
        </p>
        <p class="text-xs text-parchment mt-1 leading-relaxed">
          {@interaction.detail}
        </p>
        <p class="text-xs text-parchment-dim mt-1.5 italic">
          Source: {@interaction.source}
        </p>
      </div>
    </div>
    """
  end

  defp badge_colors(:positive), do: "bg-emerald-950/60 border-emerald-700/50"
  defp badge_colors(:warning), do: "bg-amber-950/60 border-amber-700/50"
  defp badge_colors(:tip), do: "bg-sky-950/60 border-sky-700/50"

  defp badge_label_color(:positive), do: "text-emerald-300"
  defp badge_label_color(:warning), do: "text-amber-300"
  defp badge_label_color(:tip), do: "text-sky-300"

  defp badge_icon(:positive), do: "✓"
  defp badge_icon(:warning), do: "⚠"
  defp badge_icon(:tip), do: "💡"

  @doc """
  Translates an error message using gettext.
  """
  def translate_error({msg, opts}) do
    # When using gettext, we typically pass the strings we want
    # to translate as a static argument:
    #
    #     # Translate the number of files with plural rules
    #     dngettext("errors", "1 file", "%{count} files", count)
    #
    # However the error messages in our forms and APIs are generated
    # dynamically, so we need to translate them by calling Gettext
    # with our gettext backend as first argument. Translations are
    # available in the errors.po file (as we use the "errors" domain).
    if count = opts[:count] do
      Gettext.dngettext(MehungryWeb.Gettext, "errors", msg, msg, count, opts)
    else
      Gettext.dgettext(MehungryWeb.Gettext, "errors", msg, opts)
    end
  end

  @doc """
  Translates the errors for a field from a keyword list of errors.
  """
  def translate_errors(errors, field) when is_list(errors) do
    for {^field, {msg, opts}} <- errors, do: translate_error({msg, opts})
  end

  @doc """
  Recruitment call-to-action that invites a professional nutritionist to grow
  their practice on M3Hungry. The product is nutritionist-led, but the public
  consumer surfaces (the directory, a profile, a recipe/foods page reached from
  a shared link) carried no path into the pro pitch — this is that path.

  Hidden for users who are already pro (we don't recruit an existing pro).
  `current_user` may be nil (anonymous visitor): anon lands on the landing-page
  pitch, a logged-in non-pro on the upgrade page.

  Two `variant`s:

    * `:banner` — a full-width strip for the public directory + profile pages
    * `:inline` — a slim one-liner for consumer recipe/foods pages

      <.nutritionist_recruit_cta current_user={@current_user} variant={:banner} />
  """
  attr(:current_user, :map, default: nil)
  attr(:variant, :atom, default: :banner, values: [:banner, :inline])
  attr(:class, :string, default: "")

  def nutritionist_recruit_cta(assigns) do
    assigns =
      assigns
      |> assign(:hide?, nutritionist_recruit_pro?(assigns.current_user))
      |> assign(:href, nutritionist_recruit_href(assigns.current_user))

    ~H"""
    <div :if={!@hide? and @variant == :banner} class={["my-6", @class]}>
      <div class="flex flex-col sm:flex-row sm:items-center justify-between gap-3 bg-basil/10 border border-basil/30 rounded-xl px-5 py-4">
        <div>
          <p class="text-parchment font-medium">{gettext("Are you a nutritionist?")}</p>
          <p class="text-parchment-dim text-sm mt-0.5">
            {gettext(
              "Get discovered, manage your clients, and let AI draft the plans — your advice stays 100% yours."
            )}
          </p>
        </div>
        <a
          href={@href}
          class="whitespace-nowrap inline-flex items-center gap-2 rounded-lg bg-paprika px-4 py-2 text-sm font-semibold text-ink hover:bg-paprika-soft transition-colors"
        >
          {gettext("Grow your practice")}
          <.icon name="hero-arrow-right" class="h-4 w-4" />
        </a>
      </div>
    </div>

    <p :if={!@hide? and @variant == :inline} class={["text-sm text-parchment-dim", @class]}>
      {gettext("Built for nutritionists.")}
      <a href={@href} class="text-paprika hover:text-paprika-soft font-medium">
        {gettext("See how it grows your practice →")}
      </a>
    </p>
    """
  end

  defp nutritionist_recruit_pro?(nil), do: false
  defp nutritionist_recruit_pro?(user), do: Mehungry.Subscriptions.nutritionist?(user.id)

  defp nutritionist_recruit_href(nil),
    do: "/#{nutritionist_recruit_locale()}/for-nutritionists#pricing"

  defp nutritionist_recruit_href(_user),
    do: "/#{nutritionist_recruit_locale()}/upgrade?plan=pro"

  defp nutritionist_recruit_locale, do: Gettext.get_locale(MehungryWeb.Gettext)

  @doc """
  A public-profile card for a nutritionist, shared by the directory
  (`/nutritionists`) and the client "My nutritionist" hub so the two never drift.

  Takes a `%Mehungry.Professionals.ProfessionalProfile{}`. Two variants:

    * `:directory_link` (default) — the whole card is a link to the public
      profile; used in grids of results.
    * `:preview` — a static card with an `:actions` slot rendered below (the
      hub's connected-nutritionist hero, where the CTAs navigate explicitly).

  The avatar falls back to the display-name initial when `photo_url` is nil.
  """
  attr(:profile, :map, required: true)
  attr(:variant, :atom, default: :directory_link, values: [:directory_link, :preview])
  attr(:class, :string, default: nil)

  attr(:booking, :map,
    default: nil,
    doc: "`Professionals.booking_summary/2`: price, free intro, next free time + Book (5-I)"
  )

  attr(:paid_online, :boolean, default: false)
  slot(:actions)

  def nutritionist_card(%{variant: :directory_link} = assigns) do
    ~H"""
    <div class={[
      "flex flex-col bg-ink-panel border border-ink-panel2 rounded-xl hover:border-paprika/40 transition",
      @class
    ]}>
      <.link navigate={~p"/nutritionists/#{@profile.slug}"} class="block flex-1 p-5">
        <.nutritionist_identity profile={@profile} />
        <p :if={@profile.city} class="flex items-center gap-1 text-sm text-parchment-dim mt-3">
          <.icon name="hero-map-pin" class="w-4 h-4 flex-none" />
          <span>
            {MehungryWeb.CityNames.localize(@profile.city)}<span :if={
              MehungryWeb.PracticeLabels.modality_label(@profile)
            }> · {MehungryWeb.PracticeLabels.modality_label(@profile)}</span>
          </span>
        </p>
        <ul :if={(@profile.specialties || []) != []} class="flex flex-wrap gap-1.5 mt-2">
          <li
            :for={topic <- Enum.take(@profile.specialties, 3)}
            class="rounded-full border border-ink-panel2 px-2 py-0.5 text-xs text-parchment-dim"
          >
            {MehungryWeb.PracticeLabels.specialty_label(topic)}
          </li>
          <li :if={length(@profile.specialties) > 3} class="px-1 py-0.5 text-xs text-parchment-dim">
            +{length(@profile.specialties) - 3}
          </li>
        </ul>
        <p :if={@profile.bio} class="text-sm text-parchment-dim mt-2 line-clamp-3">{@profile.bio}</p>
      </.link>
      <%!-- Price, next free time and Book on the card (5-I). --%>
      <div
        :if={@booking}
        class="flex flex-wrap items-center justify-between gap-2 border-t border-ink-panel2 px-5 py-3"
      >
        <span class="min-w-0 text-xs">
          <span
            :if={MehungryWeb.BookingSummary.price(@booking, @paid_online)}
            class="block text-parchment"
          >
            {MehungryWeb.BookingSummary.price(@booking, @paid_online)}
          </span>
          <span class="block text-parchment-dim">{MehungryWeb.BookingSummary.next_slot(@booking)}</span>
        </span>
        <.link
          navigate={~p"/nutritionists/#{@profile.slug}" <> "#booking"}
          class="flex-shrink-0 rounded-lg bg-paprika px-3 py-1.5 text-sm font-semibold text-ink hover:bg-paprika-soft"
        >
          {gettext("Book")}
        </.link>
      </div>
    </div>
    """
  end

  def nutritionist_card(%{variant: :preview} = assigns) do
    ~H"""
    <div class={["bg-ink-panel border border-ink-panel2 rounded-xl p-5", @class]}>
      <.nutritionist_identity profile={@profile} />
      <div class="flex flex-wrap items-center gap-x-4 gap-y-1 mt-3 text-sm text-parchment-dim">
        <span :if={@profile.city} class="inline-flex items-center gap-1">
          <.icon name="hero-map-pin" class="w-4 h-4 flex-none" />{MehungryWeb.CityNames.localize(
            @profile.city
          )}
        </span>
        <span :if={@profile.consultation_fee_cents}>
          {nutritionist_fee_label(@profile.consultation_fee_cents)}
        </span>
      </div>
      <p :if={@profile.bio} class="text-sm text-parchment-dim mt-3 line-clamp-2">{@profile.bio}</p>
      <div :if={@actions != []} class="flex flex-wrap gap-2 mt-4">
        {render_slot(@actions)}
      </div>
    </div>
    """
  end

  attr(:profile, :map, required: true)

  defp nutritionist_identity(assigns) do
    ~H"""
    <div class="flex items-center gap-3">
      <img
        :if={@profile.photo_url}
        src={@profile.photo_url}
        alt={@profile.display_name}
        class="w-14 h-14 rounded-full object-cover"
      />
      <div
        :if={is_nil(@profile.photo_url)}
        class="w-14 h-14 rounded-full bg-paprika/10 text-paprika flex items-center justify-center font-bold text-lg"
      >
        {String.first(@profile.display_name || "N")}
      </div>
      <div class="min-w-0">
        <p class="font-semibold text-parchment truncate">{@profile.display_name}</p>
        <p :if={@profile.specialization} class="text-sm text-parchment-dim truncate">
          {@profile.specialization}
        </p>
      </div>
    </div>
    """
  end

  defp nutritionist_fee_label(cents) when is_integer(cents) do
    gettext("%{amount} / session", amount: MehungryWeb.NumFmt.euros(cents))
  end

  defp nutritionist_fee_label(_), do: nil

  @doc """
  A flat client↔nutritionist message thread: a scrollable bubble list (own
  messages aligned right/paprika, the other party's left/panel) plus a compose
  form. The host LiveView owns the data and handles `send_message` (body in the
  `"body"` param); `current_user_id` decides bubble alignment.

      <.message_thread messages={@messages} current_user_id={@current_user.id} body={@message_body} />
  """
  attr(:messages, :list, required: true)
  attr(:current_user_id, :integer, required: true)
  attr(:body, :string, default: "")
  attr(:placeholder, :string, default: nil)
  attr(:height_class, :string, default: "max-h-96")

  attr(:tz, :string,
    default: nil,
    doc: "IANA zone the timestamps are shown in (the nutritionist's); nil → UTC"
  )

  attr(:target, :any,
    default: nil,
    doc: "phx-target for `send_message` (e.g. a `@myself`); nil routes to the host LiveView"
  )

  def message_thread(assigns) do
    ~H"""
    <div>
      <div class={["overflow-y-auto pr-1 space-y-2", @height_class]}>
        <%= if Enum.empty?(@messages) do %>
          <p class="text-parchment-dim text-sm py-6 text-center">
            {gettext("No messages yet. Say hello 👋")}
          </p>
        <% else %>
          <%= for message <- @messages do %>
            <% mine = message.sender_user_id == @current_user_id %>
            <div class={["flex", mine && "justify-end"]}>
              <div class={[
                "max-w-[80%] rounded-2xl px-3 py-2",
                if(mine, do: "bg-paprika text-ink", else: "bg-ink-panel2 text-parchment")
              ]}>
                <p class="text-sm whitespace-pre-line break-words">{message.body}</p>
                <p class={[
                  "text-xs mt-1 tabular-nums",
                  if(mine, do: "text-ink", else: "text-parchment-dim")
                ]}>
                  {MehungryWeb.LocalTime.strftime(message.inserted_at, @tz, "%b %d, %H:%M")}
                </p>
              </div>
            </div>
          <% end %>
        <% end %>
      </div>

      <form phx-submit="send_message" phx-target={@target} class="mt-3 flex items-end gap-2">
        <textarea
          id="message-compose"
          phx-hook="EnterToSend"
          name="body"
          rows="2"
          placeholder={@placeholder || gettext("Write a message…")}
          class="flex-1 bg-ink border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm placeholder-parchment-dim focus:outline-none focus:border-paprika"
        >{@body}</textarea>
        <.action variant={:primary} size={:sm} type="submit">{gettext("Send")}</.action>
      </form>
    </div>
    """
  end
end
