defmodule Mehungry.Accounts.RecipePartnersTest do
  # Flips global app config (partner groups, admin email), so not async.
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures

  alias Mehungry.Accounts.RecipePartners
  alias Mehungry.Social

  setup do
    previous = Application.get_env(:mehungry, :recipe_partner_groups)
    previous_admin = Application.get_env(:mehungry, :admin_email)
    previous_tracking = Application.get_env(:mehungry, :social_post_tracking)

    on_exit(fn ->
      Application.put_env(:mehungry, :recipe_partner_groups, previous || [])
      Application.put_env(:mehungry, :admin_email, previous_admin)
      Application.put_env(:mehungry, :social_post_tracking, previous_tracking)
    end)

    owner = user_fixture()
    partner = user_fixture()
    stranger = user_fixture()

    Application.put_env(:mehungry, :recipe_partner_groups, [[owner.email, partner.email]])
    Application.put_env(:mehungry, :admin_email, owner.email)

    %{owner: owner, partner: partner, stranger: stranger}
  end

  test "shared_user_ids/1 holds the whole group, or just the person", %{
    owner: owner,
    partner: partner,
    stranger: stranger
  } do
    assert Enum.sort(RecipePartners.shared_user_ids(owner.id)) ==
             Enum.sort([owner.id, partner.id])

    assert Enum.sort(RecipePartners.shared_user_ids(partner.id)) ==
             Enum.sort([owner.id, partner.id])

    assert RecipePartners.shared_user_ids(stranger.id) == [stranger.id]
  end

  test "grouped_with?/2 matches the account itself and its group, on canonical email", %{
    owner: owner,
    partner: partner,
    stranger: stranger
  } do
    assert RecipePartners.grouped_with?(owner, owner.email)
    assert RecipePartners.grouped_with?(partner, owner.email)
    assert RecipePartners.grouped_with?(partner, String.upcase(owner.email))
    refute RecipePartners.grouped_with?(stranger, owner.email)
    refute RecipePartners.grouped_with?(nil, owner.email)
    refute RecipePartners.grouped_with?(partner, nil)
  end

  test "every owner-only switch covers the owner's partners, and nobody else", %{
    owner: owner,
    partner: partner,
    stranger: stranger
  } do
    previous_platforms = Application.get_env(:mehungry, :social_platforms)
    previous_video = Application.get_env(:mehungry, :social_video_posting)

    on_exit(fn ->
      Application.put_env(:mehungry, :social_platforms, previous_platforms)
      Application.put_env(:mehungry, :social_video_posting, previous_video)
    end)

    Application.put_env(:mehungry, :social_post_tracking, :owner_only)
    Application.put_env(:mehungry, :social_video_posting, :owner_only)
    Application.put_env(:mehungry, :social_platforms, instagram: :owner_only, tiktok: :owner_only)

    for user <- [owner, partner] do
      assert Social.post_tracking_enabled?(user)
      assert Social.video_posting_enabled?(user)
      assert Social.platform_enabled?("instagram", user)
      assert Social.platform_enabled?("tiktok", user)
    end

    refute Social.post_tracking_enabled?(stranger)
    refute Social.video_posting_enabled?(stranger)
    refute Social.platform_enabled?("instagram", stranger)
    refute Social.platform_enabled?("tiktok", stranger)
  end

  test "partners may post each other's recipes; nobody else may", %{
    owner: owner,
    partner: partner,
    stranger: stranger
  } do
    recipe = Mehungry.FoodFixtures.recipe_fixture(owner)

    assert Social.check_share(owner, recipe, "facebook") == :ok
    assert Social.check_share(partner, recipe, "facebook") == :ok
    assert Social.check_share(stranger, recipe, "facebook") == {:error, :not_owner}
    assert Social.share_recipe(stranger, recipe, "facebook") == {:error, :not_owner}

    private = Mehungry.FoodFixtures.recipe_fixture(owner, %{private: true})
    assert Social.check_share(partner, private, "facebook") == {:error, :private_recipe}
  end
end
