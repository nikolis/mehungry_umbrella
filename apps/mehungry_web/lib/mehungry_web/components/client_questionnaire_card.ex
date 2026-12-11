defmodule MehungryWeb.ClientQuestionnaireCard do
  @moduledoc """
  The nutritionist's questionnaire as the client sees it on their hub
  (`MyNutritionistLive.Index`): how many questions are answered and a link to
  fill them in. Shared with the nutritionist's "View as client" page (9-D), so
  the preview is the same card — there `href` is nil and the link is shown as
  plain text.
  """
  use Phoenix.Component
  use Gettext, backend: MehungryWeb.Gettext

  import MehungryWeb.CoreComponents, only: [icon: 1]

  attr :questionnaire, :map, required: true, doc: "`Professionals.questionnaire_status/2`"
  attr :href, :string, default: nil
  attr :id, :string, default: "questionnaire-card"

  def card(assigns) do
    ~H"""
    <section
      id={@id}
      class="mb-10 flex flex-wrap items-center justify-between gap-3 rounded-xl border border-ink-panel2 bg-ink-panel px-5 py-4"
    >
      <div class="flex min-w-0 items-center gap-3">
        <.icon name="hero-clipboard-document-list" class="h-6 w-6 flex-none text-basil" />
        <div>
          <p class="text-sm text-parchment">
            <%= cond do %>
              <% @questionnaire.answered == 0 -> %>
                {gettext("Your nutritionist has a few questions for you before your session.")}
              <% @questionnaire.answered < @questionnaire.total -> %>
                {gettext("You answered %{answered} of %{total} — continue when you can.",
                  answered: @questionnaire.answered,
                  total: @questionnaire.total
                )}
              <% true -> %>
                {gettext(
                  "You answered your nutritionist's questionnaire. You can update it any time."
                )}
            <% end %>
          </p>
          <p class="text-xs text-parchment-dim mt-0.5">
            {gettext("%{answered} of %{total} answered",
              answered: @questionnaire.answered,
              total: @questionnaire.total
            )}
          </p>
        </div>
      </div>
      <%= if @href do %>
        <.link
          navigate={@href}
          class="flex-none text-sm font-semibold text-paprika-soft transition-colors hover:text-parchment"
        >
          {link_text(@questionnaire)} →
        </.link>
      <% else %>
        <span class="flex-none text-sm font-semibold text-paprika-soft">
          {link_text(@questionnaire)} →
        </span>
      <% end %>
    </section>
    """
  end

  defp link_text(%{answered: 0}), do: gettext("Fill in the questionnaire")

  defp link_text(%{answered: a, total: t}) when a < t,
    do: gettext("Continue the questionnaire")

  defp link_text(_), do: gettext("Review your answers")
end
