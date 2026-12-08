defmodule MehungryWeb.NutritionistLive.ClientsTest do
  @moduledoc """
  Smoke tests for the unified client roster (`/nutritionist/clients`): per-client
  dietary-history file status, the folded-in CSV import flow, and the legacy
  `/nutritionist/records` redirect.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.DietaryHistory.Importer
  alias Mehungry.Professionals.TutorClientAssignment

  @fixture Path.expand(
             "../../../../../mehungry/test/fixtures/dietary_history_sample.csv",
             __DIR__
           )

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    client_user = Mehungry.AccountsFixtures.user_fixture()
    client_user = Repo.update!(Ecto.Changeset.change(client_user, name: "Platform Client"))

    Repo.insert!(%TutorClientAssignment{
      professional_id: nutritionist.id,
      client_id: client_user.id
    })

    %{
      conn: log_in_user(conn, nutritionist),
      nutritionist: nutritionist,
      client_user: client_user
    }
  end

  test "roster lists the client with onboarding + import actions", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/nutritionist/clients")
    assert html =~ "Platform Client"
    # One way in (5-D): "Add client" → create a file, invite by email, import.
    assert html =~ "Add client"
    assert html =~ "Create a client file"
    assert html =~ "Invite by email"
    assert html =~ "Import from CSV"
  end

  test "a client is named as on their file, and a client with no login says so (5-D)", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, _} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client_user.id,
        full_name: "Μαρία Κωνσταντίνου"
      })

    {:ok, %{user: managed}} = Professionals.create_managed_client(nutritionist.id, "Liam")

    {:ok, view, html} = live(conn, "/nutritionist/clients")
    assert html =~ "Μαρία Κωνσταντίνου"
    refute html =~ "clients.m3hungry.invalid"
    assert html =~ "Not connected yet"

    # Asking for the link again doesn't break the one already sent.
    {:ok, first} = Professionals.regenerate_claim_token(nutritionist.id, managed.id)
    render_click(view, "regenerate_link", %{"client-id" => to_string(managed.id)})
    assert Mehungry.Accounts.get_managed_user_by_claim_token(first)
    assert render(view) =~ "Links you sent before keep working"
  end

  test "roster shows 'No file yet' until a record exists, then links to it", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, _view, html} = live(conn, "/nutritionist/clients")
    assert html =~ "No file yet"

    {:ok, %{client: client}} =
      Importer.import_csv(nutritionist.id, File.read!(@fixture),
        user_id: client_user.id,
        full_name: "Maria K."
      )

    {:ok, _view, html} = live(conn, "/nutritionist/clients")
    refute html =~ "No file yet"
    assert html =~ "Printable record"
    assert html =~ "/nutritionist/records/#{client.id}"
  end

  test "roster badges a client who has unread messages", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, _} =
      Professionals.send_message(nutritionist.id, client_user.id, client_user.id, "unread!")

    {:ok, _view, html} = live(conn, "/nutritionist/clients")
    assert html =~ "Unread messages"
  end

  test "legacy /nutritionist/records redirects to /nutritionist/clients", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/nutritionist/clients"}}} =
             live(conn, "/nutritionist/records")
  end

  test "import flow: pick client → upload → preview → confirm creates a linked record", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/clients/import")

    # A record can't be headless — pick the m3hungry client first.
    view
    |> element("form[phx-change='pick_client']")
    |> render_change(%{"user_id" => to_string(client_user.id)})

    upload =
      file_input(view, "#csv-import-form", :csv, [
        %{
          name: "history.csv",
          content: File.read!(@fixture),
          type: "text/csv"
        }
      ])

    render_upload(upload, "history.csv")

    html =
      view
      |> form("#csv-import-form")
      |> render_submit()

    assert html =~ "Preview import"
    assert html =~ "Platform Client"
    assert html =~ "15"

    render_click(view, "confirm_import")

    assert [record] = Professionals.list_client_records(nutritionist.id)
    assert record.user_id == client_user.id
    assert length(Professionals.list_consultation_notes(record.id)) == 15
  end

  test "import deep-link preselects the client via ?client_id=", %{
    conn: conn,
    client_user: client_user
  } do
    {:ok, _view, html} =
      live(conn, "/nutritionist/clients/import?client_id=#{client_user.id}")

    assert html =~ "Linked to Platform Client"
  end

  test "confirm import without a selected client is refused", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/clients/import")

    upload =
      file_input(view, "#csv-import-form", :csv, [
        %{name: "history.csv", content: File.read!(@fixture), type: "text/csv"}
      ])

    render_upload(upload, "history.csv")
    view |> form("#csv-import-form") |> render_submit()

    html = render_click(view, "confirm_import")

    assert html =~ "Select the m3hungry client"
    assert Professionals.list_client_records(nutritionist.id) == []
  end

  test "record show renders intake and notes timeline", %{
    conn: conn,
    nutritionist: nutritionist,
    client_user: client_user
  } do
    {:ok, %{client: client}} =
      Importer.import_csv(nutritionist.id, File.read!(@fixture),
        user_id: client_user.id,
        full_name: "Maria K."
      )

    {:ok, _view, html} = live(conn, "/nutritionist/records/#{client.id}")
    assert html =~ "Maria K."
    assert html =~ "Intake"
    assert html =~ "Consultation notes"
    assert html =~ "24-hour recall"
  end
end
