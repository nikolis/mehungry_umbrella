defmodule MehungryWeb.CancellationRuleText do
  @moduledoc """
  The words for a nutritionist's cancellation rule (outside review D-12), shared
  by the availability page (the choice) and Services & payments (the reminder).
  The hours come from `Mehungry.Professionals.CancellationPolicy`.
  """
  use Gettext, backend: MehungryWeb.Gettext

  @doc "The rule's short name."
  def name("flexible"), do: gettext("Flexible")
  def name("strict"), do: gettext("Strict")
  def name(_), do: gettext("Standard")

  @doc "What the rule refunds, in one line."
  def sentence(%{full_hours: full, half_hours: half}) do
    gettext(
      "%{full}h or more before: everything back except the booking fee. Between %{partial} and %{full}h before: half. Under %{partial}h or a no-show: nothing.",
      full: full,
      partial: half
    )
  end
end
