defmodule MehungryWeb.ProfessionalName do
  @moduledoc """
  The nutritionist's name as a client sees it (8-A): the professional profile's
  display name, then the account's names (`Mehungry.Professionals.professional_name/1`),
  else "Your nutritionist". Never the login email.
  """
  use Gettext, backend: MehungryWeb.Gettext

  def of(user), do: Mehungry.Professionals.professional_name(user) || gettext("Your nutritionist")

  @doc "The first letter for an avatar placeholder."
  def initial(user), do: user |> of() |> String.first() |> String.upcase()
end
