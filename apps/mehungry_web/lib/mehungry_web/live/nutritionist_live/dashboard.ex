defmodule MehungryWeb.NutritionistLive.Dashboard do
  use MehungryWeb, :live_view

  alias Mehungry.Professionals

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    profile = Professionals.get_professional_profile(user.id)
    client_count = Professionals.count_clients(user.id)

    # Both kinds: invitations to existing accounts and invitations to join.
    pending_sent = Professionals.count_pending_invitations(user.id)

    setup_steps =
      setup_steps(profile, client_count, pending_sent, %{
        drafted?: Professionals.PlanDrafts.any_for_professional?(user.id),
        first_client_id: first_client_id(user.id, client_count)
      })

    socket =
      socket
      |> assign(:profile, profile)
      |> assign(:client_count, client_count)
      # Today's work: sessions, then what is waiting on the nutritionist.
      |> assign(:overview, Professionals.today_overview(user.id, socket.assigns.tz))
      # Links to a client file only for actual clients: someone who merely
      # booked has no file to open ("Client not found").
      |> assign(:client_ids, Professionals.client_ids(user.id))
      # The names the nutritionist gave their clients (5-D).
      |> assign(:full_names, Professionals.client_full_names(user.id))
      |> assign(:pending_invitations_sent, pending_sent)
      |> assign(:payments_enabled, Professionals.consultation_payments_enabled?())
      |> assign(:net_earnings_cents, Professionals.net_earnings_cents(user.id))
      |> assign(:setup_steps, setup_steps)
      |> assign(:setup_complete?, Enum.all?(setup_steps, & &1.done))
      |> assign(:page_title, gettext("Today"))

    {:ok, socket}
  end

  # The activation path a nutritionist walks to a fully usable practice. Every
  # signal is already loaded in mount (no extra queries). The checklist replaces
  # the old single "set up profile" banner so scattered manual setup becomes one
  # guided, self-ticking sequence. The client step honors its "or invite" promise
  # by ticking on either an accepted client or a still-pending sent invitation.
  defp setup_steps(profile, client_count, pending_invitations_sent, draft) do
    [
      %{
        label: gettext("Create your professional profile"),
        done: not is_nil(profile),
        href: "/nutritionist/profile",
        cta: gettext("Set up")
      },
      %{
        label: gettext("Publish your profile so you can share it with clients"),
        done: (profile && profile.is_public) || false,
        href: "/nutritionist/profile",
        cta: gettext("Publish")
      },
      # The directory filters and waitlist matching read these; a profile without
      # them is found by name and city only.
      %{
        label: gettext("Say what you help with and which languages you speak"),
        done: (profile && profile.specialties != [] && profile.languages != []) || false,
        href: "/nutritionist/profile#practice-details",
        cta: gettext("Add")
      },
      # Every appointment time is shown in this zone; without one they are UTC.
      %{
        label: gettext("Set your timezone"),
        done: not is_nil(profile && profile.timezone),
        href: "/nutritionist/profile",
        cta: gettext("Set timezone")
      },
      %{
        label: gettext("Add or invite your first client"),
        done: client_count > 0 or pending_invitations_sent > 0,
        href: "/nutritionist/clients",
        cta: gettext("Add client")
      },
      # The advertised feature: an AI draft of a client's week, which waits for
      # approval. It lives on the client's Planning tab, so the step opens the
      # first client's file there — or the client list when there is none yet.
      %{
        label: gettext("Draft a client's week with AI"),
        done: draft.drafted?,
        href: draft_step_href(draft.first_client_id),
        cta: gettext("Draft")
      }
    ]
  end

  defp draft_step_href(nil), do: "/nutritionist/clients"
  defp draft_step_href(client_id), do: "/nutritionist/clients/#{client_id}?tab=planning"

  defp first_client_id(_professional_id, 0), do: nil

  defp first_client_id(professional_id, _client_count) do
    case Professionals.list_clients(professional_id) do
      [%{client: %{id: id}} | _] -> id
      _ -> nil
    end
  end

  defp euros(cents), do: MehungryWeb.NumFmt.euros(cents)

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl">
      <div class="flex flex-wrap items-baseline justify-between gap-2 mb-6">
        <div>
          <h1 class="text-2xl font-display font-bold text-parchment">{gettext("Today")}</h1>
          <p class="text-parchment-dim text-sm">
            {MehungryWeb.DateFmt.strftime(@overview.today, "%A %-d %B %Y")}
          </p>
        </div>
        <p :if={@profile} class="text-sm text-parchment-dim">
          <%= if @profile.is_public do %>
            {gettext("Your profile is public ·")}
            <a href={"/nutritionists/#{@profile.slug}"} class="text-paprika hover:text-paprika-soft">
              {gettext("view page")}
            </a>
          <% else %>
            {gettext("Your profile is not published yet ·")}
            <a href="/nutritionist/profile" class="text-paprika hover:text-paprika-soft">
              {gettext("edit")}
            </a>
          <% end %>
        </p>
      </div>

      <!-- Activation checklist (until the practice is fully set up) -->
      <div
        :if={not @setup_complete?}
        id="setup-checklist"
        class="bg-ink-panel border border-ink-panel2 rounded-xl p-4 mb-6"
      >
        <p class="text-parchment font-medium">{gettext("Set up your practice")}</p>
        <p class="text-parchment-dim text-sm mb-3">
          {gettext("%{done} of %{total} done",
            done: Enum.count(@setup_steps, & &1.done),
            total: length(@setup_steps)
          )}
        </p>
        <ul class="divide-y divide-ink-panel2">
          <li :for={step <- @setup_steps} class="flex items-center justify-between gap-3 py-2">
            <div class="flex items-center gap-2 min-w-0">
              <%= if step.done do %>
                <.icon name="hero-check-circle-solid" class="h-5 w-5 text-basil flex-shrink-0" />
                <span class="text-parchment-dim text-sm truncate">{step.label}</span>
              <% else %>
                <span class="h-5 w-5 rounded-full border border-parchment-dim/40 flex-shrink-0"></span>
                <span class="text-parchment text-sm truncate">{step.label}</span>
              <% end %>
            </div>
            <%= if step.done do %>
              <span class="text-xs text-parchment-dim whitespace-nowrap">{gettext("Done")}</span>
            <% else %>
              <a
                href={step.href}
                class="text-sm font-medium text-paprika hover:text-paprika-soft whitespace-nowrap"
              >
                {step.cta} →
              </a>
            <% end %>
          </li>
        </ul>
      </div>

      <div class="grid grid-cols-1 lg:grid-cols-3 gap-6 mb-6">
        <!-- Today & tomorrow -->
        <section
          id="sessions"
          class="lg:col-span-2 bg-ink-panel border border-ink-panel2 rounded-xl p-5"
        >
          <div class="flex items-center justify-between mb-3">
            <h2 class="text-parchment font-semibold">{gettext("Sessions")}</h2>
            <a href="/nutritionist/appointments" class="text-xs text-paprika hover:text-paprika-soft">
              {gettext("Calendar")} →
            </a>
          </div>
          <%= if @overview.sessions == [] do %>
            <p class="text-parchment-dim text-sm">
              {gettext("No sessions today or tomorrow.")}
            </p>
          <% else %>
            <%= for {day, sessions} <- Enum.chunk_by(@overview.sessions, & &1.day) |> Enum.map(&{hd(&1).day, &1}) do %>
              <h3 class="text-[11px] uppercase tracking-wide font-semibold text-parchment-dim mt-3 mb-1">
                {if day == :today, do: gettext("Today"), else: gettext("Tomorrow")}
              </h3>
              <.data_table
                id={"sessions-#{day}"}
                rows={Enum.map(sessions, & &1.appointment)}
                row_id={&"session-#{&1.id}"}
              >
                <:col :let={appt} label={gettext("Time")} class="w-16">
                  <span class="font-semibold tabular-nums">
                    {MehungryWeb.LocalTime.strftime(appt.scheduled_at, @tz, "%H:%M")}
                  </span>
                </:col>
                <:col :let={appt} label={gettext("Client")}>
                  <span class="font-medium">{person_name(appt, @full_names)}</span>
                </:col>
                <:col :let={appt} label={gettext("Session")}>
                  <span class="text-parchment-dim">
                    {appt.title}<span :if={modality_label(appt)}> · {modality_label(appt)}</span>
                  </span>
                </:col>
                <:action :let={appt}>
                  <a
                    :if={appt.client_id && MapSet.member?(@client_ids, appt.client_id)}
                    href={"/nutritionist/clients/#{appt.client_id}"}
                    class="text-sm text-paprika hover:text-paprika-soft whitespace-nowrap"
                  >
                    {gettext("Open file")}
                  </a>
                </:action>
              </.data_table>
            <% end %>
          <% end %>
          <p class="text-parchment-dim text-xs mt-3">
            {ngettext(
              "%{count} confirmed appointment ahead in total",
              "%{count} confirmed appointments ahead in total",
              @overview.upcoming_count
            )}
          </p>
        </section>

        <!-- Needs your attention -->
        <section id="attention" class="bg-ink-panel border border-ink-panel2 rounded-xl p-5">
          <h2 class="text-parchment font-semibold mb-3">{gettext("Needs your attention")}</h2>
          <%= if attention_empty?(@overview) do %>
            <p class="text-parchment-dim text-sm">{gettext("Nothing is waiting for you.")}</p>
          <% else %>
            <div class="space-y-4">
              <div :if={@overview.requests != []}>
                <a
                  href="/nutritionist/appointments"
                  class="flex items-center justify-between text-sm text-parchment font-medium hover:underline"
                >
                  <span>{gettext("Booking requests to answer")}</span>
                  <.count_pill n={length(@overview.requests)} />
                </a>
                <p
                  :for={req <- Enum.take(@overview.requests, 3)}
                  class="text-parchment-dim text-xs truncate mt-0.5"
                >
                  {person_name(req, @full_names)} · {MehungryWeb.LocalTime.strftime(
                    req.scheduled_at,
                    @tz,
                    "%a %-d %b, %H:%M"
                  )}
                </p>
              </div>

              <div :if={@overview.drafts != []}>
                <p class="flex items-center justify-between text-sm text-parchment font-medium">
                  <span>{gettext("Meal-plan drafts to approve")}</span>
                  <.count_pill n={length(@overview.drafts)} />
                </p>
                <a
                  :for={draft <- @overview.drafts}
                  href={"/nutritionist/clients/#{draft.client_id}?tab=planning"}
                  class="block text-xs text-paprika hover:text-paprika-soft truncate mt-0.5"
                >
                  {user_name(draft.client, @full_names)} · {gettext("week of %{date}",
                    date: MehungryWeb.DateFmt.strftime(draft.start_date, "%-d %b")
                  )}
                </a>
              </div>

              <div :if={@overview.unread != []}>
                <p class="flex items-center justify-between text-sm text-parchment font-medium">
                  <span>{gettext("Unread messages")}</span>
                  <.count_pill n={Enum.sum(Enum.map(@overview.unread, & &1.count))} />
                </p>
                <a
                  :for={%{client: client, count: n} <- @overview.unread}
                  href={"/nutritionist/clients/#{client.id}?tab=messages"}
                  class="block text-xs text-paprika hover:text-paprika-soft truncate mt-0.5"
                >
                  {user_name(client, @full_names)} · {ngettext(
                    "%{count} new message",
                    "%{count} new messages",
                    n
                  )}
                </a>
              </div>

              <div :if={@overview.quiet != []}>
                <p class="text-sm text-parchment font-medium">
                  {gettext("No visit in over a month")}
                </p>
                <a
                  :for={%{client: client, last_visit: last} <- @overview.quiet}
                  href={"/nutritionist/clients/#{client.id}"}
                  class="block text-xs text-paprika hover:text-paprika-soft truncate mt-0.5"
                >
                  {user_name(client, @full_names)} · {if last,
                    do:
                      gettext("last visit %{date}",
                        date: MehungryWeb.DateFmt.strftime(last, "%-d %b")
                      ),
                    else: gettext("no visit yet")}
                </a>
              </div>
            </div>
          <% end %>
        </section>
      </div>

      <!-- Practice at a glance -->
      <div class="grid grid-cols-2 sm:grid-cols-3 gap-3">
        <a href="/nutritionist/clients" class="group rounded-xl">
          <.stat_card
            label={gettext("Active clients")}
            value={@client_count}
            class="group-hover:border-parchment-dim"
          />
        </a>
        <a href="/nutritionist/invitations" class="group rounded-xl">
          <.stat_card
            label={gettext("Pending invitations")}
            value={@pending_invitations_sent}
            class="group-hover:border-parchment-dim"
          />
        </a>
        <a :if={@payments_enabled} href="/nutritionist/payments" class="group rounded-xl">
          <.stat_card
            label={gettext("Net earnings")}
            value={euros(@net_earnings_cents)}
            class="group-hover:border-parchment-dim"
          />
        </a>
      </div>
    </div>
    """
  end

  attr(:n, :integer, required: true)

  defp count_pill(assigns) do
    ~H"""
    <span class="min-w-[1.5rem] text-center px-2 py-0.5 rounded-full bg-ink-panel2 text-parchment text-xs font-semibold tabular-nums">
      {@n}
    </span>
    """
  end

  # In person / online from the appointment itself (P2-09); nil when unknown.
  defp modality_label(appt) do
    case Mehungry.Professionals.Appointment.modality(appt) do
      "in_person" -> gettext("In person")
      "online" -> gettext("Online")
      _ -> nil
    end
  end

  defp attention_empty?(o),
    do: o.requests == [] and o.drafts == [] and o.unread == [] and o.quiet == []

  defp person_name(%{client: %{} = client}, names), do: user_name(client, names)

  defp person_name(%{external_client_name: name}, _names) when is_binary(name) and name != "",
    do: name

  defp person_name(_, _names), do: gettext("Client")

  # The name on the client file, else the account's; never a placeholder address.
  defp user_name(client, names), do: MehungryWeb.ClientNames.name(client, names)
end
