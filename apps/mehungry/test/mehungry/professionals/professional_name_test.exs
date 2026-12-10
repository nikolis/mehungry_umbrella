defmodule Mehungry.Professionals.ProfessionalNameTest do
  @moduledoc "8-A: the name a client sees for a nutritionist is never their email."
  use Mehungry.DataCase

  alias Mehungry.{Professionals, Repo}

  defp pro(name) do
    user = Mehungry.AccountsFixtures.user_fixture()
    user = Repo.update!(Ecto.Changeset.change(user, name: name))
    user
  end

  defp loaded(user), do: Repo.preload(user, [:professional_profile, :user_profile], force: true)

  test "the professional profile's display name comes first" do
    user = pro("Account Name")

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: user.id,
        display_name: "Dr. Shown",
        specialization: "Clinical"
      })

    assert Professionals.professional_name(loaded(user)) == "Dr. Shown"
    assert Professionals.professional_display_name(user.id) == "Dr. Shown"
  end

  test "falls back to the account name, then nil — never the email" do
    assert Professionals.professional_name(loaded(pro("Account Name"))) == "Account Name"

    nameless = loaded(pro(nil))
    assert Professionals.professional_name(nameless) == nil
    assert Professionals.professional_display_name(nameless.id) == "Your nutritionist"
  end

  test "associations that aren't loaded are skipped" do
    user = pro("Account Name")

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: user.id,
        display_name: "Dr. Shown",
        specialization: "Clinical"
      })

    assert Professionals.professional_name(user) == "Account Name"
  end
end
