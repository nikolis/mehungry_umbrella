defmodule MehungryWeb.NutritionistLive.InvitationsTest do
  @moduledoc """
  Smoke tests for the nutritionist invite page (`/nutritionist/invitations`):
  the search-by-name invite (the path that reaches OAuth users with no usable
  email) and the email fallback.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Accounts, Professionals, Repo, Subscriptions}

  import Swoosh.TestAssertions

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist}
  end

  defp named_user(name, attrs \\ %{}) do
    user = Mehungry.AccountsFixtures.user_fixture(attrs)
    Repo.update!(Ecto.Changeset.change(user, Map.put(attrs, :name, name)))
  end

  # The name search reaches only people who booked with this nutritionist.
  defp booked(nutritionist, user) do
    {:ok, _} =
      Professionals.create_appointment(%{
        professional_id: nutritionist.id,
        client_id: user.id,
        scheduled_at: ~N[2099-01-05 09:00:00],
        ends_at: ~N[2099-01-05 10:00:00],
        title: "Booked",
        status: "requested"
      })

    user
  end

  test "searching finds someone who booked and invites them by id", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    # A Facebook login whose only email is a synthetic placeholder — unreachable
    # by email, but findable by name once they've booked with you.
    fb_user =
      booked(nutritionist, named_user("Giorgos Papadakis", %{email: "9988@facebook.user"}))

    {:ok, view, _html} = live(conn, "/nutritionist/invitations")

    html = render_change(form(view, "form[phx-change=search_users]"), %{"query" => "giorgos"})
    assert html =~ "Giorgos Papadakis"

    view
    |> element("button[phx-click=invite_user][phx-value-id='#{fb_user.id}']")
    |> render_click()

    assert render(view) =~ "Invitation sent"

    assert [inv] = Professionals.list_sent_invitations(nutritionist.id)
    assert inv.client_id == fb_user.id
    assert inv.status == "pending"
  end

  test "the search doesn't reach platform users who never booked", %{conn: conn} do
    _stranger = named_user("Giorgos Stranger")

    {:ok, view, _html} = live(conn, "/nutritionist/invitations")

    html = render_change(form(view, "form[phx-change=search_users]"), %{"query" => "giorgos"})
    refute html =~ "Giorgos Stranger"
    assert html =~ "Nobody who booked with you matches that name"
  end

  test "an existing account and an unknown address get the same answer", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    client = Mehungry.AccountsFixtures.user_fixture()

    {:ok, view, _html} = live(conn, "/nutritionist/invitations")

    known =
      view
      |> form("form[phx-submit=invite_client]", %{"email" => client.email, "message" => ""})
      |> render_submit()

    unknown =
      view
      |> form("form[phx-submit=invite_client]", %{
        "email" => "newbie@example.com",
        "message" => ""
      })
      |> render_submit()

    # Nothing on the page tells the two apart (P1-06: no account-existence leak).
    assert known =~ "Invitation sent to #{client.email}"
    assert unknown =~ "Invitation sent to newbie@example.com"
    refute unknown =~ "No m3hungry account"

    # The existing account got a client invitation…
    assert [inv] = Professionals.list_sent_invitations(nutritionist.id)
    assert inv.client_id == client.id

    # …the unknown address an invitation to join: a managed client, a claim
    # email, and a row under "Sent invitations".
    assert [join] = Professionals.list_join_invitations(nutritionist.id)
    assert join.email == "newbie@example.com"
    assert Accounts.managed_unclaimed?(join.client)
    assert unknown =~ "Waiting for them to join"

    assert_email_sent(fn email ->
      match?({_, "newbie@example.com"}, hd(email.to)) and email.html_body =~ "/claim/"
    end)

    # Both count as pending on the dashboard.
    assert Professionals.count_pending_invitations(nutritionist.id) == 2
  end
end
