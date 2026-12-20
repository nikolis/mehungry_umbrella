defmodule MehungryWeb.NutritionistLive.ClientView do
  @moduledoc """
  "View as client" (worklist 8-E): what the client sees on their "Your
  nutritionist" page — this week's plan card (the same
  `MehungryWeb.ClientPlanWeek` component their hub renders), the questionnaire
  card (`MehungryWeb.ClientQuestionnaireCard`), their next appointments and
  the latest messages (9-D) — and, for a client with no login yet, that they
  see nothing.
  """
  use MehungryWeb, :live_view

  alias Mehungry.{Accounts, Professionals}
  alias Mehungry.Professionals.PlanDrafts

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    professional_id = socket.assigns.current_user.id

    with {client_id, ""} <- Integer.parse(id),
         %{} <- Professionals.get_assignment(professional_id, client_id) do
      # The file's access log (D-8); once per clock hour.
      Professionals.log_client_access(professional_id, client_id, "opened")

      client = Accounts.get_user!(client_id)
      record = Professionals.get_client_record_by_user(professional_id, client_id)
      today = MehungryWeb.LocalTime.today(socket.assigns[:tz])
      monday = Date.beginning_of_week(today)
      now = NaiveDateTime.utc_now()

      upcoming =
        client_id
        |> Professionals.list_appointments_for_client()
        |> Enum.filter(fn a ->
          a.professional_id == professional_id and a.status in ["accepted", "requested"] and
            NaiveDateTime.compare(a.scheduled_at, now) == :gt
        end)
        |> Enum.sort_by(& &1.scheduled_at, NaiveDateTime)
        |> Enum.take(3)

      {:ok,
       socket
       |> assign(:client_id, client_id)
       # A client with no name is "the client" here, not their email (9-F).
       |> assign(
         :client_name,
         MehungryWeb.ClientNames.name_or(client, record, gettext("the client"))
       )
       |> assign(:reach, PlanDrafts.client_reach(client))
       |> assign(:today, today)
       |> assign(
         :plan,
         MehungryWeb.ClientPlanWeek.load(
           professional_id,
           client_id,
           monday,
           Gettext.get_locale(MehungryWeb.Gettext)
         )
       )
       |> assign(:monday, monday)
       # A sent next week shows on the client's page too (9-E).
       |> assign(
         :next_plan,
         if(PlanDrafts.delivery(professional_id, client_id, Date.add(monday, 7)),
           do:
             MehungryWeb.ClientPlanWeek.load(
               professional_id,
               client_id,
               Date.add(monday, 7),
               Gettext.get_locale(MehungryWeb.Gettext)
             )
         )
       )
       |> assign(:upcoming, upcoming)
       # The client's clock (10-D), as on their hub: from their profile's
       # country, else the practice's.
       |> assign(:client_tz, client_tz(client, socket.assigns[:tz]))
       |> assign(:questionnaire, Professionals.questionnaire_status(professional_id, client_id))
       |> assign(
         :messages,
         professional_id |> Professionals.list_messages(client_id) |> Enum.take(-3)
       )
       |> assign(:professional_id, professional_id)
       |> assign(:page_title, gettext("View as client"))}
    else
      _ ->
        {:ok,
         socket
         |> put_flash(:error, gettext("Client not found."))
         |> push_navigate(to: ~p"/nutritionist/clients")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-3xl">
      <MehungryWeb.NutritionistNav.breadcrumbs items={[
        {gettext("Clients"), ~p"/nutritionist/clients"},
        {@client_name, ~p"/nutritionist/clients/#{@client_id}"},
        {gettext("View as client"), nil}
      ]} />

      <p
        id="client-view-intro"
        class="mt-3 mb-6 rounded-lg border border-ink-panel2 bg-ink-panel2/40 px-3 py-2 text-sm text-parchment-dim"
      >
        <.icon name="hero-eye" class="w-4 h-4 inline" />
        {gettext(
          "What %{name} sees at the top of their “Your nutritionist” page, under your name. Their calendar shows the same meals, marked as from you.",
          name: @client_name
        )}
      </p>

      <p
        :if={@reach == :no_login}
        id="client-view-no-login"
        class="mb-6 rounded-lg border border-status-warn/50 px-3 py-2 text-sm text-parchment"
      >
        <.icon name="hero-eye-slash" class="w-4 h-4 inline text-status-warn" />
        {gettext(
          "%{name} has no login yet, so they see none of this. Until they connect, the plan reaches them as a PDF.",
          name: @client_name
        )}
      </p>

      <div class={@reach == :no_login && "opacity-60"}>
        <MehungryWeb.ClientPlanWeek.card
          :if={@plan}
          plan={@plan}
          today={@today}
          pdf_href={
            ~p"/nutritionist/clients/#{@client_id}/plan/print?#{[week: Date.to_iso8601(@monday)]}"
          }
        />
        <MehungryWeb.ClientPlanWeek.card
          :if={@next_plan}
          id="client-plan-next-week"
          plan={@next_plan}
          today={@today}
          pdf_href={
            ~p"/nutritionist/clients/#{@client_id}/plan/print?#{[week: Date.to_iso8601(Date.add(@monday, 7))]}"
          }
        />
        <p
          :if={is_nil(@plan)}
          id="client-view-no-plan"
          class="mb-10 rounded-xl border border-dashed border-ink-panel2 px-5 py-4 text-sm text-parchment-dim"
        >
          {gettext(
            "Nothing is planned for this week yet, so %{name} sees no plan here.",
            name: @client_name
          )}
          <.link
            navigate={~p"/nutritionist/clients/#{@client_id}/plan"}
            class="ml-1 text-paprika underline"
          >
            {gettext("Open the plan")}
          </.link>
        </p>

        <MehungryWeb.ClientQuestionnaireCard.card
          :if={@questionnaire}
          questionnaire={@questionnaire}
        />

        <section id="client-view-appointments" class="mb-10">
          <h2 class="text-xl font-display font-bold text-parchment mb-3">
            {gettext("Upcoming appointments")}
          </h2>
          <p :if={@upcoming == []} class="text-sm text-parchment-dim">
            {gettext("No upcoming appointments.")}
          </p>
          <ul :if={@upcoming != []} class="space-y-2">
            <li
              :for={appt <- @upcoming}
              class="rounded-xl border border-ink-panel2 bg-ink-panel px-4 py-3 text-sm text-parchment"
            >
              {MehungryWeb.LocalTime.strftime_zoned(
                appt.scheduled_at,
                @client_tz,
                "%A %-d %B, %H:%M"
              )}
              <span :if={appt.modality == "online"} class="ml-1 text-xs text-basil">
                · {gettext("Online")}
              </span>
              <span :if={appt.status == "requested"} class="ml-1 text-xs text-parchment-dim">
                · {gettext("waiting for you to accept")}
              </span>
            </li>
          </ul>
        </section>

        <section id="client-view-messages">
          <h2 class="text-xl font-display font-bold text-parchment mb-3">
            {gettext("Messages")}
          </h2>
          <p :if={@messages == []} class="text-sm text-parchment-dim">
            {gettext("No messages yet.")}
          </p>
          <ul :if={@messages != []} class="space-y-2">
            <li
              :for={m <- @messages}
              class={[
                "rounded-xl px-4 py-2 text-sm",
                if(m.sender_user_id == @professional_id,
                  do: "bg-ink-panel2 text-parchment",
                  else: "border border-ink-panel2 text-parchment"
                )
              ]}
            >
              <p class="text-xs text-parchment-dim">
                {if m.sender_user_id == @professional_id,
                  do: gettext("You"),
                  else: @client_name} · {MehungryWeb.LocalTime.strftime(
                  m.inserted_at,
                  @client_tz,
                  "%-d %b, %H:%M"
                )}
              </p>
              <p class="whitespace-pre-line break-words">{m.body}</p>
            </li>
          </ul>
          <.link
            navigate={~p"/nutritionist/messages"}
            class="mt-2 inline-block text-sm text-paprika underline"
          >
            {gettext("Open messages")}
          </.link>
        </section>
      </div>
    </div>
    """
  end

  defp client_tz(client, practice_tz) do
    profile = Accounts.get_user_profile_by_user_id(client.id)
    Mehungry.Time.country_zone(profile && profile.country) || practice_tz
  end
end
