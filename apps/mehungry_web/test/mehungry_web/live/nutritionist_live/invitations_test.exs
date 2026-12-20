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

  # ── Invite and send questionnaire (outside review D-6) ───────────────────────

  defp client_question(nutritionist) do
    {:ok, question} =
      Mehungry.Onboarding.create_question(%{
        scope: "client",
        professional_id: nutritionist.id,
        prompt_en: "Any food allergies?",
        question_type: "value",
        value_kind: "text",
        active: true
      })

    question
  end

  test "without a questionnaire there is only the plain invite button", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/nutritionist/invitations")

    refute has_element?(view, "button[name=with_questionnaire]")
    assert has_element?(view, "form[phx-submit=invite_client] button[type=submit]")
  end

  test "the questionnaire button sends it with the invitation; the plain one does not", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    client_question(nutritionist)
    with_q = Mehungry.AccountsFixtures.user_fixture()
    plain = Mehungry.AccountsFixtures.user_fixture()

    {:ok, view, _html} = live(conn, "/nutritionist/invitations")

    # The questionnaire button comes first, so Enter sends it.
    assert view
           |> element("form[phx-submit=invite_client] button[type=submit]:first-of-type")
           |> render() =~ "Invite and send questionnaire"

    html =
      view
      |> form("form[phx-submit=invite_client]", %{"email" => with_q.email, "message" => ""})
      |> put_submitter("button[name=with_questionnaire]")
      |> render_submit()

    assert html =~ "Invitation and questionnaire sent to #{with_q.email}"

    html =
      view
      |> form("form[phx-submit=invite_client]", %{"email" => plain.email, "message" => ""})
      |> render_submit()

    assert html =~ "Invitation sent to #{plain.email}"

    by_client = Map.new(Professionals.list_sent_invitations(nutritionist.id), &{&1.client_id, &1})
    assert %DateTime{} = by_client[with_q.id].questionnaire_requested_at
    assert by_client[plain.id].questionnaire_requested_at == nil

    # One row carries the badge.
    assert html |> String.split("With questionnaire") |> length() == 2
  end

  test "with the questionnaire, a known and an unknown address get the same answer", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    client_question(nutritionist)
    client = Mehungry.AccountsFixtures.user_fixture()

    {:ok, view, _html} = live(conn, "/nutritionist/invitations")

    submit = fn email ->
      view
      |> form("form[phx-submit=invite_client]", %{"email" => email, "message" => ""})
      |> put_submitter("button[name=with_questionnaire]")
      |> render_submit()
    end

    assert submit.(client.email) =~ "Invitation and questionnaire sent to #{client.email}"
    unknown = submit.("newbie@example.com")
    assert unknown =~ "Invitation and questionnaire sent to newbie@example.com"

    assert [%{questionnaire_requested_at: %DateTime{}}] =
             Professionals.list_join_invitations(nutritionist.id)

    # Both rows carry the badge.
    assert unknown |> String.split("With questionnaire") |> length() == 3

    assert_email_sent(fn email ->
      match?({_, "newbie@example.com"}, hd(email.to)) and
        email.text_body =~ "their questionnaire will be waiting for you"
    end)
  end

  test "a person who booked can be invited with the questionnaire from the search", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    client_question(nutritionist)
    booker = booked(nutritionist, named_user("Katerina Booker"))

    {:ok, view, _html} = live(conn, "/nutritionist/invitations")
    render_change(form(view, "form[phx-change=search_users]"), %{"query" => "katerina"})

    html =
      view
      |> element(
        "button[phx-click=invite_user][phx-value-id='#{booker.id}'][phx-value-questionnaire]"
      )
      |> render_click()

    assert html =~ "Invitation and questionnaire sent."
    assert [inv] = Professionals.list_sent_invitations(nutritionist.id)
    assert %DateTime{} = inv.questionnaire_requested_at
  end
end
