defmodule MehungryWeb.ConditionNames do
  @moduledoc """
  Condition names in the workspace language (worklist 5-C): wraps
  `Health.localize_conditions/2` with the current Gettext locale, so every
  nutritionist page shows "Διαβήτης τύπου 2" in Greek where a translation exists
  (translations are made in the admin translation hub, `conditions` resource).
  """

  alias Mehungry.Health

  @doc "A condition, or a list of them, named in the current locale (nil stays nil)."
  def localize(nil), do: nil
  def localize([]), do: []

  def localize(conditions) when is_list(conditions),
    do: Health.localize_conditions(conditions, locale())

  def localize(%{} = condition), do: [condition] |> localize() |> hd()

  defp locale, do: Gettext.get_locale(MehungryWeb.Gettext)
end
