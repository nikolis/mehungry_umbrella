defmodule MehungryWeb.NutritionistClientExportController do
  @moduledoc """
  The nutritionist's own client files as CSV downloads (outside review C-7):
  the client list, one client's visits with measurements and notes, and one
  client's lab values (D-2).

  The client list reads no id from the request — it is always the signed-in
  nutritionist's. The visits file takes a file id, looked up together with its
  owner, so another nutritionist's file is answered exactly like a missing one.
  Like the workspace itself, both need the nutritionist subscription. Nothing
  about a client is written to the logs.
  """
  use MehungryWeb, :controller

  alias Mehungry.{Professionals, Subscriptions}
  alias MehungryWeb.ClientFilesCsv

  def roster(conn, _params) do
    with_pro(conn, fn user ->
      body =
        user.id
        |> Professionals.client_roster_export(Gettext.get_locale(MehungryWeb.Gettext))
        |> ClientFilesCsv.roster()

      download(conn, body, "m3hungry-clients-#{today(user)}.csv")
    end)
  end

  def visits(conn, %{"record_id" => record_id}) do
    with_pro(conn, fn user ->
      with {id, ""} <- Integer.parse(record_id),
           {:ok, export} <- Professionals.client_visits_export(user.id, id) do
        download(conn, ClientFilesCsv.visits(export), "m3hungry-visits-#{id}-#{today(user)}.csv")
      else
        _ ->
          conn
          |> put_flash(:error, gettext("Record not found."))
          |> redirect(to: "/nutritionist/clients")
      end
    end)
  end

  # One client's lab values (D-2), looked up by id and owner like the visits.
  def labs(conn, %{"record_id" => record_id}) do
    with_pro(conn, fn user ->
      with {id, ""} <- Integer.parse(record_id),
           {:ok, export} <- Professionals.client_labs_export(user.id, id) do
        download(
          conn,
          ClientFilesCsv.labs(export),
          "m3hungry-lab-values-#{id}-#{today(user)}.csv"
        )
      else
        _ ->
          conn
          |> put_flash(:error, gettext("Record not found."))
          |> redirect(to: "/nutritionist/clients")
      end
    end)
  end

  defp with_pro(conn, fun) do
    user = conn.assigns.current_user

    if Subscriptions.nutritionist?(user.id) do
      fun.(user)
    else
      conn
      |> put_flash(
        :error,
        gettext("The nutritionist workspace is part of Pro. Start Pro to open it.")
      )
      |> redirect(to: "/upgrade?plan=pro")
    end
  end

  defp download(conn, body, filename) do
    conn
    |> put_resp_header("cache-control", "private, no-store")
    |> send_download({:binary, body},
      filename: filename,
      content_type: "text/csv",
      charset: "utf-8"
    )
  end

  # Today on the practice's wall clock.
  defp today(user) do
    user.id
    |> Professionals.professional_timezone()
    |> MehungryWeb.LocalTime.today()
    |> Date.to_iso8601()
  end
end
