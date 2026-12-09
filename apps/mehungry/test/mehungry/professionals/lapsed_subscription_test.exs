defmodule Mehungry.Professionals.LapsedSubscriptionTest do
  @moduledoc """
  Worklist P1-08: when a nutritionist's Pro subscription ends, their public
  profile disappears from every public surface and nobody can book them — they
  can no longer open the workspace to answer.
  """
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Subscriptions}

  setup do
    pro = user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})

    {:ok, profile} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        specialization: "Clinical Dietitian",
        display_name: "Lapsing Dietitian",
        city: "Athens",
        bio: "Clinical dietitian helping clients eat well.",
        handle: "lapsing",
        is_public: true,
        degree: "BSc Nutrition and Dietetics"
      })

    {:ok, _} =
      Professionals.replace_availabilities(pro.id, [
        %{day_of_week: 0, start_time: ~T[09:00:00], end_time: ~T[17:00:00]}
      ])

    %{pro: pro, profile: profile}
  end

  defp lapse(pro),
    do: Subscriptions.upsert_subscription(pro.id, %{tier: "free", status: "canceled"})

  defp listed?(profile),
    do: Enum.any?(Professionals.list_public_professionals(), &(&1.id == profile.id))

  test "while on Pro the profile is public everywhere", %{profile: profile} do
    assert listed?(profile)
    assert Professionals.get_public_professional_by_slug(profile.slug)
    assert Professionals.get_public_professional_by_handle("lapsing")
    assert "Athens" in Professionals.list_professional_cities()
  end

  test "once the subscription ends the profile drops out of every public surface", %{
    pro: pro,
    profile: profile
  } do
    {:ok, _} = lapse(pro)

    refute Subscriptions.nutritionist?(pro.id)
    assert Subscriptions.lapsed_nutritionist?(pro.id)
    refute listed?(profile)
    refute Professionals.get_public_professional_by_slug(profile.slug)
    refute Professionals.get_public_professional_by_handle("lapsing")
    refute "Athens" in Professionals.list_professional_cities()
  end

  test "their published articles go with it", %{pro: pro, profile: profile} do
    {:ok, article} =
      Professionals.create_article(%{
        "professional_profile_id" => profile.id,
        "title" => "Eating for steady glucose"
      })

    {:ok, _} = Professionals.publish_article(article)
    assert Professionals.get_published_article_by_slug(article.slug)

    {:ok, _} = lapse(pro)
    refute Professionals.get_published_article_by_slug(article.slug)
  end

  test "nobody can book them, not even a connected client", %{pro: pro} do
    client = user_fixture()
    today = Date.utc_today()
    [slot | _] = Professionals.available_slots(pro.id, today, Date.add(today, 14))

    {:ok, _} = lapse(pro)

    assert {:error, :not_found} = Professionals.request_appointment(pro.id, client.id, slot)
  end

  test "renewing brings everything back", %{pro: pro, profile: profile} do
    {:ok, _} = lapse(pro)
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})

    assert listed?(profile)
    refute Subscriptions.lapsed_nutritionist?(pro.id)
  end
end
