defmodule MehungryWeb.SessionTitle do
  @moduledoc """
  What a session is called on the nutritionist's side (worklist 5-E).

  A booking stores the title the client saw — "Consultation with <the
  nutritionist>" (or its Greek), which is right in the client's emails but reads
  oddly to the nutritionist. Here a title the nutritionist wrote themselves
  wins; a booking default gives way to the service booked, else "Consultation".

  Known limit: the default is recognised by its wording, so a title the
  nutritionist typed as "Consultation with Maria" also reads "Consultation".
  """
  use Gettext, backend: MehungryWeb.Gettext

  # The booking default in every language it has been stored in.
  @booking_default ~r/^(Consultation with|Συνεδρία με) /u

  def for_professional(appointment) do
    title = Map.get(appointment, :title)

    cond do
      written?(title) -> title
      service_name(appointment) -> service_name(appointment)
      true -> gettext("Consultation")
    end
  end

  defp written?(title) when is_binary(title),
    do: String.trim(title) != "" and not Regex.match?(@booking_default, title)

  defp written?(_title), do: false

  defp service_name(%{service: %{name: name}}) when is_binary(name) and name != "", do: name
  defp service_name(_appointment), do: nil
end
