defmodule MehungryWeb.ClientOnboardingLive do
  @moduledoc """
  Client-facing self-fill of a nutritionist's onboarding questionnaire. Mounted
  only for that nutritionist's client (connected, or already holding a client
  file — `Professionals.questionnaire_access/2`), so a new client can answer
  before the first session. The answers are stored against the
  `ProfessionalClient` file (created on the first save if the nutritionist has
  not started one) and surfaced back to the nutritionist on the client's file.

  The answers are health data, so the form is shown and saved only after the
  client has given the clinical-data consent (`MehungryWeb.ClinicalConsent`).
  """
  use MehungryWeb, :live_view

  alias Mehungry.Onboarding
  alias Mehungry.Onboarding.Question
  alias Mehungry.Professionals

  @impl true
  def mount(%{"professional_id" => professional_id}, _session, socket) do
    professional_id = String.to_integer(professional_id)
    user = socket.assigns.current_user

    case Professionals.questionnaire_access(professional_id, user.id) do
      {:error, :not_found} ->
        {:ok,
         socket
         |> put_flash(:error, gettext("This questionnaire isn't available to you."))
         |> redirect(to: "/home")}

      # `record` is nil for a new client the nutritionist has not started a file
      # for yet — it is created on the first save.
      {:ok, record} ->
        # Never the clinician-only questions (5-F).
        questions = Onboarding.list_client_questions(professional_id)

        {:ok,
         socket
         |> assign(:professional_id, professional_id)
         |> assign(:professional_client, record)
         |> assign(:consent?, MehungryWeb.ClinicalConsent.granted?(user.id))
         |> assign(:questions, questions)
         |> assign(:answers, answers(record))
         |> assign(:locale, Gettext.get_locale(MehungryWeb.Gettext))
         |> assign(:saved?, false)}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- pb-28 on phones: the consumer bottom bar is fixed over the page's last
         ~60 px, and "Save answers" sat under it, out of reach (8-C). --%>
    <div id="client-questionnaire" class="max-w-2xl mx-auto px-4 pt-8 pb-28 md:pb-8">
      <h1 class="text-2xl font-semibold mb-1">{gettext("Your onboarding questionnaire")}</h1>
      <p class="text-sm text-parchment-dim mb-6">
        {gettext("Your nutritionist uses these answers to prepare for your first session.")}
      </p>

      <div
        :if={@saved?}
        class="mb-6 px-4 py-3 rounded-xl bg-green-500/10 border border-green-500/30 text-green-400 text-sm"
      >
        {gettext("Thanks — your answers have been saved. You can update them any time.")}
        <.link
          id="questionnaire-back-to-hub"
          navigate={~p"/my-nutritionist"}
          class="mt-2 block font-semibold underline"
        >
          {gettext("Go to your nutritionist page")}
        </.link>
      </div>

      <%!-- The answers are health data: ask for consent before collecting them. --%>
      <MehungryWeb.ClinicalConsent.consent_card :if={not @consent? and @questions != []} />

      <div :if={@questions == []} class="text-parchment-dim text-sm py-8 text-center">
        {gettext("Your nutritionist hasn't set up any questions yet.")}
      </div>

      <form :if={@consent? and @questions != []} phx-submit="save" class="space-y-6">
        <div :for={q <- @questions} class="space-y-2">
          <label class="block text-sm font-semibold text-parchment">
            {Question.prompt(q, @locale)}<span :if={q.required} class="text-paprika"> *</span>
          </label>
          <p
            :if={MehungryWeb.QuestionnaireHints.for_question(q)}
            class="text-sm text-parchment-dim"
          >
            {MehungryWeb.QuestionnaireHints.for_question(q)}
          </p>
          <.question_input q={q} answer={Map.get(@answers, q.id)} locale={@locale} />
        </div>

        <button
          type="submit"
          phx-disable-with={gettext("Saving...")}
          class="px-6 py-2 rounded-full text-sm font-semibold bg-primary-500 text-white hover:bg-primary-600 transition-colors"
        >
          {gettext("Save answers")}
        </button>
      </form>
    </div>
    """
  end

  defp question_input(%{q: %Question{question_type: "value", value_kind: "number"}} = assigns) do
    ~H"""
    <input
      type="number"
      name={"answers[#{@q.id}][value_text]"}
      value={@answer && @answer.value_text}
      class="w-full rounded-lg border-2 border-line bg-transparent text-parchment px-4 py-2 focus:border-primary-500 focus:outline-none"
    />
    """
  end

  defp question_input(%{q: %Question{question_type: "value"}} = assigns) do
    ~H"""
    <textarea
      name={"answers[#{@q.id}][value_text]"}
      rows="2"
      class="w-full rounded-lg border-2 border-line bg-transparent text-parchment px-4 py-2 focus:border-primary-500 focus:outline-none"
    >{@answer && @answer.value_text}</textarea>
    """
  end

  defp question_input(%{q: %Question{question_type: "single_choice"}} = assigns) do
    assigns = assign(assigns, :selected, selected_keys(assigns.answer))

    ~H"""
    <div class="space-y-1">
      <label :for={opt <- @q.options} class="flex items-center gap-2 text-sm text-parchment">
        <input
          type="radio"
          name={"answers[#{@q.id}][selected_options][]"}
          value={opt.key}
          checked={opt.key in @selected}
          class="accent-primary-500"
        />
        {Mehungry.Onboarding.QuestionOption.label(opt, @locale)}
      </label>
    </div>
    """
  end

  defp question_input(%{q: %Question{question_type: "multi_choice"}} = assigns) do
    assigns = assign(assigns, :selected, selected_keys(assigns.answer))

    ~H"""
    <div class="space-y-1">
      <label :for={opt <- @q.options} class="flex items-center gap-2 text-sm text-parchment">
        <input
          type="checkbox"
          name={"answers[#{@q.id}][selected_options][]"}
          value={opt.key}
          checked={opt.key in @selected}
          class="accent-primary-500"
        />
        {Mehungry.Onboarding.QuestionOption.label(opt, @locale)}
      </label>
    </div>
    """
  end

  defp selected_keys(nil), do: []
  defp selected_keys(%{selected_options: keys}), do: keys || []

  @impl true
  def handle_event("grant_clinical_consent", _params, socket) do
    {:ok, _consent} = MehungryWeb.ClinicalConsent.grant(socket.assigns.current_user.id)
    {:noreply, assign(socket, :consent?, true)}
  end

  # Checked again here, not only in the template: the form is hidden without
  # consent, but a crafted submit must not store health answers either.
  def handle_event("save", _params, %{assigns: %{consent?: false}} = socket) do
    {:noreply, socket}
  end

  def handle_event("save", params, socket) do
    answers = Map.get(params, "answers", %{})

    {:ok, record} =
      case socket.assigns.professional_client do
        nil ->
          # The client's own save: the file's access log names them (D-8).
          Professionals.ensure_client_record(
            socket.assigns.professional_id,
            socket.assigns.current_user,
            actor_id: socket.assigns.current_user.id
          )

        record ->
          {:ok, record}
      end

    Onboarding.upsert_answers(
      "professional_client",
      record.id,
      answers,
      socket.assigns.questions,
      actor_id: socket.assigns.current_user.id
    )

    {:noreply,
     socket
     |> assign(:professional_client, record)
     |> assign(:answers, answers(record))
     |> assign(:saved?, true)}
  end

  defp answers(nil), do: %{}
  defp answers(record), do: Onboarding.get_answers("professional_client", record.id)
end
