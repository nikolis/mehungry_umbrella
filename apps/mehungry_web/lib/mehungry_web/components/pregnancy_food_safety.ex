defmodule MehungryWeb.PregnancyFoodSafety do
  @moduledoc """
  The "Food safety in pregnancy" block (worklist 10-A) for the plan printout
  and the client's hub, from `Mehungry.Professionals.PregnancyFoodSafety`.
  """
  use Phoenix.Component
  use Gettext, backend: MehungryWeb.Gettext

  attr :locale, :string, default: "el"
  attr :id, :string, default: "pregnancy-food-safety"
  attr :class, :string, default: nil

  def block(assigns) do
    assigns =
      assign(assigns, :lines, Mehungry.Professionals.PregnancyFoodSafety.advice(assigns.locale))

    ~H"""
    <section
      id={@id}
      class={["rounded-xl border border-ink-panel2 bg-ink-panel p-4 text-sm text-parchment", @class]}
    >
      <h2 class="text-base font-semibold mb-2">
        {Gettext.with_locale(MehungryWeb.Gettext, @locale, fn ->
          gettext("Food safety in pregnancy")
        end)}
      </h2>
      <ul class="list-disc pl-5 space-y-1">
        <li :for={line <- @lines}>{line}</li>
      </ul>
    </section>
    """
  end
end
