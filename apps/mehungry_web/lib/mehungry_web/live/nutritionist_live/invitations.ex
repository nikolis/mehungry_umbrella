defmodule MehungryWeb.NutritionistLive.Invitations do
  use MehungryWeb, :live_view

  alias Mehungry.Onboarding
  alias Mehungry.Professionals

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    invitations = Professionals.list_sent_invitations(user.id)

    socket =
      socket
      |> assign(:invitations, invitations)
      |> assign(:join_invitations, Professionals.list_join_invitations(user.id))
      |> assign(:page_title, gettext("Invitations"))
      |> assign(:invite_email, "")
      |> assign(:invite_message, "")
      |> assign(:invite_error, nil)
      |> assign(:search_query, "")
      |> assign(:search_results, [])
      # The questionnaire can go with an invitation only when there is one (D-6).
      |> assign(:has_questionnaire?, Onboarding.list_client_questions(user.id) != [])

    {:ok, socket}
  end

  @impl true
  def handle_event("search_users", %{"query" => query}, socket) do
    professional_id = socket.assigns.current_user.id
    results = Professionals.search_invitable_users(professional_id, query)

    {:noreply,
     socket
     |> assign(:search_query, query)
     |> assign(:search_results, results)}
  end

  @impl true
  def handle_event("invite_user", %{"id" => id} = params, socket) do
    professional_id = socket.assigns.current_user.id
    questionnaire? = params["questionnaire"] == "true"

    with {client_id, ""} <- Integer.parse(to_string(id)),
         {:ok, _invitation} <-
           Professionals.invite_client_by_id(professional_id, client_id, nil,
             questionnaire: questionnaire?
           ) do
      results = Professionals.search_invitable_users(professional_id, socket.assigns.search_query)

      {:noreply,
       socket
       |> refresh_invitations(professional_id)
       |> assign(:search_results, results)
       |> put_flash(
         :info,
         if(questionnaire?,
           do: gettext("Invitation and questionnaire sent."),
           else: gettext("Invitation sent.")
         )
       )}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, invite_error_message(reason))}
      _ -> {:noreply, socket}
    end
  end

  # One path whether or not the address has an account, and the same answer
  # either way — the invite box must not tell anyone who is on the platform.
  @impl true
  def handle_event(
        "invite_client",
        %{"email" => email, "message" => message} = params,
        socket
      ) do
    professional_id = socket.assigns.current_user.id
    trimmed = String.trim(email)
    # Which of the two buttons sent the form.
    questionnaire? = params["with_questionnaire"] == "true"

    case Professionals.invite_by_email(professional_id, trimmed, message, &claim_url/1,
           questionnaire: questionnaire?
         ) do
      {:ok, :sent} ->
        {:noreply,
         socket
         |> refresh_invitations(professional_id)
         |> assign(:invite_email, "")
         |> assign(:invite_message, "")
         |> assign(:invite_error, nil)
         |> put_flash(
           :info,
           if(questionnaire?,
             do: gettext("Invitation and questionnaire sent to %{email}.", email: trimmed),
             else: gettext("Invitation sent to %{email}.", email: trimmed)
           )
         )}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:invite_email, trimmed)
         |> assign(:invite_message, message)
         |> assign(:invite_error, invite_error_message(reason))}
    end
  end

  @impl true
  def handle_event("revoke_invitation", %{"id" => id}, socket) do
    professional_id = socket.assigns.current_user.id

    with {invitation_id, ""} <- Integer.parse(to_string(id)),
         result <- Professionals.revoke_invitation(invitation_id, professional_id) do
      revoke_result(result, socket, professional_id)
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Could not revoke invitation."))}
    end
  end

  defp revoke_result(result, socket, professional_id) do
    case result do
      {:ok, _} ->
        invitations = Professionals.list_sent_invitations(professional_id)

        {:noreply,
         socket
         |> assign(:invitations, invitations)
         |> put_flash(:info, gettext("Invitation revoked."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not revoke invitation."))}
    end
  end

  defp refresh_invitations(socket, professional_id) do
    socket
    |> assign(:invitations, Professionals.list_sent_invitations(professional_id))
    |> assign(:join_invitations, Professionals.list_join_invitations(professional_id))
  end

  defp claim_url(token), do: MehungryWeb.Endpoint.url() <> "/claim/" <> token

  defp invite_error_message(:invalid_email), do: gettext("Enter a valid email address.")

  defp invite_error_message(:email_failed),
    do:
      gettext(
        "We couldn't send the email. You can send them their link from their client file instead."
      )

  defp invite_error_message(:already_invited),
    do: gettext("You already have a pending invitation to this user.")

  defp invite_error_message(:already_client), do: gettext("This user is already your client.")
  defp invite_error_message(:self_invite), do: gettext("You can't invite yourself.")
  defp invite_error_message(_), do: gettext("Could not send invitation. Please try again.")

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-3xl">
      <.page_header
        title={gettext("Invitations")}
        breadcrumbs={[{gettext("Clients"), ~p"/nutritionist/clients"}, {gettext("Invitations"), nil}]}
      />

      <!-- The client app link, for the nutritionist to pass on -->
      <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-6 mb-8">
        <h2 class="text-parchment font-semibold mb-1">
          {gettext("Share the app")}
        </h2>
        <p class="text-parchment-dim text-sm mb-3">
          {gettext(
            "Your clients can follow your plan from their phone. Send them the link once they have created their account."
          )}
        </p>
        <div class="flex gap-2">
          <span class="flex-none self-center w-16 text-sm text-parchment-dim">Android</span>
          <input
            type="text"
            id="android-app-link"
            aria-label={gettext("Android app link")}
            readonly
            value={MehungryWeb.AppLinks.android_url("nutritionist_share")}
            class="flex-1 min-w-0 bg-ink-panel2 border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm"
          />
          <button
            type="button"
            id="copy-android-app-link"
            phx-hook="Copy"
            data-to="#android-app-link"
            data-copied-label={gettext("Copied!")}
            class="px-3 py-2 rounded-lg border border-ink-panel2 text-parchment hover:bg-ink-panel2 text-sm transition"
          >
            <span>{gettext("Copy")}</span>
          </button>
        </div>
        <div class="mt-2 flex gap-2">
          <span class="flex-none self-center w-16 text-sm text-parchment-dim">iPhone</span>
          <input
            type="text"
            id="ios-app-link"
            aria-label={gettext("iPhone app link")}
            readonly
            value={MehungryWeb.AppLinks.ios_url("nutritionist_share")}
            class="flex-1 min-w-0 bg-ink-panel2 border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm"
          />
          <button
            type="button"
            id="copy-ios-app-link"
            phx-hook="Copy"
            data-to="#ios-app-link"
            data-copied-label={gettext("Copied!")}
            class="px-3 py-2 rounded-lg border border-ink-panel2 text-parchment hover:bg-ink-panel2 text-sm transition"
          >
            <span>{gettext("Copy")}</span>
          </button>
        </div>
      </div>

      <!-- Invite form -->
      <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-6 mb-8">
        <h2 class="text-parchment font-semibold mb-4">{gettext("Invite a client")}</h2>

        <!-- Search existing users -->
        <div>
          <label for="invite-user-query" class="block text-sm text-parchment-dim mb-1">
            {gettext("People who booked with you")}
          </label>
          <form id="user-search-form" phx-change="search_users" phx-submit="search_users">
            <input
              type="text"
              id="invite-user-query"
              name="query"
              aria-describedby="invite-user-query-help"
              value={@search_query}
              phx-debounce="250"
              autocomplete="off"
              placeholder={gettext("Search by name…")}
              class="w-full bg-ink-panel2 border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm focus:outline-none focus:border-paprika"
            />
          </form>
          <p id="invite-user-query-help" class="text-parchment-dim text-xs mt-1">
            {gettext(
              "Someone who booked an appointment with you but whose email you don't know — for example, they signed in with Facebook or Google."
            )}
          </p>

          <%= cond do %>
            <% String.trim(@search_query) == "" -> %>
            <% @search_results == [] -> %>
              <p class="text-parchment-dim text-sm mt-3">
                {gettext("Nobody who booked with you matches that name.")}
              </p>
            <% true -> %>
              <ul class="mt-3 space-y-2">
                <%= for %{user: user, status: status} <- @search_results do %>
                  <li class="flex items-center justify-between gap-3 bg-ink-panel2 rounded-lg px-3 py-2">
                    <div class="flex items-center gap-3 min-w-0">
                      <%= if user.profile_pic do %>
                        <img
                          src={user.profile_pic}
                          alt=""
                          class="w-8 h-8 rounded-full object-cover flex-shrink-0"
                        />
                      <% else %>
                        <div class="w-8 h-8 rounded-full bg-ink-panel flex-shrink-0 flex items-center justify-center text-parchment-dim text-xs">
                          {MehungryWeb.CoreComponents.initial(user.name, user.email)}
                        </div>
                      <% end %>
                      <div class="min-w-0">
                        <p class="text-parchment text-sm font-medium truncate">
                          {user.name || gettext("Unknown")}
                        </p>
                        <%= if user.user_profile && user.user_profile.alias && user.user_profile.alias != user.name do %>
                          <p class="text-parchment-dim text-xs truncate">{user.user_profile.alias}</p>
                        <% end %>
                      </div>
                    </div>
                    <%= case status do %>
                      <% :invitable -> %>
                        <div class="flex flex-wrap justify-end gap-2 flex-shrink-0">
                          <.action
                            :if={@has_questionnaire?}
                            variant={:primary}
                            size={:sm}
                            type="button"
                            phx-click="invite_user"
                            phx-value-id={user.id}
                            phx-value-questionnaire="true"
                          >
                            {gettext("Invite + questionnaire")}
                          </.action>
                          <.action
                            variant={:secondary}
                            size={:sm}
                            type="button"
                            phx-click="invite_user"
                            phx-value-id={user.id}
                          >
                            {gettext("Invite")}
                          </.action>
                        </div>
                      <% :invited -> %>
                        <span class="text-xs text-yellow-400 flex-shrink-0">{gettext("Invited")}</span>
                      <% :client -> %>
                        <span class="text-xs text-green-400 flex-shrink-0">{gettext("Client")}</span>
                    <% end %>
                  </li>
                <% end %>
              </ul>
          <% end %>
        </div>

        <div class="flex items-center gap-3 my-5">
          <div class="flex-1 h-px bg-ink-panel2"></div>
          <span class="text-parchment-dim text-xs uppercase tracking-wide">{gettext(
            "or invite by email"
          )}</span>
          <div class="flex-1 h-px bg-ink-panel2"></div>
        </div>

        <form phx-submit="invite_client" class="space-y-3">
          <div>
            <label for="invite-email" class="block text-sm text-parchment-dim mb-1">
              {gettext("Client email address")}
            </label>
            <input
              type="email"
              id="invite-email"
              name="email"
              value={@invite_email}
              required
              placeholder="client@example.com"
              class="w-full bg-ink-panel2 border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm focus:outline-none focus:border-paprika"
            />
          </div>
          <div>
            <label for="invite-message" class="block text-sm text-parchment-dim mb-1">
              {gettext("Personal message (optional)")}
            </label>
            <textarea
              id="invite-message"
              name="message"
              rows="2"
              placeholder={gettext("Hi! I'd like to be your nutrition coach...")}
              class="w-full bg-ink-panel2 border border-ink-panel2 rounded-lg px-3 py-2 text-parchment text-sm focus:outline-none focus:border-paprika"
            >{@invite_message}</textarea>
          </div>
          <%= if @invite_error do %>
            <p class="text-status-crit text-sm">{@invite_error}</p>
          <% end %>
          <p class="text-parchment-dim text-xs">
            {gettext(
              "If they already use m3hungry they get your invitation; if not, an invitation to join that connects them to you when they sign up."
            )}
          </p>
          <%= if @has_questionnaire? do %>
            <p id="invite-questionnaire-help" class="text-parchment-dim text-xs">
              {gettext(
                "With the questionnaire: after they accept they are taken straight to your questions, after giving their consent."
              )}
            </p>
            <%!-- The first submit is the one Enter sends. --%>
            <div class="flex flex-wrap gap-2">
              <.action
                variant={:primary}
                size={:sm}
                type="submit"
                name="with_questionnaire"
                value="true"
              >
                {gettext("Invite and send questionnaire")}
              </.action>
              <.action variant={:secondary} size={:sm} type="submit">
                {gettext("Send invitation")}
              </.action>
            </div>
          <% else %>
            <.action variant={:primary} size={:sm} type="submit">
              {gettext("Send invitation")}
            </.action>
          <% end %>
        </form>
      </div>

      <!-- Sent invitations -->
      <h2 class="text-parchment font-semibold mb-3">{gettext("Sent Invitations")}</h2>

      <%= if @invitations == [] and @join_invitations == [] do %>
        <p class="text-parchment-dim text-sm">{gettext("No invitations sent yet.")}</p>
      <% else %>
        <div class="space-y-3">
          <%!-- Invitations to join: the person had no account yet. --%>
          <div
            :for={join <- @join_invitations}
            class="bg-ink-panel border border-ink-panel2 rounded-xl p-4"
          >
            <p class="text-parchment text-sm font-medium">{join.email}</p>
            <div class="flex flex-wrap items-center gap-2 mt-1">
              <%= if Mehungry.Accounts.managed_unclaimed?(join.client) do %>
                <span class="text-xs px-2 py-0.5 rounded-full font-medium bg-yellow-500/20 text-yellow-400">
                  {gettext("Waiting for them to join")}
                </span>
              <% else %>
                <span class="text-xs px-2 py-0.5 rounded-full font-medium bg-green-500/20 text-green-400">
                  {gettext("Joined")}
                </span>
              <% end %>
              <.status_badge
                :if={join.questionnaire_requested_at}
                icon="hero-clipboard-document-list"
              >
                {gettext("With questionnaire")}
              </.status_badge>
              <span class="text-parchment-dim text-xs">
                {MehungryWeb.DateFmt.strftime(join.inserted_at, "%b %d, %Y")}
              </span>
            </div>
          </div>
          <%= for inv <- @invitations do %>
            <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-4 flex items-center justify-between">
              <div>
                <p class="text-parchment text-sm font-medium">
                  {if inv.client && inv.client.name, do: inv.client.name, else: gettext("Unknown")}
                </p>
                <div class="flex flex-wrap items-center gap-2 mt-1">
                  <.status_badge
                    tone={invitation_tone(inv.status)}
                    icon={invitation_icon(inv.status)}
                  >
                    {invitation_status_label(inv.status)}
                  </.status_badge>
                  <.status_badge
                    :if={inv.questionnaire_requested_at}
                    icon="hero-clipboard-document-list"
                  >
                    {gettext("With questionnaire")}
                  </.status_badge>
                  <span class="text-parchment-dim text-xs">
                    {MehungryWeb.DateFmt.strftime(inv.inserted_at, "%b %d, %Y")}
                  </span>
                </div>
              </div>
              <%= if inv.status == "pending" do %>
                <button
                  phx-click="revoke_invitation"
                  phx-value-id={inv.id}
                  data-confirm={gettext("Revoke this invitation?")}
                  class="text-xs text-red-400 hover:text-red-300"
                >
                  {gettext("Revoke")}
                </button>
              <% end %>
            </div>
          <% end %>
        </div>
      <% end %>
    </div>
    """
  end

  # An invitation's state by icon and word (worklist 3-C 11).
  defp invitation_tone("accepted"), do: :ok
  defp invitation_tone("declined"), do: :crit
  defp invitation_tone("pending"), do: :warn
  defp invitation_tone(_), do: :neutral

  defp invitation_icon("accepted"), do: "hero-check-circle"
  defp invitation_icon("declined"), do: "hero-x-circle"
  defp invitation_icon(_), do: "hero-clock"

  defp invitation_status_label("accepted"), do: gettext("Accepted")
  defp invitation_status_label("declined"), do: gettext("Declined")
  defp invitation_status_label("pending"), do: gettext("Pending")
  defp invitation_status_label(other), do: other
end
