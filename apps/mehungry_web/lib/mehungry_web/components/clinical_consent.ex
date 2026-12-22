defmodule MehungryWeb.ClinicalConsent do
  @moduledoc """
  The web side of the clinical-data consent (GDPR Art. 9): a client's health
  data — their answers to a nutritionist's questionnaire and the body
  measurements the nutritionist records — is shown or collected only after they
  explicitly agree. Same rule, same record (`Professionals.grant_clinical_consent/2`,
  current `clinical_consent_version/0`) as the mobile app, which enforces it on
  `/api/v1` (see the mobile spec, "Clinical-data consent").

  A LiveView that shows such data:

    * assigns `granted?(user_id)` and renders `<.consent_card />` in place of
      the data while it is false;
    * handles the card's `"grant_clinical_consent"` event with `grant/1`.

  The client's hub shows the card until consent is given, then
  `<.consent_status />` with the way to withdraw it
  (`"withdraw_clinical_consent"` → `withdraw/1`).
  """
  use MehungryWeb, :html

  alias Mehungry.Professionals

  @doc "Whether the user has an active consent at the current version."
  def granted?(user_id), do: Professionals.clinical_consent_granted?(user_id)

  @doc "Records the user's consent at the current version."
  def grant(user_id),
    do: Professionals.grant_clinical_consent(user_id, Professionals.clinical_consent_version())

  @doc "Withdraws the user's consent (idempotent)."
  def withdraw(user_id), do: Professionals.withdraw_clinical_consent(user_id)

  attr(:id, :string, default: "clinical-consent-card")
  attr(:class, :string, default: nil)

  @doc "The request for consent, shown in place of health data until it is given."
  def consent_card(assigns) do
    ~H"""
    <div id={@id} class={["bg-ink-panel border border-paprika/40 rounded-xl p-5 space-y-3", @class]}>
      <h3 class="font-display text-base font-semibold text-parchment inline-flex items-center gap-2">
        <.icon name="hero-shield-check" class="w-5 h-5 text-paprika" />
        {gettext("Your consent for health data")}
      </h3>
      <p class="text-parchment text-sm leading-relaxed">
        {gettext(
          "Your answers to your nutritionist's questions and the body measurements they record for you are health data. We need your explicit consent to store them and show them to you and your nutritionist."
        )}
      </p>
      <p class="text-parchment-dim text-sm leading-relaxed">
        {gettext(
          "They are used only for your dietary care. You can withdraw your consent at any time from your nutritionist page; withdrawing stops the sharing in the app but does not delete what your nutritionist already keeps in their own records."
        )}
      </p>
      <button
        type="button"
        phx-click="grant_clinical_consent"
        phx-disable-with={gettext("Saving...")}
        class="px-5 py-2 rounded-full text-sm font-semibold bg-paprika text-ink hover:bg-paprika-soft transition-colors"
      >
        {gettext("I agree")}
      </button>
    </div>
    """
  end

  @doc "Shown on the client's hub once consent is given: the status and the way to withdraw it."
  def consent_status(assigns) do
    ~H"""
    <div
      id="clinical-consent-status"
      class="flex items-center justify-between gap-3 flex-wrap text-sm bg-ink-panel border border-ink-panel2 rounded-xl px-4 py-3"
    >
      <span class="text-parchment-dim inline-flex items-center gap-2">
        <.icon name="hero-shield-check" class="w-4 h-4" />
        {gettext("You agreed to share health data with your nutritionist.")}
      </span>
      <button
        type="button"
        phx-click="withdraw_clinical_consent"
        data-confirm={
          gettext(
            "Withdraw your consent? Your questionnaire, recorded progress and the meals you log will be hidden from your nutritionist in the app until you agree again."
          )
        }
        class="text-parchment-dim hover:text-paprika underline underline-offset-2"
      >
        {gettext("Withdraw consent")}
      </button>
    </div>
    """
  end
end
