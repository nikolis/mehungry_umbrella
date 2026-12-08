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
  The sidebar, grouped by the job each page serves. `:badge` names a count the
  sidebar looks up (`:unread` messages, `:pending` booking requests);
  `:also` lists other path prefixes that belong to the same entry.
  """
  def sections do
    [
      {gettext("Today"),
       [
         item("/nutritionist", "hero-squares-2x2", gettext("Dashboard")),
         item("/nutritionist/appointments", "hero-calendar-days", gettext("Appointments"),
           badge: :pending
         )
       ]},
      {gettext("Clients"),
       [
         # Invitations are reached from "Add client" on My Clients (5-D).
         item("/nutritionist/clients", "hero-user-group", gettext("My Clients"),
           badge: :unread,
           also: ["/nutritionist/records", "/nutritionist/invitations"]
         ),
         item("/nutritionist/onboarding-questions", "hero-queue-list", gettext("Questionnaire"))
       ]},
      {gettext("Knowledge"),
       [
         item("/nutritionist/research", "hero-academic-cap", gettext("Research")),
         item("/nutritionist/research/notes", "hero-bookmark", gettext("My notes")),
         item("/nutritionist/exchange-lists", "hero-scale", gettext("Exchange lists")),
         item("/nutritionist/blueprints", "hero-clipboard-document-list", gettext("Blueprints"))
       ]},
      {gettext("Get found"),
       [
         item("/nutritionist/profile", "hero-identification", gettext("Public profile")),
         item("/nutritionist/articles", "hero-document-text", gettext("Articles"))
       ]},
      {gettext("Business"),
       [
         item("/nutritionist/analytics", "hero-chart-bar", gettext("Analytics")),
         item("/nutritionist/payments", "hero-banknotes", gettext("Payments"))
       ]}
    ]
  end

  defp item(href, icon, label, opts \\ []) do
    %{
      href: href,
      icon: icon,
      label: label,
      badge: Keyword.get(opts, :badge),
      prefixes: [href | Keyword.get(opts, :also, [])]
    }
  end

  @doc """
  The `href` of the entry the path belongs to, or `nil`. The longest matching
  prefix wins, so `/nutritionist/research/notes` is "My notes", not
  "Research"; the dashboard matches only itself.
  """
  def active_href(nil), do: nil

  def active_href(path) do
    sections()
    |> Enum.flat_map(fn {_heading, items} -> items end)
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

    Enum.find_value(sections(), gettext("Nutritionist Panel"), fn {_heading, items} ->
      Enum.find_value(items, &(&1.href == href && &1.label))
    end)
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
