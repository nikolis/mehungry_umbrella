defmodule MehungryWeb.NutritionistLive.LapsedSubscriptionTest do
  @moduledoc """
  Worklist P1-08, as people see it: a lapsed nutritionist's public page is a
  real 404, and they are sent to renew Pro with a message saying what happened
  to their practice (not dropped on the consumer home page).
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Subscriptions}

  setup do
    pro = Mehungry.AccountsFixtures.user_fixture()

    {:ok, profile} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        specialization: "Clinical Dietitian",
        display_name: "Lapsed Dietitian",
        city: "Athens",
        bio: "Clinical dietitian helping clients eat well.",
        is_public: true
      })

    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "free", status: "canceled"})
    %{pro: pro, profile: profile}
  end

  test "their public page is a 404", %{conn: conn, profile: profile} do
    assert_raise Ecto.NoResultsError, fn ->
      live(conn, ~p"/nutritionists/#{profile.slug}")
    end
  end

  test "opening the workspace sends them to renew, saying what it means", %{conn: conn, pro: pro} do
    assert {:error, {:redirect, %{to: "/upgrade?plan=pro", flash: %{"error" => message}}}} =
             live(log_in_user(conn, pro), "/nutritionist")

    assert message =~ "Your Pro subscription has ended"
    assert message =~ "clients can't book you"
  end
end
