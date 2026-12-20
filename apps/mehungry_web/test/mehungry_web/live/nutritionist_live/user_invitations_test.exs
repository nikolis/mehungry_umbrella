defmodule MehungryWeb.NutritionistLive.UserInvitationsTest do
  @moduledoc """
  The client-facing invitations page (`/notifications/invitations`) shows the
  client's current nutritionist and lets them undo the link themselves.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.Professionals

  setup do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()
    client = Mehungry.AccountsFixtures.user_fixture()
    %{nutritionist: nutritionist, client: client}
  end

  defp link_client(nutritionist, client) do
    {:ok, inv} = Professionals.invite_client_by_id(nutritionist.id, client.id)
    {:ok, _assignment} = Professionals.accept_invitation(inv.id, client.id)
    :ok
  end

  test "shows the linked nutritionist and removes the link on click",
       %{conn: conn, nutritionist: nutritionist, client: client} do
    :ok = link_client(nutritionist, client)

    {:ok, view, html} = live(log_in_user(conn, client), ~p"/notifications/invitations")

    assert html =~ "Your current nutritionist"
    # 8-A: a nutritionist with no name set is "Your nutritionist", never their email.
    assert render(view) =~ "Your nutritionist"
    refute render(view) =~ nutritionist.email

    view |> element("button", "Remove") |> render_click()

    assert render(view) =~ "Nutritionist removed."
    assert is_nil(Professionals.get_assignment_for_client(client.id))
  end

  test "shows no nutritionist banner when the client is unlinked",
       %{conn: conn, client: client} do
    {:ok, _view, html} = live(log_in_user(conn, client), ~p"/notifications/invitations")

    refute html =~ "Your current nutritionist"
  end

  # ── The questionnaire came with the invitation (outside review D-6) ──────────

  defp question_for(nutritionist) do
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

  test "accepting an invitation that carries the questionnaire leads to it",
       %{conn: conn, nutritionist: nutritionist, client: client} do
    question_for(nutritionist)

    {:ok, inv} =
      Professionals.invite_client_by_id(nutritionist.id, client.id, nil, questionnaire: true)

    {:ok, view, html} = live(log_in_user(conn, client), ~p"/notifications/invitations")
    assert html =~ "They also sent you their questionnaire"

    view
    |> element("button[phx-click=accept_invitation][phx-value-id='#{inv.id}']")
    |> render_click()

    {path, flash} = assert_redirect(view)
    assert path =~ "/nutritionist-onboarding/#{nutritionist.id}"
    assert flash["info"] =~ "One more step: their questionnaire"
  end

  test "accepting a plain invitation stays on the page",
       %{conn: conn, nutritionist: nutritionist, client: client} do
    question_for(nutritionist)
    {:ok, inv} = Professionals.invite_client_by_id(nutritionist.id, client.id)

    {:ok, view, html} = live(log_in_user(conn, client), ~p"/notifications/invitations")
    refute html =~ "They also sent you their questionnaire"

    html =
      view
      |> element("button[phx-click=accept_invitation][phx-value-id='#{inv.id}']")
      |> render_click()

    assert html =~ "You now have a nutritionist!"
    assert html =~ "Your current nutritionist"
  end

  test "someone else's invitation cannot be accepted",
       %{conn: conn, nutritionist: nutritionist, client: client} do
    question_for(nutritionist)
    intruder = Mehungry.AccountsFixtures.user_fixture()

    {:ok, inv} =
      Professionals.invite_client_by_id(nutritionist.id, client.id, nil, questionnaire: true)

    {:ok, view, _html} = live(log_in_user(conn, intruder), ~p"/notifications/invitations")
    html = render_click(view, "accept_invitation", %{"id" => to_string(inv.id)})

    assert html =~ "Could not accept invitation."
    refute Professionals.get_assignment(nutritionist.id, intruder.id)
  end
end
