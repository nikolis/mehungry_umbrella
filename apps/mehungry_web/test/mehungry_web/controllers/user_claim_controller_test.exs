defmodule MehungryWeb.UserClaimControllerTest do
  @moduledoc """
  Claiming the account a nutritionist set up (`/claim/:token`). When the
  nutritionist sent their questionnaire with the invitation to join (outside
  review D-6), the new client lands on it — otherwise on the home page as before.
  """
  use MehungryWeb.ConnCase

  alias Mehungry.{Accounts, Onboarding, Professionals}

  setup do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()

    {:ok, _} =
      Onboarding.create_question(%{
        scope: "client",
        professional_id: nutritionist.id,
        prompt_en: "Any food allergies?",
        question_type: "value",
        value_kind: "text",
        active: true
      })

    %{nutritionist: nutritionist}
  end

  # Invites an unknown address and returns the claim token from the email link.
  defp invite(nutritionist, email, opts) do
    test_pid = self()

    assert {:ok, :sent} =
             Professionals.invite_by_email(
               nutritionist.id,
               email,
               nil,
               fn token ->
                 send(test_pid, {:claim_token, token})
                 "https://example.test/claim/" <> token
               end,
               opts
             )

    assert_received {:claim_token, token}
    token
  end

  defp claim(conn, token, email) do
    post(conn, "/claim/#{token}", %{
      "user" => %{"email" => email, "password" => "a valid password 1"}
    })
  end

  test "a join invitation with the questionnaire lands on it after the claim", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    token = invite(nutritionist, "newcomer@example.com", questionnaire: true)

    # The claim page stores its language; the questionnaire opens in it.
    conn = get(conn, "/claim/#{token}?lang=el")
    conn = claim(conn, token, "newcomer@example.com")

    assert redirected_to(conn) == "/el/nutritionist-onboarding/#{nutritionist.id}"

    # They are signed in as the claimed account, which is this nutritionist's client.
    user = Accounts.get_user_by_email("newcomer@example.com")
    assert get_session(conn, :user_token)
    assert Professionals.get_assignment(nutritionist.id, user.id)
  end

  test "a plain join invitation goes to the home page as before", %{
    conn: conn,
    nutritionist: nutritionist
  } do
    token = invite(nutritionist, "plain@example.com", [])

    conn = conn |> get("/claim/#{token}?lang=en") |> claim(token, "plain@example.com")

    refute redirected_to(conn) =~ "nutritionist-onboarding"
  end

  # The account is a loaded record, so the form helper would default to PUT —
  # and only POST /claim/:token is routed: the password claim answered 404.
  test "the claim form posts (no method override)", %{conn: conn, nutritionist: nutritionist} do
    token = invite(nutritionist, "poster@example.com", [])

    html = conn |> get("/claim/#{token}") |> html_response(200)

    assert html =~ ~s(action="/claim/#{token}")
    refute html =~ ~s(name="_method")
  end

  test "an invalid claim link changes nothing", %{conn: conn} do
    conn = claim(conn, "not-a-token", "nobody@example.com")

    assert redirected_to(conn) =~ "/register"
    refute get_session(conn, :user_token)
  end
end
