defmodule MehungryWeb.NutritionistLive.ClientNameNextStepTest do
  @moduledoc """
  Worklist 9-F: a client with no name is not named by their email; they are
  asked for a name; the Clients list shows each client's next step; a
  booking's title doesn't carry the nutritionist's own name.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment
  alias MehungryWeb.ClientNames

  setup %{conn: conn} do
    pro = user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    # A self-registered client's file is made with their email as its name.
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    %{conn: log_in_user(conn, pro), pro: pro, client: client, record: record}
  end

  test "a file named by an email counts as no name", %{client: client, record: record} do
    assert record.full_name == client.email
    assert ClientNames.missing?(client, record)
    refute ClientNames.missing?(client, %{full_name: "Eleni S."})
    assert ClientNames.name_or(client, record, "the client") == "the client"

    # Once the account has a name, it wins over the email on the file.
    assert ClientNames.name(%{client | name: "Eleni Sotiriou"}, record) == "Eleni Sotiriou"
  end

  test "the file says so and asks for a name; the list shows the next step", %{
    conn: conn,
    client: client
  } do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
    assert has_element?(view, "#client-name-missing", "No name")
    assert has_element?(view, "#next-step", "Add their name")

    view |> element("#client-name-missing") |> render_click()
    assert has_element?(view, ~s(input[name="client[full_name]"][value=""]))

    {:ok, list, _html} = live(conn, ~p"/nutritionist/clients")
    assert render(list) =~ "No name yet"
    assert render(list) =~ "Next: add their name"

    {:ok, banner, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}/client-view")
    refute render(banner) =~ client.email
  end

  test "the client is asked for their name on their hub", %{client: client} do
    conn = log_in_user(build_conn(), client)
    {:ok, view, _html} = live(conn, "/en/my-nutritionist")
    assert has_element?(view, "#ask-name")

    view |> form("#ask-name", %{name: "Eleni Sotiriou"}) |> render_submit()
    refute has_element?(view, "#ask-name")
    assert Repo.reload!(client).name == "Eleni Sotiriou"
  end
end
