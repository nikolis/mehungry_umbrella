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
      written?(title) -> intro_label(title)
      service_name(appointment) -> service_name(appointment)
      true -> gettext("Consultation")
    end
  end

  defp written?(title) when is_binary(title),
    do: String.trim(title) != "" and not Regex.match?(@booking_default, title)

  defp written?(_title), do: false

  defp service_name(%{service: %{name: name}}) when is_binary(name) and name != "",
    do: intro_label(name)

  defp service_name(_appointment), do: nil

  @doc "Whether `title` is a booking's default (\"Consultation with <nutritionist>\")."
  def booking_default?(title) when is_binary(title), do: Regex.match?(@booking_default, title)
  def booking_default?(_title), do: false

  @doc """
  A service's name for display. The free intro is seeded with an English name
  (`Professionals.ensure_intro_service/1`); while it keeps that name it is
  shown in the viewer's language (worklist 7-F). A name the nutritionist wrote
  is shown as written.
  """
  def service_label(%{name: name}), do: intro_label(name)
  def service_label(_service), do: nil

  @doc """
  A service's description for display: the seeded intro description in the
  viewer's language while unchanged (worklist 9-B), otherwise as written.
  """
  def service_description(%{
        description: unquote(Mehungry.Professionals.default_intro_description())
      }),
      do: gettext("A short no-cost call to see if we're a good fit.")

  def service_description(%{description: description}), do: description
  def service_description(_service), do: nil

  defp intro_label(unquote(Mehungry.Professionals.default_intro_name())),
    do: gettext("Free 15-minute intro")

  defp intro_label(name), do: name
end
