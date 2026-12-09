defmodule MehungryWeb.NutritionistLive.ClientIdentityTest do
  @moduledoc """
  Worklist 5-D on the client file: the name the nutritionist entered is used,
  one connection status says whether the client can see what they send, and a
  client with no login gets their link from the header — never a placeholder
  address.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Accounts, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist}
  end

  test "a connected client is named as on the file and shown as connected", ctx do
    client = Mehungry.AccountsFixtures.user_fixture()
    client = Repo.update!(Ecto.Changeset.change(client, name: "maria.k.test"))

    Repo.insert!(%TutorClientAssignment{
      professional_id: ctx.nutritionist.id,
      client_id: client.id
    })

    {:ok, _} =
      Professionals.create_client_record(%{
        professional_id: ctx.nutritionist.id,
        user_id: client.id,
        full_name: "Μαρία Κωνσταντίνου"
      })

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{client.id}")
    header = view |> element("h1") |> render()
    assert header =~ "Μαρία Κωνσταντίνου"
    refute header =~ "maria.k.test"

    status = view |> element("#client-connection") |> render()
    assert status =~ "Connected"
    assert status =~ client.email

    {:ok, _view, html} = live(ctx.conn, "/nutritionist/clients/#{client.id}/calendar")
    assert html =~ "Μαρία Κωνσταντίνου"
  end

  test "a client with no login: no placeholder address, and their link from the header", ctx do
    {:ok, %{user: managed}} = Professionals.create_managed_client(ctx.nutritionist.id, "Liam")
    assert Accounts.placeholder_email?(managed.email)

    {:ok, view, html} = live(ctx.conn, "/nutritionist/clients/#{managed.id}")
    refute html =~ "clients.m3hungry.invalid"
    assert view |> element("#client-connection") |> render() =~ "Not connected yet"

    view |> element("#get-claim-link") |> render_click()
    link = view |> element("#client-claim-link input") |> render()
    assert link =~ "/claim/"
  end

  test "earlier links can be cancelled, and removing the client cancels them", ctx do
    {:ok, %{user: managed, claim_token: first}} =
      Professionals.create_managed_client(ctx.nutritionist.id, "Liam")

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{managed.id}")
    view |> element("#get-claim-link") |> render_click()
    # Asking again leaves the first link working.
    assert Accounts.get_managed_user_by_claim_token(first)

    html = view |> element("#reset-claim-links") |> render_click()
    assert html =~ "Earlier links no longer work"
    refute Accounts.get_managed_user_by_claim_token(first)

    [_, latest] =
      Regex.run(~r{/claim/([^"]+)"}, view |> element("#client-claim-link input") |> render())

    assert Accounts.get_managed_user_by_claim_token(latest)

    {:ok, _} = Professionals.remove_client(ctx.nutritionist.id, managed.id)
    refute Accounts.get_managed_user_by_claim_token(latest)
  end
end
