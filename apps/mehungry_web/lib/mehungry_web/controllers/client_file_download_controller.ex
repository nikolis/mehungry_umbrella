defmodule MehungryWeb.ClientFileDownloadController do
  @moduledoc """
  Lets a person download a copy of a file a nutritionist keeps about them, as
  JSON (worklist P2-04: a past client can take their data with them). Only the
  person the file is about can download it.
  """
  use MehungryWeb, :controller

  alias Mehungry.Professionals

  def show(conn, %{"id" => id}) do
    user = conn.assigns.current_user

    with {record_id, ""} <- Integer.parse(id),
         %{} = export <- Professionals.client_record_export(user.id, record_id) do
      send_download(conn, {:binary, Jason.encode_to_iodata!(export, pretty: true)},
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
end
