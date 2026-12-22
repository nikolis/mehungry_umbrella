defmodule MehungryWeb.NutritionistLive.PlanAdherence do
  @moduledoc """
  "Planned meals marked eaten" on the client's file (Plan tab, outside review
  D-3): for each of the last 8 weeks, how many of the meals the nutritionist
  planned (with a recipe, past days only) the client ticked as eaten in the
  phone app (`Mehungry.Professionals.PlanAdherence`).

  Plain text, no percentages or colours: an unticked meal is not an uneaten
  one, and the card says so every time.

  Shown only with the client's health-data consent; without it the card says
  so and offers "Request consent" (`ConsentNeeded`), and only when this
  nutritionist planned something in those weeks.

  A LiveView using it calls `assign_adherence/1` when the Plan tab opens and
  renders `<.adherence adherence={@plan_adherence} no_login?={...}
  requested?={...} />`, and handles `"request_consent"`.
  """
  use MehungryWeb, :html

  alias Mehungry.Professionals
  alias MehungryWeb.NutritionistLive.ConsentNeeded

  @doc """
  Loads the weeks into `:plan_adherence` for the signed-in nutritionist and
  this client: the weeks, `{:consent_required, %{any_planned?}}` without the
  client's health-data consent, or nil when the client is not theirs.
  """
  def assign_adherence(socket) do
    %{current_user: %{id: professional_id}, client_id: client_id} = socket.assigns
    today = MehungryWeb.LocalTime.today(socket.assigns[:tz])

    adherence =
      case Professionals.plan_adherence(professional_id, client_id, today) do
        {:ok, adherence} -> adherence
        {:consent_required, _info} = needed -> needed
        :not_assigned -> nil
      end

    Phoenix.Component.assign(socket, :plan_adherence, adherence)
  end

  attr(:adherence, :any, default: nil, doc: "`Professionals.plan_adherence/3`, or nil")
  attr(:no_login?, :boolean, default: false, doc: "a managed client who has not logged in")
  attr(:requested?, :boolean, default: false, doc: "consent was just requested")

  # No consent: the weeks stay hidden; said only when something was planned.
  def adherence(%{adherence: {:consent_required, %{any_planned?: true}}} = assigns) do
    ~H"""
    <.panel_card id="plan-adherence" class="mt-6">
      <h2 class="mb-2 text-base font-semibold text-parchment">
        {gettext("Planned meals marked eaten")}
      </h2>
      <p :if={@no_login?} id="plan-adherence-no-login" class="text-sm text-parchment-dim">
        {gettext("This client has no login, so they can't mark meals as eaten.")}
      </p>
      <ConsentNeeded.consent_needed
        :if={not @no_login?}
        id="plan-adherence-consent"
        message={gettext("Shown once the client gives consent to share health information.")}
        requested?={@requested?}
      />
    </.panel_card>
    """
  end

  # Hidden when nothing with a recipe was planned in the weeks shown.
  def adherence(%{adherence: %{any_planned?: true}} = assigns) do
    ~H"""
    <.panel_card id="plan-adherence" class="mt-6">
      <h2 class="text-base font-semibold text-parchment">
        {gettext("Planned meals marked eaten")}
      </h2>
      <p class="mt-1 mb-4 text-xs text-parchment-dim">
        {gettext(
          "Marked in the m3hungry phone app, one tick per dish. Unmarked does not mean uneaten — many clients don't tick. Only meals you planned with a recipe are counted; past days only."
        )}
      </p>

      <%= cond do %>
        <% @no_login? -> %>
          <p id="plan-adherence-no-login" class="text-sm text-parchment-dim">
            {gettext("This client has no login, so they can't mark meals as eaten.")}
          </p>
        <% not @adherence.any_eaten? -> %>
          <p id="plan-adherence-none" class="text-sm text-parchment-dim">
            {gettext("Nothing marked eaten in the last 8 weeks.")}
          </p>
        <% true -> %>
          <ul id="plan-adherence-weeks" class="divide-y divide-line">
            <li
              :for={week <- @adherence.weeks}
              id={"plan-adherence-#{Date.to_iso8601(week.monday)}"}
              class="flex flex-col gap-0.5 py-2 text-sm sm:flex-row sm:items-baseline sm:justify-between sm:gap-3"
            >
              <span class="text-parchment">
                {gettext("Week of %{date}",
                  date: MehungryWeb.DateFmt.strftime(week.monday, "%-d %b %Y")
                )}<span :if={week.current?} class="ml-1 text-parchment-dim">{gettext("(so far)")}</span>
              </span>
              <span class="text-parchment-dim tabular-nums">
                <%= if week.planned == 0 do %>
                  {gettext("No planned meals")}
                <% else %>
                  {ngettext(
                    "%{eaten} of %{count} planned meal marked eaten",
                    "%{eaten} of %{count} planned meals marked eaten",
                    week.planned,
                    eaten: week.eaten
                  )}
                <% end %>
              </span>
            </li>
          </ul>
      <% end %>
    </.panel_card>
    """
  end

  def adherence(assigns), do: ~H""
end
