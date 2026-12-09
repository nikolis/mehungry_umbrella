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

  @doc """
  `for_professional/1` for a row that already shows the person's name: a title
  that starts with that name ("Aoife Byrne — follow-up") drops it, so the row
  doesn't read "Aoife Byrne · Aoife Byrne — follow-up" (6-D).
  """
  def for_professional(appointment, beside_name) do
    title = for_professional(appointment)

    with name when is_binary(name) and name != "" <- beside_name,
         rest =
           Regex.replace(
             ~r/^\s*#{Regex.escape(String.trim(name))}\s*(?:[—–:·|\/-]\s*)?/iu,
             title,
             ""
           ),
         true <- rest != title and String.trim(rest) != "" do
      upcase_first(rest)
    else
      _ -> title
    end
  end

  defp upcase_first(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest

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
