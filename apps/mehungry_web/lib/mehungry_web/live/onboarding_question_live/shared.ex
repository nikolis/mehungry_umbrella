defmodule MehungryWeb.OnboardingQuestionLive.Shared do
  @moduledoc """
  Shared markup + helpers for the two onboarding-question editors (admin and
  nutritionist). Both LiveViews delegate `render/1` here; they differ only in
  mount/scope/auth, so the index UI, modal, and reorder controls live once.

  Expected assigns: `:questions`, `:scope`, `:professional_id`, `:editing`
  (nil | %Question{}), `:heading`, `:subheading`.
  """
  use MehungryWeb, :html

  alias Mehungry.Onboarding.Question
  alias Phoenix.LiveView.JS

  def index(assigns) do
    ~H"""
    <div class="max-w-5xl">
      <div class="flex items-center justify-between mb-2">
        <h1 class="text-2xl font-display font-bold text-parchment">{@heading}</h1>
        <button
          phx-click="new"
          class="px-4 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-ink text-sm font-semibold transition-colors"
        >
          {gettext("+ Add question")}
        </button>
      </div>
      <p class="text-sm text-parchment-dim mb-6">{@subheading}</p>

      <div :if={@questions == []} class="text-parchment-dim text-sm py-8 text-center">
        {gettext("No questions yet. Click")}
        <span class="font-semibold">{gettext("Add question")}</span>
        {gettext("to create one.")}
      </div>

      <%!-- One dense table from md up (worklist 3-C 11), cards below. --%>
      <.data_table
        :if={@questions != []}
        id="onboarding-questions"
        rows={Enum.with_index(@questions)}
        row_id={fn {q, _idx} -> "question-#{q.id}" end}
      >
        <:col :let={{q, idx}} label={gettext("Order")} class="w-16">
          <span class="inline-flex items-center gap-0.5">
            <button
              type="button"
              phx-click="move_up"
              aria-label={gettext("Move up")}
              phx-value-id={q.id}
              disabled={idx == 0}
              class="rounded p-0.5 text-parchment-dim hover:text-parchment disabled:opacity-20"
            >
              <.icon name="hero-chevron-up" class="w-4 h-4" />
            </button>
            <button
              type="button"
              phx-click="move_down"
              aria-label={gettext("Move down")}
              phx-value-id={q.id}
              disabled={idx == length(@questions) - 1}
              class="rounded p-0.5 text-parchment-dim hover:text-parchment disabled:opacity-20"
            >
              <.icon name="hero-chevron-down" class="w-4 h-4" />
            </button>
          </span>
        </:col>
        <:col :let={{q, _idx}} label={gettext("Question")}>
          <span class="font-medium">{Question.prompt(q, Gettext.get_locale(MehungryWeb.Gettext))}</span>
          <span
            :if={Mehungry.Onboarding.Question.clinician_only?(q)}
            class="ml-1.5 inline-flex items-center gap-1 rounded-full bg-ink-panel2 px-2 py-0.5 text-[11px] text-parchment-dim"
          >
            <.icon name="hero-eye-slash" class="w-3 h-3" />{gettext("only for you")}
          </span>
        </:col>
        <:col :let={{q, _idx}} label={gettext("Answer")} class="whitespace-nowrap">
          <span class="text-parchment-dim">{type_label(q)}</span>
        </:col>
        <:col :let={{q, _idx}} label={gettext("Required")} class="whitespace-nowrap">
          <span :if={q.required} class="inline-flex items-center gap-1">
            <.icon name="hero-check" class="w-4 h-4" />{gettext("required")}
          </span>
          <span :if={!q.required} class="text-parchment-dim">—</span>
        </:col>
        <:col :let={{q, _idx}} label={gettext("Shown")} class="whitespace-nowrap">
          <span :if={q.active} class="inline-flex items-center gap-1 text-parchment">
            <.icon name="hero-eye" class="w-4 h-4" />{gettext("shown")}
          </span>
          <span :if={!q.active} class="inline-flex items-center gap-1 text-parchment-dim">
            <.icon name="hero-eye-slash" class="w-4 h-4" />{gettext("hidden")}
          </span>
        </:col>
        <:action :let={{q, _idx}}>
          <button
            type="button"
            phx-click="edit"
            aria-label={gettext("Edit question")}
            phx-value-id={q.id}
            class="p-1 text-parchment-dim hover:text-parchment"
          >
            <.icon name="hero-pencil-square" class="w-4 h-4" />
          </button>
          <button
            type="button"
            phx-click="delete"
            aria-label={gettext("Delete question")}
            phx-value-id={q.id}
            data-confirm={
              gettext("Delete this question? Existing answers to it will also be removed.")
            }
            class="p-1 text-parchment-dim hover:text-status-crit"
          >
            <.icon name="hero-trash" class="w-4 h-4" />
          </button>
        </:action>
      </.data_table>

      <.modal :if={@editing} id="onboarding-question-modal" show on_cancel={JS.push("cancel")}>
        <.live_component
          module={MehungryWeb.OnboardingQuestionLive.FormComponent}
          id={"onboarding-question-form-#{@editing.id || "new"}"}
          title={if(@editing.id, do: gettext("Edit question"), else: gettext("New question"))}
          action={if(@editing.id, do: :edit, else: :new)}
          question={@editing}
        />
      </.modal>
    </div>
    """
  end

  def type_label(%Question{question_type: "value", value_kind: "number"}), do: gettext("Number")
  def type_label(%Question{question_type: "value"}), do: gettext("Free text")

  def type_label(%Question{question_type: "single_choice", options: options}),
    do: gettext("Pick one of %{count}", count: length(options))

  def type_label(%Question{question_type: "multi_choice", options: options}),
    do: gettext("Pick any of %{count}", count: length(options))
end
