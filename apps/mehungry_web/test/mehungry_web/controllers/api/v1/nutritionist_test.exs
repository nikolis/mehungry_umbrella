defmodule MehungryWeb.Api.V1.NutritionistTest do
  use MehungryWeb.ConnCase, async: true

  alias Mehungry.AccountsFixtures

  setup :register_and_log_in_api_user

  describe "consumer invitations (/me/invitations)" do
    test "list, accept a pending invitation", %{conn: conn, user: user} do
      nutritionist = AccountsFixtures.user_fixture()
      {:ok, _inv} = Mehungry.Professionals.invite_client(nutritionist.id, user.email, "join me")

      listed = conn |> get(~p"/api/v1/me/invitations") |> json_response(200)
      assert %{"data" => [%{"id" => inv_id, "status" => "pending"} | _]} = listed

      accepted = conn |> post(~p"/api/v1/me/invitations/#{inv_id}/accept") |> json_response(200)
      assert %{"data" => %{"status" => "accepted"}} = accepted
    end

    # Outside review D-6: the app is told when the questionnaire came with it.
    test "an invitation says whether the questionnaire came with it", %{conn: conn, user: user} do
      plain = AccountsFixtures.user_fixture()
      with_q = AccountsFixtures.user_fixture()

      {:ok, _} =
        Mehungry.Onboarding.create_question(%{
          scope: "client",
          professional_id: with_q.id,
          prompt_en: "Any food allergies?",
          question_type: "value",
          value_kind: "text",
          active: true
        })

      {:ok, _} = Mehungry.Professionals.invite_client_by_id(plain.id, user.id)

      {:ok, _} =
        Mehungry.Professionals.invite_client_by_id(with_q.id, user.id, nil, questionnaire: true)

      %{"data" => rows} = conn |> get(~p"/api/v1/me/invitations") |> json_response(200)
      by_pro = Map.new(rows, &{&1["professional"]["id"], &1["questionnaire"]})
      assert by_pro == %{plain.id => false, with_q.id => true}

      %{"data" => %{"pending_invitations" => hub}} =
        conn |> get(~p"/api/v1/me/nutritionist") |> json_response(200)

      hub_by_pro = Map.new(hub, &{&1["professional"]["professional_id"], &1["questionnaire"]})
      assert hub_by_pro == %{plain.id => false, with_q.id => true}
    end
  end

  describe "nutritionist gate" do
    test "free-tier user is forbidden", %{conn: conn} do
      assert conn |> get(~p"/api/v1/nutritionist/clients") |> json_response(403)
    end

    test "pro-tier user can list clients", %{conn: conn, user: user} do
      {:ok, _} = Mehungry.Subscriptions.upsert_subscription(user.id, %{tier: "pro"})

      assert %{"data" => clients} =
               conn |> get(~p"/api/v1/nutritionist/clients") |> json_response(200)

      assert is_list(clients)
    end

    test "pro-tier invite surfaces client_not_found as 422", %{conn: conn, user: user} do
      {:ok, _} = Mehungry.Subscriptions.upsert_subscription(user.id, %{tier: "pro"})
      conn = post(conn, ~p"/api/v1/nutritionist/invitations", %{"email" => "nobody@nowhere.test"})
      assert json_response(conn, 422)
    end

    test "a non-numeric client id is a clean 404, not a 500", %{conn: conn, user: user} do
      {:ok, _} = Mehungry.Subscriptions.upsert_subscription(user.id, %{tier: "pro"})
      assert conn |> get(~p"/api/v1/nutritionist/clients/abc") |> json_response(404)
    end
  end
end
