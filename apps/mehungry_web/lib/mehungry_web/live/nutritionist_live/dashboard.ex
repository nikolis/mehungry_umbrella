defmodule MehungryWeb.NutritionistLive.Dashboard do
  use MehungryWeb, :live_view

  alias Mehungry.Professionals
  alias Mehungry.ObanWorkers.NutritionistAgentWorker

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    # Loaded once for the workspace by NutritionistAuthLive.
    profile = socket.assigns.professional_profile
    client_count = Professionals.count_clients(user.id)

    # Both kinds: invitations to existing accounts and invitations to join.
    pending_sent = Professionals.count_pending_invitations(user.id)
    drafted? = Professionals.PlanDrafts.any_for_professional?(user.id)

    setup_steps =
      setup_steps(profile, client_count, pending_sent, %{
        drafted?: drafted?,
        # Only the "draft a plan" step links to a client, and only until done.
        first_client_id:
          if(not drafted? and client_count > 0, do: Professionals.first_client_id(user.id)),
        two_factor?: Mehungry.Accounts.two_factor_enabled?(user)
      })

    socket =
      socket
      |> assign(:profile, profile)
      |> assign(:client_count, client_count)
      # Today's work: sessions, then what is waiting on the nutritionist.
      |> assign(:overview, Professionals.today_overview(user.id, socket.assigns.tz))
      |> assign_client_zones()
      # Links to a client file only for actual clients: someone who merely
      # booked has no file to open ("Client not found").
      |> assign(:client_ids, Professionals.client_ids(user.id))
      # People who booked and have a pending invitation: their session row says
      # so instead of offering the invite again (8-E).
      |> assign(:invited_ids, invited_ids(user.id))
      # The names the nutritionist gave their clients (5-D).
      |> assign(:full_names, Professionals.client_full_names(user.id))
      |> assign(:pending_invitations_sent, pending_sent)
      |> assign(:payments_enabled, Professionals.consultation_payments_enabled?())
      |> assign(:net_earnings_cents, Professionals.net_earnings_cents(user.id))
      |> assign(:setup_steps, setup_steps)
      |> assign_setup_state()
      |> assign_ai_runs()
      |> assign(:page_title, gettext("Today"))

    # AI drafts report on the professional's topic: Today follows them (7-D).
    if connected?(socket),
      do: Phoenix.PubSub.subscribe(Mehungry.PubSub, NutritionistAgentWorker.topic(user.id))

    {:ok, socket}
  end

  # The AI draft runs to show: drafting now, or failed in the last day with no
  # draft stored since (7-D) — the run outlives the page, and a failure used to
  # be visible only on the client's own Plan, if at all.
  defp assign_ai_runs(socket) do
    professional_id = socket.assigns.current_user.id

    runs =
      professional_id
      |> NutritionistAgentWorker.run_statuses()
      |> Enum.map(fn {client_id, status} ->
        %{
          client_id: client_id,
          name: run_name(professional_id, client_id),
          status: if(status == :running, do: :running, else: :failed)
        }
      end)
      |> Enum.sort_by(&{&1.status != :running, &1.name})

    assign(socket, :ai_runs, runs)
  end

  defp run_name(professional_id, client_id) do
    case NutritionistAgentWorker.client_name(professional_id, client_id) do
      "" -> gettext("Client")
      name -> name
    end
  end

  # Any step of a run: re-read where the runs stand (a failure a moment later,
  # once the job row records it).
  @impl true
  def handle_info({:nutritionist_agent, _client_id, {:step, _}}, socket), do: {:noreply, socket}

  def handle_info({:nutritionist_agent, _client_id, {:error, _}}, socket) do
    Process.send_after(self(), :ai_runs_refresh, 1_500)
    {:noreply, socket}
  end

  def handle_info({:nutritionist_agent, _client_id, _event}, socket),
    do: {:noreply, assign_ai_runs(socket)}

  def handle_info(:ai_runs_refresh, socket), do: {:noreply, assign_ai_runs(socket)}

  @impl true
  # Someone who booked but is not a client yet (8-E): invite them from Today,
  # as from their appointment (they are notified and emailed).
  def handle_event("invite_booker", %{"id" => id}, socket) do
    professional_id = socket.assigns.current_user.id

    message =
      with {client_id, ""} <- Integer.parse(to_string(id)),
           true <- Professionals.booked_by?(professional_id, client_id) do
        case Professionals.invite_client_by_id(professional_id, client_id) do
          {:ok, _} ->
            {:info, gettext("Invitation sent — they become your client once they accept.")}

          {:error, :already_invited} ->
            {:info, gettext("You have already invited them.")}

          {:error, :already_client} ->
            {:info, gettext("They are already your client.")}

          _ ->
            {:error, gettext("Could not send the invitation. Please try again.")}
        end
      else
        _ -> {:error, gettext("Could not send the invitation. Please try again.")}
      end

    {:noreply,
     socket
     |> assign(:overview, Professionals.today_overview(professional_id, socket.assigns.tz))
     |> assign_client_zones()
     |> assign(:client_ids, Professionals.client_ids(professional_id))
     |> assign(:invited_ids, invited_ids(professional_id))
     |> put_flash(elem(message, 0), elem(message, 1))}
  end

  def handle_event("hide_setup", _params, socket) do
    case Professionals.hide_setup_checklist(socket.assigns.current_user.id) do
      {:ok, profile} -> {:noreply, socket |> assign(:profile, profile) |> assign_setup_state()}
      {:error, _} -> {:noreply, socket}
    end
  end

  # The card shows in full while there is real setting up left; once hidden, or
  # with at most one step to go, it is one line that opens on a tap (5-E).
  defp assign_setup_state(socket) do
    steps = socket.assigns.setup_steps
    left = Enum.reject(steps, & &1.done)
    hidden? = match?(%{setup_hidden_at: %DateTime{}}, socket.assigns.profile)

    socket
    |> assign(:setup_complete?, left == [])
    |> assign(:setup_collapsed?, hidden? or length(left) <= 1)
    |> assign(:next_step, List.first(left))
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
        cta: gettext("Set up"),
        tutorial: :profile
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
        href: "/nutritionist/availability",
        cta: gettext("Set timezone"),
        tutorial: :availability
      },
      %{
        label: gettext("Add or invite your first client"),
        done: client_count > 0 or pending_invitations_sent > 0,
        href: "/nutritionist/clients",
        cta: gettext("Add client"),
        tutorial: :invite
      },
      # The advertised feature: an AI draft of a client's week, which waits for
      # approval. It lives on the client's Planning tab, so the step opens the
      # first client's file there — or the client list when there is none yet.
      %{
        label: gettext("Draft a client's week with AI"),
        done: draft.drafted?,
        href: draft_step_href(draft.first_client_id),
        cta: gettext("Draft"),
        tutorial: :ai_draft
      },
      # Last and optional (D-9): a second step at login protects the client
      # health records this account opens. Nobody is forced to turn it on.
      %{
        label: gettext("Turn on two-step login"),
        done: draft.two_factor?,
        href: "/users/settings#two-factor",
        cta: gettext("Turn on")
      }
    ]
  end

  defp draft_step_href(nil), do: "/nutritionist/clients"
  defp draft_step_href(client_id), do: "/nutritionist/clients/#{client_id}/plan"

  defp euros(cents), do: MehungryWeb.NumFmt.euros(cents)

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-6xl">
      <.page_header
        title={gettext("Today")}
        subtitle={MehungryWeb.DateFmt.strftime(@overview.today, "%A %-d %B %Y")}
      >
        <:actions>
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
        </:actions>
      </.page_header>

      <!-- Activation checklist (until the practice is fully set up). One line
           once hidden or nearly done (5-E); it opens on a tap. -->
      <details
        :if={not @setup_complete?}
        id="setup-checklist"
        open={not @setup_collapsed?}
        class="group bg-ink-panel border border-ink-panel2 rounded-xl mb-6"
      >
        <summary class="flex items-center justify-between gap-3 p-4 cursor-pointer list-none [&::-webkit-details-marker]:hidden">
          <span class="min-w-0">
            <span class="text-parchment font-medium">{gettext("Set up your practice")}</span>
            <span class="text-parchment-dim text-sm">
              · {gettext("%{done} of %{total} done",
                done: Enum.count(@setup_steps, & &1.done),
                total: length(@setup_steps)
              )}
            </span>
          </span>
          <span class="flex items-center gap-3 flex-shrink-0">
            <a
              :if={@setup_collapsed? && @next_step}
              id="setup-next-step"
              href={@next_step.href}
              class="hidden sm:inline text-sm font-medium text-paprika hover:text-paprika-soft whitespace-nowrap"
            >
              {@next_step.cta} →
            </a>
            <.icon
              name="hero-chevron-down"
              class="h-4 w-4 text-parchment-dim transition-transform group-open:rotate-180"
            />
          </span>
        </summary>
        <div class="px-4 pb-4">
          <ul class="divide-y divide-ink-panel2">
            <li :for={step <- @setup_steps} class="flex items-center justify-between gap-3 py-2">
              <div class="flex items-center gap-2 min-w-0">
                <%= if step.done do %>
                  <.icon name="hero-check-circle-solid" class="h-5 w-5 text-basil flex-shrink-0" />
                  <span class="text-parchment-dim text-sm">{step.label}</span>
                <% else %>
                  <span class="h-5 w-5 rounded-full border border-parchment-dim/40 flex-shrink-0"></span>
                  <span class="text-parchment text-sm">{step.label}</span>
                <% end %>
              </div>
              <%= if step.done do %>
                <span class="text-xs text-parchment-dim whitespace-nowrap">{gettext("Done")}</span>
              <% else %>
                <div class="flex items-center gap-3 whitespace-nowrap">
                  <%!-- The step's video tutorial (`MehungryWeb.Tutorials`). --%>
                  <a
                    :if={
                      video =
                        step[:tutorial] &&
                          MehungryWeb.Tutorials.get(step.tutorial, assigns[:current_language] || "en")
                    }
                    href={video.url}
                    target="_blank"
                    rel="noopener"
                    title={video.title}
                    class="inline-flex items-center gap-1 text-xs text-parchment-dim hover:text-parchment"
                  >
                    <.icon name="hero-play-circle" class="h-4 w-4" />
                    {gettext("Watch how")}
                  </a>
                  <a
                    href={step.href}
                    class="text-sm font-medium text-paprika hover:text-paprika-soft"
                  >
                    {step.cta} →
                  </a>
                </div>
              <% end %>
            </li>
          </ul>
          <button
            :if={@profile && is_nil(@profile.setup_hidden_at)}
            id="hide-setup"
            type="button"
            phx-click="hide_setup"
            class="mt-2 text-xs text-parchment-dim hover:text-parchment underline underline-offset-2"
          >
            {gettext("Hide for now")}
          </button>
        </div>
      </details>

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
              <h3 class="text-xs uppercase tracking-wide font-semibold text-parchment-dim mt-3 mb-1">
                {if day == :today, do: gettext("Today"), else: gettext("Tomorrow")}
              </h3>
              <ul id={"sessions-#{day}"} class="divide-y divide-ink-panel2">
                <li
                  :for={%{appointment: appt} <- sessions}
                  id={"session-#{appt.id}"}
                  class="flex flex-wrap items-start gap-x-3 gap-y-1.5 py-2.5"
                >
                  <span class="w-12 pt-0.5 font-semibold tabular-nums text-parchment">
                    {MehungryWeb.LocalTime.strftime(appt.scheduled_at, @tz, "%H:%M")}
                  </span>
                  <div class="min-w-0 flex-1">
                    <p class="font-medium text-parchment truncate">
                      {person_name(appt, @full_names)}
                    </p>
                    <p class="text-parchment-dim text-sm truncate">
                      {MehungryWeb.SessionTitle.for_professional(appt, person_name(appt, @full_names))}<span :if={
                        modality_label(appt)
                      }> · {modality_label(appt)}</span>
                    </p>
                    <p
                      :if={
                        MehungryWeb.ClientClock.note(
                          appt.scheduled_at,
                          @tz,
                          @client_zones[appt.client_id]
                        )
                      }
                      class="text-xs text-parchment-dim"
                    >
                      {MehungryWeb.ClientClock.note(
                        appt.scheduled_at,
                        @tz,
                        @client_zones[appt.client_id]
                      )}
                    </p>
                  </div>
                  <div class="w-full sm:w-auto pl-[3.75rem] sm:pl-0 flex flex-wrap gap-x-4 gap-y-1 text-sm">
                    <a
                      :if={client?(appt, @client_ids)}
                      href={"/nutritionist/clients/#{appt.client_id}"}
                      class="text-paprika hover:text-paprika-soft whitespace-nowrap"
                    >
                      {gettext("Open file")}
                    </a>
                    <a
                      :if={day == :today and client?(appt, @client_ids)}
                      href={"/nutritionist/clients/#{appt.client_id}?tab=record&log_visit=#{appt.id}"}
                      class="text-paprika hover:text-paprika-soft whitespace-nowrap"
                    >
                      {gettext("Log visit")}
                    </a>
                    <%= if booker?(appt, @client_ids) do %>
                      <span
                        :if={MapSet.member?(@invited_ids, appt.client_id)}
                        class="inline-flex items-center gap-1 text-parchment-dim whitespace-nowrap"
                      >
                        <.icon name="hero-clock" class="h-4 w-4" />{gettext("Invitation sent")}
                      </span>
                      <button
                        :if={!MapSet.member?(@invited_ids, appt.client_id)}
                        type="button"
                        id={"invite-booker-#{appt.id}"}
                        phx-click="invite_booker"
                        phx-value-id={appt.client_id}
                        class="text-paprika hover:text-paprika-soft font-medium whitespace-nowrap"
                      >
                        {gettext("Invite as client")}
                      </button>
                    <% end %>
                    <a
                      :if={meeting_url(appt)}
                      href={meeting_url(appt)}
                      target="_blank"
                      rel="noopener noreferrer"
                      class="inline-flex items-center gap-1 text-paprika hover:text-paprika-soft whitespace-nowrap"
                    >
                      <.icon name="hero-video-camera" class="h-4 w-4" /> {gettext("Join call")}
                    </a>
                  </div>
                </li>
              </ul>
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
          <%= if attention_empty?(@overview, @ai_runs) do %>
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

              <div :if={@ai_runs != []} id="ai-runs">
                <p class="text-sm text-parchment font-medium">{gettext("AI drafts")}</p>
                <a
                  :for={run <- @ai_runs}
                  id={"ai-run-#{run.client_id}"}
                  href={"/nutritionist/clients/#{run.client_id}/plan"}
                  class={[
                    "flex items-start gap-1.5 text-xs mt-0.5 hover:underline",
                    if(run.status == :failed, do: "text-status-crit", else: "text-parchment-dim")
                  ]}
                >
                  <%= if run.status == :running do %>
                    <.icon
                      name="hero-arrow-path"
                      class="w-3.5 h-3.5 mt-px shrink-0 animate-spin motion-reduce:animate-none"
                    />
                    {gettext("Drafting %{name}'s week…", name: run.name)}
                  <% else %>
                    <.icon name="hero-exclamation-triangle" class="w-3.5 h-3.5 mt-px shrink-0" />
                    {gettext("%{name}'s draft didn't finish — open the plan", name: run.name)}
                  <% end %>
                </a>
              </div>

              <div :if={@overview.drafts != []}>
                <p class="flex items-center justify-between text-sm text-parchment font-medium">
                  <span>{gettext("Meal-plan drafts to approve")}</span>
                  <.count_pill n={length(@overview.drafts)} />
                </p>
                <a
                  :for={draft <- @overview.drafts}
                  href={"/nutritionist/clients/#{draft.client_id}/plan/#{Date.to_iso8601(Date.beginning_of_week(draft.start_date))}"}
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

              <div :if={@overview.bookers != []} id="bookers">
                <p class="text-sm text-parchment font-medium">
                  {gettext("Booked, not yet your client")}
                </p>
                <p class="text-xs text-parchment-dim">
                  {gettext("Invite them to open a file, message them and plan their meals.")}
                </p>
                <div
                  :for={%{client: client, appointment: appt} <- @overview.bookers}
                  id={"booker-#{client.id}"}
                  class="flex items-center justify-between gap-2 text-xs mt-1"
                >
                  <span class="truncate text-parchment-dim">
                    {user_name(client, @full_names)} · {MehungryWeb.LocalTime.strftime(
                      appt.scheduled_at,
                      @tz,
                      "%-d %b"
                    )}
                  </span>
                  <button
                    type="button"
                    phx-click="invite_booker"
                    phx-value-id={client.id}
                    class="shrink-0 text-paprika hover:text-paprika-soft font-medium"
                  >
                    {gettext("Invite as client")}
                  </button>
                </div>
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

  defp invited_ids(professional_id),
    do: Professionals.pending_invited_client_ids(professional_id)

  # A booker with an account who is not a client: offer the invitation (8-E).
  defp booker?(%{client_id: id}, client_ids) when is_integer(id),
    do: not MapSet.member?(client_ids, id)

  defp booker?(_appt, _client_ids), do: false

  # Only actual clients have a file to open or a visit to log; someone who
  # merely booked does not ("Client not found").
  defp client?(%{client_id: id}, client_ids) when is_integer(id),
    do: MapSet.member?(client_ids, id)

  defp client?(_appt, _client_ids), do: false

  defp meeting_url(%{meeting_url: "http" <> _ = url}), do: url
  defp meeting_url(_appt), do: nil

  defp attention_empty?(o, ai_runs),
    do:
      o.requests == [] and o.drafts == [] and o.unread == [] and o.quiet == [] and
        o.bookers == [] and ai_runs == []

  defp person_name(%{client: %{} = client}, names), do: user_name(client, names)

  defp person_name(%{external_client_name: name}, _names) when is_binary(name) and name != "",
    do: name

  defp person_name(_, _names), do: gettext("Client")

  # The name on the client file, else the account's; never a placeholder address.
  defp user_name(client, names), do: MehungryWeb.ClientNames.name(client, names)

  # The clients' own zones (10-D), for the sessions listed.
  defp assign_client_zones(socket) do
    ids =
      for %{appointment: %{client_id: id}} <- socket.assigns.overview.sessions,
          not is_nil(id),
          do: id

    assign(socket, :client_zones, Professionals.client_zones(ids))
  end
end
