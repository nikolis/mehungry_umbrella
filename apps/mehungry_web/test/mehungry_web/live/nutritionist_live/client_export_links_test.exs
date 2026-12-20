defmodule MehungryWeb.NutritionistLive.ClientExportLinksTest do
  @moduledoc """
  The CSV download links of the nutritionist's client files (outside review
  C-7): "Download clients (CSV)" on the roster and "Download visits (CSV)" on
  a client's record, shown only when there is something to download.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    nutritionist = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(nutritionist.id)
    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist}
  end

  defp client_with_file(nutritionist) do
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client.id,
        full_name: "Maria Linked"
      })

    {client, record}
  end

  test "the roster has no download link with no clients", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients")
    refute has_element?(view, "#export-clients-csv")
  end

  test "the roster links to the client list file", %{conn: conn, nutritionist: n} do
    client_with_file(n)
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients")

    assert has_element?(
             view,
             ~s|a#export-clients-csv[href="/nutritionist/exports/clients.csv"][download]|,
             "Download clients (CSV)"
           )
  end

  test "the roster keeps the link when only past clients are left", %{conn: conn, nutritionist: n} do
    {client, _record} = client_with_file(n)
    {:ok, _} = Professionals.remove_client(n.id, client.id)

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients")
    assert has_element?(view, "#export-clients-csv")
  end

  test "a record links to its visits file once it has a visit", %{conn: conn, nutritionist: n} do
    {_client, record} = client_with_file(n)

    {:ok, view, _html} = live(conn, ~p"/nutritionist/records/#{record.id}")
    refute has_element?(view, "#export-visits-csv")

    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_date: Date.utc_today(),
        weight_kg: 70.0
      })

    {:ok, view, _html} = live(conn, ~p"/nutritionist/records/#{record.id}")

    assert has_element?(
             view,
             ~s|a#export-visits-csv[href="/nutritionist/exports/clients/#{record.id}/visits.csv"][download]|,
             "Download visits (CSV)"
           )
  end
end
