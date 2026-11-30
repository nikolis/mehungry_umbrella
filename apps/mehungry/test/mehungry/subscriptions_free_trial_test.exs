defmodule Mehungry.SubscriptionsFreeTrialTest do
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.{Accounts, Repo, Subscriptions}

  defp confirm(user) do
    user |> Accounts.User.confirm_changeset() |> Repo.update!()
  end

  test "an unconfirmed free user gets no meal plans" do
    user = user_fixture()
    assert Subscriptions.check_quota(user.id, "meal_plan") == {:error, :quota_exceeded}
    assert Subscriptions.quota_status(user.id, "meal_plan") == {0, 0}
  end

  test "a confirmed free user gets 2 meal plans in total, then must subscribe" do
    user = user_fixture() |> confirm()

    assert Subscriptions.quota_status(user.id, "meal_plan") == {0, 2}
    assert Subscriptions.check_quota(user.id, "meal_plan") == :ok
    # an in-flight run counts against the trial
    assert Subscriptions.check_quota(user.id, "meal_plan", 2) == {:error, :quota_exceeded}

    Subscriptions.record_usage(user.id, "meal_plan")
    assert Subscriptions.check_quota(user.id, "meal_plan") == :ok

    Subscriptions.record_usage(user.id, "meal_plan")
    assert Subscriptions.quota_status(user.id, "meal_plan") == {2, 2}
    assert Subscriptions.check_quota(user.id, "meal_plan") == {:error, :quota_exceeded}
  end

  test "the trial is lifetime: usage from previous months still counts" do
    user = user_fixture() |> confirm()
    long_ago = ~N[2020-01-01 00:00:00]

    for _ <- 1..2 do
      %Subscriptions.AiUsage{}
      |> Subscriptions.AiUsage.changeset(%{
        user_id: user.id,
        feature: "meal_plan",
        used_at: long_ago
      })
      |> Repo.insert!()
    end

    assert Subscriptions.check_quota(user.id, "meal_plan") == {:error, :quota_exceeded}
  end

  test "the trial covers only own meal plans" do
    user = user_fixture() |> confirm()
    assert Subscriptions.check_quota(user.id, "recipe_generation") == {:error, :quota_exceeded}
  end

  test "a Plus subscriber keeps the monthly limit" do
    user = user_fixture() |> confirm()
    {:ok, _} = Subscriptions.grant_plus(user.id)
    assert Subscriptions.quota_status(user.id, "meal_plan") == {0, 4}
  end
end
