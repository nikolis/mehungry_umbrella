defmodule MehungryWeb.ClientFileDownloadController do
  @moduledoc """
  Lets a person download a copy of a file a nutritionist keeps about them, as
  JSON (worklist P2-04: a past client can take their data with them). Only the
  person the file is about can download it.

  The copy carries the file's lab values (with a localized marker name) and
  its documents as private links that work for 7 days (GDPR Art. 15); a
  `notice` says until when, and the response is never cached because the body
  holds those links.
  """
  use MehungryWeb, :controller

  alias Mehungry.Professionals
  alias MehungryWeb.{DateFmt, LabLabels}

  def show(conn, %{"id" => id}) do
    user = conn.assigns.current_user

    with {record_id, ""} <- Integer.parse(id),
         %{} = export <- Professionals.client_record_export(user.id, record_id) do
      export = localize(export)

      conn
      |> put_resp_header("cache-control", "private, no-store")
      |> send_download({:binary, Jason.encode_to_iodata!(export, pretty: true)},
        filename: "m3hungry-file-#{record_id}-#{Date.utc_today()}.json",
        content_type: "application/json"
      )
    else
      _ ->
        conn
        |> put_flash(:error, gettext("File not found."))
        |> redirect(to: "/my-nutritionist")
    end
  end

  defp localize(export) do
    export
    |> Map.update!(:lab_values, fn values ->
      Enum.map(values, &Map.put(&1, :name, LabLabels.marker_label(&1.marker)))
    end)
    |> put_notice()
  end

  defp put_notice(%{documents: [_ | _], documents_links_expire_at: %DateTime{} = until} = export) do
    Map.put(
      export,
      :notice,
      gettext(
        "Document links in this file work for 7 days, until %{date} (UTC). Download the file again for new links.",
        date: DateFmt.short(until)
      )
    )
  end

  defp put_notice(export), do: export
end
