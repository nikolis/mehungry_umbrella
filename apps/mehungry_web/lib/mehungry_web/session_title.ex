defmodule MehungryWeb.SessionTitle do
  @moduledoc """
  What a session is called on the nutritionist's side (worklist 5-E).

  A booking stores the title the client saw — "Consultation with <the
  nutritionist>" (or its Greek), which is right in the client's emails but reads
  oddly to the nutritionist. Here the session is named by the service booked,
  else "Consultation" for that booking default, else the title as written (a
  session the nutritionist created and named themselves).
  """
  use Gettext, backend: MehungryWeb.Gettext

  # The booking default in every language it has been stored in.
  @booking_default ~r/^(Consultation with|Συνεδρία με) /u

  def for_professional(%{service: %{name: name}}) when is_binary(name) and name != "", do: name

  def for_professional(%{title: title}) when is_binary(title) and title != "" do
    if Regex.match?(@booking_default, title), do: gettext("Consultation"), else: title
  end

  def for_professional(_appointment), do: gettext("Consultation")
end
