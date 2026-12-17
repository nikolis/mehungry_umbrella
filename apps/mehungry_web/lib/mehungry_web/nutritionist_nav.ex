defmodule MehungryWeb.NutritionistNav do
  @moduledoc """
  The nutritionist workspace's navigation (worklist P2-02): the grouped sidebar
  entries, which one is active for the current path, and the breadcrumbs that
  deep pages show above their heading.

  The current path is assigned as `:nav_path` by a `handle_params` hook in
  `MehungryWeb.NutritionistAuthLive`, so the layout knows it on every live
  navigation.
  """
  use Phoenix.Component
  use Gettext, backend: MehungryWeb.Gettext

  @doc """
  The sidebar (worklist 7-G, regrouping 5-K): Today, Schedule, Clients and
  Messages, Research, then two headings — Plans & tools, Practice. A page's
  sub-pages sit indented under it (Schedule › Availability, Clients ›
  Invitations, Research › My notes), and nothing folds away: every entry is in
  view on a desktop.

  Each entry is an item (`%{href, icon, label, badge, prefixes, children}`) or
  a heading group (`%{group: label, icon, items}`). `:badge` names a count the
  sidebar looks up (`:unread` messages, `:pending` booking requests); `:also`
  lists other path prefixes that belong to the same item. Labels are the
  pages' own names: the nav label, the page's H1 and its `<title>` match.
  """
  def entries do
    [
      item("/nutritionist", "hero-sun", gettext("Today")),
      item("/nutritionist/appointments", "hero-calendar-days", gettext("Schedule"),
        badge: :pending,
        children: [
          item("/nutritionist/availability", "hero-clock", gettext("Availability"))
        ]
      ),
      item("/nutritionist/clients", "hero-user-group", gettext("Clients"),
        also: ["/nutritionist/records"],
        children: [
          item("/nutritionist/invitations", "hero-envelope", gettext("Invitations"))
        ]
      ),
      item("/nutritionist/messages", "hero-chat-bubble-left-right", gettext("Messages"),
        badge: :unread
      ),
      item("/nutritionist/research", "hero-academic-cap", gettext("Research"),
        children: [
          item("/nutritionist/research/papers", "hero-document-text", gettext("Saved papers")),
          item("/nutritionist/research/notes", "hero-bookmark", gettext("My notes")),
          item(
            "/nutritionist/research/extension",
            "hero-puzzle-piece",
            gettext("Browser extension")
          )
        ]
      ),
      group(gettext("Plans & tools"), "hero-wrench-screwdriver", [
        item("/nutritionist/blueprints", "hero-clipboard-document-list", gettext("Templates")),
        item("/nutritionist/exchange-lists", "hero-scale", gettext("Exchange lists")),
        item("/nutritionist/onboarding-questions", "hero-queue-list", gettext("Questionnaire"))
      ]),
      group(gettext("Practice"), "hero-building-office", [
        item("/nutritionist/profile", "hero-identification", gettext("Public page")),
        item("/nutritionist/articles", "hero-document-text", gettext("Articles")),
        item("/nutritionist/payments", "hero-banknotes", gettext("Services & payments")),
        item("/nutritionist/analytics", "hero-chart-bar", gettext("Earnings"))
      ])
    ]
  end

  @doc "Every item, groups and sub-pages flattened."
  def items do
    Enum.flat_map(entries(), fn
      %{group: _, items: items} -> Enum.flat_map(items, &[&1 | &1.children])
      item -> [item | item.children]
    end)
  end

  @doc "The phone's bottom tabs (5-K); \"More\" opens the sidebar."
  def tabs, do: Enum.take(entries(), 4)

  defp group(label, icon, items), do: %{group: label, icon: icon, items: items}

  defp item(href, icon, label, opts \\ []) do
    %{
      href: href,
      icon: icon,
      label: label,
      badge: Keyword.get(opts, :badge),
      prefixes: [href | Keyword.get(opts, :also, [])],
      children: Keyword.get(opts, :children, [])
    }
  end

  @doc """
  The `href` of the entry the path belongs to, or `nil`. The longest matching
  prefix wins, so `/nutritionist/research/notes` is "My notes", not
  "Research"; the dashboard matches only itself.
  """
  def active_href(nil), do: nil

  def active_href(path) do
    items()
    |> Enum.flat_map(fn i -> Enum.map(i.prefixes, &{&1, i.href}) end)
    |> Enum.filter(fn {prefix, _href} -> matches?(path, prefix) end)
    |> Enum.max_by(fn {prefix, _href} -> String.length(prefix) end, fn -> nil end)
    |> case do
      nil -> nil
      {_prefix, href} -> href
    end
  end

  defp matches?(path, "/nutritionist"), do: path in ["/nutritionist", "/nutritionist/"]
  defp matches?(path, prefix), do: path == prefix or String.starts_with?(path, prefix <> "/")

  @doc "The label of the active entry (the phone top bar's title)."
  def active_label(path) do
    href = active_href(path)

    Enum.find_value(items(), gettext("Nutritionist Panel"), &(&1.href == href && &1.label))
  end

  @doc """
  A breadcrumb trail for a page below a sidebar entry: `Clients › Maria`. Each
  item is `{label, path}`; the last one is the current page (its path is
  ignored).
  """
  attr :items, :list, required: true
  attr :class, :string, default: "mb-4"

  def breadcrumbs(assigns) do
    assigns = assign(assigns, :last, length(assigns.items) - 1)

    ~H"""
    <nav aria-label={gettext("Breadcrumb")} class={@class}>
      <ol class="flex flex-wrap items-center gap-1.5 text-sm text-parchment-dim min-w-0">
        <li
          :for={{{label, path}, i} <- Enum.with_index(@items)}
          class="flex items-center gap-1.5 min-w-0"
        >
          <span :if={i > 0} aria-hidden="true" class="text-parchment-dim/60">›</span>
          <%= if i == @last do %>
            <span aria-current="page" class="text-parchment font-medium truncate">{label}</span>
          <% else %>
            <.link
              navigate={path}
              class="hover:text-parchment underline-offset-2 hover:underline truncate"
            >
              {label}
            </.link>
          <% end %>
        </li>
      </ol>
    </nav>
    """
  end
end
