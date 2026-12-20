defmodule MehungryWeb.AppointmentStatusLabels do
  @moduledoc """
  The words for an appointment's status in the nutritionist workspace, shared by
  the calendar and the client file's Appointments card.
  """
  use Gettext, backend: MehungryWeb.Gettext

  def label("requested"), do: gettext("Requested")
  def label("accepted"), do: gettext("Accepted")
  def label("declined"), do: gettext("Declined")
  def label("cancelled"), do: gettext("Cancelled")
  def label("no_show"), do: gettext("No-show")
  def label(other), do: other
end
