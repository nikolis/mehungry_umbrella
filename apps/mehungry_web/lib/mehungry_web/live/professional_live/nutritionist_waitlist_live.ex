defmodule MehungryWeb.ProfessionalLive.NutritionistWaitlistLive do
  @moduledoc """
  Admin view of the nutritionist waitlist (`Mehungry.NutritionistWaitlist`):
  where demand is (place × topic, waiting only) and every request, filterable
  by status / topic / city. Introductions are manual: email the person
  (`mailto:`), then "Mark contacted"; "Matched" once they're with a
  nutritionist. Entries hold health data — delete is permanent. Each open
  request lists the public nutritionists who fit it (shared topic + same city,
  or online when the person is fine with that — `NutritionistWaitlist.matches/1`),
  so the introduction is one click away.
  """
  use MehungryWeb, :live_view

  alias Mehungry.NutritionistWaitlist
  alias Mehungry.NutritionistWaitlist.Entry
  alias MehungryWeb.PublicNutritionistLive.WaitlistForm

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Nutritionist waitlist")
     |> assign(:filters, %{status: "waiting", topic: nil, city: nil})
     |> load()}
  end

  @impl true
  def handle_event("filter", params, socket) do
    filters = %{
      status: blank_to_nil(params["status"]),
      topic: blank_to_nil(params["topic"]),
      city: blank_to_nil(params["city"])
    }

    {:noreply, socket |> assign(:filters, filters) |> load()}
  end

  def handle_event("set_status", %{"id" => id, "status" => status}, socket) do
    {:ok, _} = id |> NutritionistWaitlist.get_entry!() |> NutritionistWaitlist.set_status(status)
    {:noreply, load(socket)}
  end

  def handle_event("delete", %{"id" => id}, socket) do
    {:ok, _} = id |> NutritionistWaitlist.get_entry!() |> NutritionistWaitlist.delete_entry()
    {:noreply, load(socket)}
  end

  defp load(socket) do
    entries = NutritionistWaitlist.list_entries(socket.assigns.filters)

    matches =
      for e <- entries, e.status != "matched", into: %{} do
        {e.id, NutritionistWaitlist.matches(e)}
      end

    socket
    |> assign(:entries, entries)
    |> assign(:matches, matches)
    |> assign(:demand, NutritionistWaitlist.demand_summary())
  end

  defp blank_to_nil(v) when v in [nil, ""], do: nil
  defp blank_to_nil(v), do: v

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-ink">
      <div class="container mx-auto px-4 py-6 max-w-5xl space-y-6">
        <div>
          <h1 class="text-2xl font-bold text-white flex items-center gap-3">
            <.icon name="hero-user-group" class="w-7 h-7 text-paprika flex-shrink-0" />
            Nutritionist waitlist
          </h1>
          <p class="text-parchment-dim text-sm mt-1">
            People who asked to be introduced to a nutritionist while the directory had nobody for them.
            Health data — contact them only about their request.
          </p>
        </div>

        <section class="bg-ink-panel border border-ink-panel2 rounded-xl p-5">
          <h2 class="text-lg font-semibold text-parchment mb-3">Waiting demand</h2>
          <%= if @demand == [] do %>
            <p class="text-parchment-dim text-sm">Nobody waiting.</p>
          <% else %>
            <div class="flex flex-wrap gap-2">
              <span
                :for={d <- @demand}
                class="rounded-full bg-ink border border-ink-panel2 px-3 py-1 text-sm text-parchment"
              >
                {d.city} · {WaitlistForm.topic_label(d.topic)}
                <strong class="text-paprika">{d.count}</strong>
              </span>
            </div>
          <% end %>
        </section>

        <form id="waitlist-filter-form" phx-change="filter" class="flex flex-wrap gap-3">
          <select
            name="status"
            aria-label="Status"
            class="border border-ink-panel2 rounded-lg px-3 py-2 text-sm bg-ink-panel text-parchment"
          >
            <option value="">All statuses</option>
            <option :for={s <- Entry.statuses()} value={s} selected={s == @filters.status}>
              {s}
            </option>
          </select>
          <select
            name="topic"
            aria-label="Topic"
            class="border border-ink-panel2 rounded-lg px-3 py-2 text-sm bg-ink-panel text-parchment"
          >
            <option value="">All topics</option>
            <option :for={t <- Entry.topics()} value={t} selected={t == @filters.topic}>
              {WaitlistForm.topic_label(t)}
            </option>
          </select>
          <input
            type="text"
            name="city"
            value={@filters.city}
            aria-label="City"
            placeholder="City"
            phx-debounce="300"
            class="border border-ink-panel2 rounded-lg px-3 py-2 text-sm bg-ink-panel text-parchment placeholder-parchment-dim"
          />
        </form>

        <%= if @entries == [] do %>
          <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-12 text-center">
            <p class="text-parchment-dim">No requests match.</p>
          </div>
        <% else %>
          <div class="space-y-3">
            <div
              :for={e <- @entries}
              id={"entry-#{e.id}"}
              class="bg-ink-panel border border-ink-panel2 rounded-xl p-4"
            >
              <div class="flex flex-wrap items-start justify-between gap-3">
                <div class="space-y-1">
                  <a href={"mailto:#{e.email}"} class="font-semibold text-paprika hover:underline">
                    {e.email}
                  </a>
                  <p class="text-sm text-parchment">
                    {e.city || "—"}{if e.online_ok, do: " · online ok", else: ""} · {String.upcase(
                      e.locale
                    )} · {e.source}
                  </p>
                  <p class="text-sm text-parchment-dim">
                    {Enum.map_join(e.topics, ", ", &WaitlistForm.topic_label/1)}
                  </p>
                  <p :if={e.note} class="text-sm text-parchment-dim italic">“{e.note}”</p>
                  <p
                    :if={e.status != "matched"}
                    id={"entry-#{e.id}-matches"}
                    class="text-sm text-parchment"
                  >
                    <%= case Map.get(@matches, e.id, []) do %>
                      <% [] -> %>
                        <span class="text-parchment-dim">No matching nutritionist yet.</span>
                      <% found -> %>
                        Fits:
                        <%= for {p, i} <- Enum.with_index(found) do %>
                          <a
                            href={~p"/nutritionists/#{p.slug}"}
                            target="_blank"
                            class="text-basil hover:underline"
                          >{p.display_name}</a><span :if={i < length(found) - 1}>, </span>
                        <% end %>
                    <% end %>
                  </p>
                  <p class="text-xs text-parchment-dim">
                    Joined {Calendar.strftime(e.inserted_at, "%Y-%m-%d")} · status
                    <strong>{e.status}</strong>
                    <span :if={e.contacted_at}>
                      · contacted {Calendar.strftime(e.contacted_at, "%Y-%m-%d")}
                    </span>
                  </p>
                </div>
                <div class="flex flex-wrap gap-2">
                  <button
                    :if={e.status == "waiting"}
                    phx-click="set_status"
                    phx-value-id={e.id}
                    phx-value-status="contacted"
                    class="px-3 py-1.5 rounded-lg bg-basil/20 text-basil text-sm hover:bg-basil/30"
                  >
                    Mark contacted
                  </button>
                  <button
                    :if={e.status != "matched"}
                    phx-click="set_status"
                    phx-value-id={e.id}
                    phx-value-status="matched"
                    class="px-3 py-1.5 rounded-lg bg-ink border border-ink-panel2 text-parchment text-sm hover:border-paprika"
                  >
                    Matched
                  </button>
                  <button
                    phx-click="delete"
                    phx-value-id={e.id}
                    data-confirm="Delete this request permanently?"
                    class="px-3 py-1.5 rounded-lg bg-red-500/10 text-red-400 text-sm hover:bg-red-500/20"
                  >
                    Delete
                  </button>
                </div>
              </div>
            </div>
          </div>
        <% end %>
      </div>
    </div>
    """
  end
end
