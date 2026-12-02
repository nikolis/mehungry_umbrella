defmodule Mehungry.SocialTest do
  # Flips global app config, so not async.
  use ExUnit.Case, async: false

  alias Mehungry.Social

  setup do
    previous = Application.get_env(:mehungry, :social_platforms)
    previous_disabled = Application.get_env(:mehungry, :social_platforms_disabled)

    on_exit(fn ->
      Application.put_env(:mehungry, :social_platforms, previous)

      if previous_disabled,
        do: Application.put_env(:mehungry, :social_platforms_disabled, previous_disabled),
        else: Application.delete_env(:mehungry, :social_platforms_disabled)
    end)

    Application.put_env(:mehungry, :social_platforms,
      facebook: true,
      instagram: :owner_only,
      pinterest: false
    )

    owner = %{email: Application.get_env(:mehungry, :admin_email)}
    %{owner: owner, other: %{email: "someone@example.com"}}
  end

  test "an owner-only platform is on for the owner alone", %{owner: owner, other: other} do
    assert Social.platform_enabled?("instagram", owner)
    refute Social.platform_enabled?("instagram", other)
    refute Social.platform_enabled?("instagram", nil)

    # With no acting person (bot publisher, anonymous menus) it is off.
    refute Social.platform_enabled?("instagram")
    refute "instagram" in Social.enabled_platforms()
  end

  test "plain on/off settings ignore who is asking", %{owner: owner, other: other} do
    assert Social.platform_enabled?("facebook")
    assert Social.platform_enabled?("facebook", other)
    refute Social.platform_enabled?("pinterest")
    refute Social.platform_enabled?("pinterest", owner)
    refute Social.platform_enabled?("myspace", owner)
  end

  test "the runtime kill switch beats every setting", %{owner: owner} do
    Application.put_env(:mehungry, :social_platforms_disabled, [:instagram, :facebook])

    refute Social.platform_enabled?("instagram", owner)
    refute Social.platform_enabled?("facebook")
  end
end
