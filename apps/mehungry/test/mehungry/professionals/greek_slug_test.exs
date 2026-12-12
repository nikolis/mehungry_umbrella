defmodule Mehungry.Professionals.GreekSlugTest do
  @moduledoc """
  Greek names and titles get readable URLs (found by the workspace tutorials,
  2026-12-12): slugify used to strip every non-ASCII letter, so "Ελένη
  Παπαδάκη" got the slug "" and the next such profile "-1".
  """
  use Mehungry.DataCase, async: true

  alias Mehungry.{Professionals, Repo}
  alias Mehungry.Professionals.ProfessionalProfile

  describe "slugify/2" do
    test "transliterates Greek" do
      assert ProfessionalProfile.slugify("Ελένη Παπαδάκη") == "eleni-papadaki"

      assert ProfessionalProfile.slugify("Ουρανία Ευαγγέλου, Κλινική Διαιτολόγος") ==
               "ourania-evangelou-kliniki-diaitologos"

      assert ProfessionalProfile.slugify("Χρήστος Ψαράς") == "christos-psaras"
    end

    test "keeps Latin names as before" do
      assert ProfessionalProfile.slugify("Dr. Maria Nikolaou, RD") == "dr-maria-nikolaou-rd"
      assert ProfessionalProfile.slugify("Low FODMAP διατροφή") == "low-fodmap-diatrofi"
    end

    test "falls back when nothing usable is left" do
      assert ProfessionalProfile.slugify("🥗 !!", "nutritionist") == "nutritionist"
      assert ProfessionalProfile.slugify("🥗") == ""
    end
  end

  test "an all-Greek profile gets a Greek-derived slug, and a second one is disambiguated" do
    a = Mehungry.AccountsFixtures.user_fixture()
    b = Mehungry.AccountsFixtures.user_fixture()

    {:ok, p1} =
      Professionals.create_professional_profile(%{
        user_id: a.id,
        display_name: "Ελένη Παπαδάκη",
        specialization: "Διαιτολόγος"
      })

    {:ok, p2} =
      Professionals.create_professional_profile(%{
        user_id: b.id,
        display_name: "Ελένη Παπαδάκη",
        specialization: "Διαιτολόγος"
      })

    assert p1.slug == "eleni-papadaki"
    assert p2.slug == "eleni-papadaki-1"
  end

  test "a broken slug from before the fix is regenerated on the next save" do
    user = Mehungry.AccountsFixtures.user_fixture()

    {:ok, profile} =
      Professionals.create_professional_profile(%{
        user_id: user.id,
        display_name: "Ελένη Παπαδάκη",
        specialization: "Διαιτολόγος"
      })

    profile = Repo.update!(Ecto.Changeset.change(profile, slug: "-1"))

    {:ok, profile} =
      Professionals.update_professional_profile(profile, %{bio: "Κλινική διαιτολόγος."})

    assert profile.slug == "eleni-papadaki"
  end

  test "a Greek article title gets a readable slug" do
    user = Mehungry.AccountsFixtures.user_fixture()

    {:ok, profile} =
      Professionals.create_professional_profile(%{
        user_id: user.id,
        display_name: "Eleni",
        specialization: "Dietitian"
      })

    {:ok, article} =
      Professionals.create_article(%{
        professional_profile_id: profile.id,
        title: "Διατροφή στο ευερέθιστο έντερο"
      })

    assert article.slug == "diatrofi-sto-everethisto-entero"
  end
end
