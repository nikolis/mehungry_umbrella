defmodule MehungryWeb.NutritionistLive.ConsentNeeded do
  @moduledoc """
  The line a nutritionist sees where the client's own data is held back until
  the client gives health-data consent (outside review D-3/D-7 follow-up): what
  is missing, a "Request consent" button and "Request sent…" once clicked.

  The button sends `phx-click="request_consent"` to the LiveView, which asks
  `Professionals.request_clinical_consent/2` (as the client file's food card
  does) and sets `requested?`.
  """
  use MehungryWeb, :html

  attr(:id, :string, required: true)
  attr(:message, :string, required: true)
  attr(:requested?, :boolean, default: false)
  attr(:can_consent?, :boolean, default: true, doc: "false for a client with no login")
  attr(:class, :any, default: nil)

  def consent_needed(assigns) do
    ~H"""
    <div id={@id} class={["space-y-2", @class]}>
      <p class="text-sm text-parchment-dim">{@message}</p>
      <button
        :if={@can_consent? and not @requested?}
        type="button"
        id={"#{@id}-request"}
        phx-click="request_consent"
        class="min-h-[40px] rounded-lg border border-paprika px-4 text-sm font-semibold text-paprika"
      >
        {gettext("Request consent")}
      </button>
      <p :if={@requested?} id={"#{@id}-sent"} class="text-sm text-basil" role="status">
        {gettext("Request sent. The client gets a notification and an email.")}
      </p>
    </div>
    """
  end
end
