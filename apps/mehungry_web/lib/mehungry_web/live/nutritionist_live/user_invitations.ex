defmodule MehungryWeb.NutritionistLive.UserInvitations do
  use MehungryWeb, :live_view

  alias Mehungry.Professionals
  alias Mehungry.Onboarding

  @impl true
  def mount(_params, _session, socket) do
    client_id = socket.assigns.current_user.id
    invitations = Professionals.list_pending_invitations_for_client(client_id)
    active_assignment = Professionals.get_assignment_for_client(client_id)

    socket =
      socket
      |> assign(:invitations, invitations)
      |> assign(:active_assignment, active_assignment)
      |> assign(
        :onboarding_professional_id,
        onboarding_professional_id(client_id, active_assignment)
      )
      |> assign(:page_title, gettext("Nutritionist invitations"))

    {:ok, socket}
  end

  # The nutritionist's onboarding questionnaire is offered when the nutritionist
  # has active questions (a connected client needs no file yet).
  defp onboarding_professional_id(_client_id, nil), do: nil

  defp onboarding_professional_id(client_id, assignment) do
    pid = assignment.professional_id

    with {:ok, _record} <- Professionals.questionnaire_access(pid, client_id),
         [_ | _] <- Onboarding.list_client_questions(pid) do
      pid
    else
      _ -> nil
    end
  end

  @impl true
  def handle_event("accept_invitation", %{"id" => id}, socket) do
    client_id = socket.assigns.current_user.id

    case Professionals.accept_invitation(String.to_integer(id), client_id) do
      {:ok, assignment} ->
        # The questionnaire came with the invitation: go straight to it (D-6).
        # That page asks for the health-data consent before any question.
        if Professionals.questionnaire_after_connect?(assignment.professional_id, client_id) do
          {:noreply,
           socket
           |> put_flash(
             :info,
             gettext("You now have a nutritionist! One more step: their questionnaire.")
           )
           |> push_navigate(to: ~p"/nutritionist-onboarding/#{assignment.professional_id}")}
        else
          invitations = Professionals.list_pending_invitations_for_client(client_id)
          active_assignment = Professionals.get_assignment_for_client(client_id)

          {:noreply,
           socket
           |> assign(:invitations, invitations)
           |> assign(:active_assignment, active_assignment)
           |> assign(
             :onboarding_professional_id,
             onboarding_professional_id(client_id, active_assignment)
           )
           |> put_flash(:info, gettext("You now have a nutritionist!"))}
        end

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not accept invitation."))}
    end
  end

  @impl true
  def handle_event("decline_invitation", %{"id" => id}, socket) do
    client_id = socket.assigns.current_user.id

    case Professionals.decline_invitation(String.to_integer(id), client_id) do
      {:ok, _} ->
        invitations = Professionals.list_pending_invitations_for_client(client_id)

        {:noreply,
         socket
         |> assign(:invitations, invitations)
         |> put_flash(:info, gettext("Invitation declined."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not decline invitation."))}
    end
  end

  @impl true
  def handle_event("unlink_nutritionist", _params, socket) do
    client_id = socket.assigns.current_user.id

    case Professionals.unassign_nutritionist(client_id) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:active_assignment, nil)
         |> put_flash(:info, gettext("Nutritionist removed."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not remove nutritionist."))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-2xl mx-auto px-4 py-8">
      <h1 class="text-2xl font-display font-bold text-parchment mb-6">
        {gettext("Nutritionist invitations")}
      </h1>

      <!-- Active nutritionist banner -->
      <%= if @active_assignment do %>
        <% professional = @active_assignment.professional %>
        <div class="bg-basil/10 border border-basil/30 rounded-xl p-5 mb-6">
          <p class="text-basil text-sm font-medium mb-2">{gettext("Your current nutritionist")}</p>
          <div class="flex items-center justify-between gap-3">
            <div class="flex items-center gap-3 min-w-0">
              <%= if professional.profile_pic do %>
                <img src={professional.profile_pic} class="w-10 h-10 rounded-full object-cover" />
              <% else %>
                <div class="w-10 h-10 rounded-full bg-basil flex items-center justify-center text-ink font-bold text-sm">
                  {MehungryWeb.ProfessionalName.initial(professional)}
                </div>
              <% end %>
              <p class="text-parchment font-medium truncate">
                {MehungryWeb.ProfessionalName.of(professional)}
              </p>
            </div>
            <button
              phx-click="unlink_nutritionist"
              data-confirm={
                gettext(
                  "Remove your nutritionist? They will no longer be linked to your account. You can be re-invited later."
                )
              }
              class="flex-shrink-0 px-3 py-1.5 rounded-lg bg-ink-panel2 hover:bg-ink text-parchment-dim text-xs font-medium transition"
            >
              {gettext("Remove")}
            </button>
          </div>
          <.link
            :if={@onboarding_professional_id}
            navigate={~p"/nutritionist-onboarding/#{@onboarding_professional_id}"}
            class="inline-flex items-center gap-1.5 mt-4 px-3 py-1.5 rounded-lg bg-basil hover:bg-basil/80 text-ink text-xs font-semibold transition"
          >
            <.icon name="hero-clipboard-document-list" class="w-4 h-4" /> {gettext(
              "Fill in your onboarding questionnaire"
            )}
          </.link>
        </div>
      <% end %>

      <!-- Pending invitations -->
      <%= if Enum.empty?(@invitations) do %>
        <div class="text-center py-16">
          <p class="text-parchment-dim">{gettext("No pending invitations.")}</p>
        </div>
      <% else %>
        <div class="space-y-4">
          <%= for inv <- @invitations do %>
            <% professional = inv.professional %>
            <div class="bg-ink-panel border border-ink-panel2 rounded-xl p-5">
              <div class="flex items-start gap-3 mb-4">
                <%= if professional.profile_pic do %>
                  <img
                    src={professional.profile_pic}
                    class="w-10 h-10 rounded-full object-cover shrink-0"
                  />
                <% else %>
                  <div class="w-10 h-10 rounded-full bg-ink-panel2 flex items-center justify-center text-parchment font-bold text-sm shrink-0">
                    {MehungryWeb.ProfessionalName.initial(professional)}
                  </div>
                <% end %>
                <div class="flex-1">
                  <p class="text-parchment font-medium">
                    {MehungryWeb.ProfessionalName.of(professional)}
                  </p>
                  <%= if inv.message do %>
                    <p class="text-parchment-dim text-sm mt-2 bg-ink/50 rounded-lg px-3 py-2 italic">
                      "{inv.message}"
                    </p>
                  <% end %>
                  <p :if={inv.questionnaire_requested_at} class="text-parchment-dim text-sm mt-2">
                    {gettext(
                      "They also sent you their questionnaire — you can answer it right after you accept."
                    )}
                  </p>
                </div>
              </div>
              <div class="flex gap-3">
                <button
                  phx-click="accept_invitation"
                  phx-value-id={inv.id}
                  class="flex-1 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-ink text-sm font-medium transition"
                >
                  {gettext("Accept")}
                </button>
                <button
                  phx-click="decline_invitation"
                  phx-value-id={inv.id}
                  class="flex-1 py-2 rounded-lg bg-ink-panel2 hover:bg-ink text-parchment-dim text-sm font-medium transition"
                >
                  {gettext("Decline")}
                </button>
              </div>
            </div>
          <% end %>
        </div>
      <% end %>
    </div>
    """
  end
end
