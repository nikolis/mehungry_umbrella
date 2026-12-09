defmodule Mehungry.Professionals.PublicProfileDetailsTest do
  @moduledoc """
  P2-07 — a fuller public profile: practice details (specialties from the
  waitlist vocabulary, languages, in person / online), city tidy-up, the
  directory leaving out placeholder bios, its new filters, and matching
  waitlist requests to profiles.
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.{NutritionistWaitlist, Professionals}
  alias Mehungry.NutritionistWaitlist.Entry
  alias Mehungry.Professionals.ProfessionalProfile

  defp profile(attrs) do
    {:ok, profile} =
      %{
        user_id: user_fixture().id,
        specialization: "Dietitian",
        display_name: "Someone",
        city: "Athens",
        bio: "Clinical dietitian helping people eat well.",
        is_public: true,
        degree: "BSc Nutrition and Dietetics"
      }
      |> Map.merge(attrs)
      |> Professionals.create_professional_profile()

    profile
  end

  defp names(profiles), do: profiles |> Enum.map(& &1.display_name) |> Enum.sort()

  describe "changeset" do
    test "specialties reuse the waitlist topics without the catch-all" do
      assert "blood_sugar" in ProfessionalProfile.specialties()
      refute "other" in ProfessionalProfile.specialties()
      assert ProfessionalProfile.specialties() -- Entry.topics() == []
    end

    test "rejects unknown specialties and languages, drops blanks and duplicates" do
      cs =
        ProfessionalProfile.changeset(%ProfessionalProfile{}, %{
          user_id: 1,
          specialization: "x",
          specialties: ["", "sports", "sports", "astrology"],
          languages: ["el", "klingon"]
        })

      assert {_, _} = cs.errors[:specialties]
      assert {_, _} = cs.errors[:languages]

      ok =
        ProfessionalProfile.changeset(%ProfessionalProfile{}, %{
          user_id: 1,
          specialization: "x",
          specialties: ["", "sports", "sports"],
          languages: ["", "el"]
        })

      assert ok.valid?
      assert Ecto.Changeset.get_change(ok, :specialties) == ["sports"]
      assert Ecto.Changeset.get_change(ok, :languages) == ["el"]
    end

    test "tidies the city name on save" do
      assert profile(%{city: "  agios   nikolaos "}).city == "Agios Nikolaos"
      assert profile(%{city: "ΑΘΗΝΑ"}).city == "Αθηνα"
      assert ProfessionalProfile.normalize_city_name("   ") == nil
    end

    test "the city filter lists one city however it was typed" do
      profile(%{display_name: "A", city: "rethymno"})
      profile(%{display_name: "B", city: "RETHYMNO "})

      assert Professionals.list_professional_cities() |> Enum.filter(&(&1 == "Rethymno")) ==
               ["Rethymno"]

      assert names(Professionals.list_public_professionals(%{city: "Rethymno"})) == ["A", "B"]
    end
  end

  describe "directory" do
    test "leaves out blank and placeholder bios, keeps short real ones" do
      profile(%{display_name: "Real", bio: "Hello"})
      profile(%{display_name: "Test", bio: "test"})
      profile(%{display_name: "Asdf", bio: "  asdf!! "})
      profile(%{display_name: "Lorem", bio: "Lorem ipsum dolor sit amet"})
      profile(%{display_name: "Dots", bio: "..."})

      assert names(Professionals.list_public_professionals()) == ["Real"]
    end

    test "filters by topic, language and mode" do
      profile(%{
        display_name: "Online GR",
        specialties: ["kidney"],
        languages: ["el"],
        consults_in_person: false,
        consults_online: true
      })

      profile(%{display_name: "Office EN", specialties: ["sports"], languages: ["en"]})

      assert names(Professionals.list_public_professionals(%{topic: "kidney"})) == ["Online GR"]

      assert names(Professionals.list_public_professionals(%{"language" => "en"})) == [
               "Office EN"
             ]

      assert names(Professionals.list_public_professionals(%{mode: "online"})) == ["Online GR"]
      assert names(Professionals.list_public_professionals(%{mode: "in_person"})) == ["Office EN"]
    end
  end

  describe "waitlist matching" do
    setup do
      profile(%{display_name: "Athens Office", city: "Athens", specialties: ["blood_sugar"]})

      profile(%{
        display_name: "Patras Online",
        city: "Patras",
        specialties: ["blood_sugar", "weight"],
        consults_online: true
      })

      profile(%{display_name: "Athens Sports", city: "Athens", specialties: ["sports"]})
      :ok
    end

    defp entry(attrs) do
      struct(%Entry{topics: [], city: nil, online_ok: false, status: "waiting"}, attrs)
    end

    test "same city and a shared topic" do
      matches = NutritionistWaitlist.matches(entry(%{topics: ["blood_sugar"], city: "athens"}))
      assert Enum.map(matches, & &1.display_name) == ["Athens Office"]
    end

    test "online ok adds online nutritionists elsewhere, same city first" do
      matches =
        NutritionistWaitlist.matches(
          entry(%{topics: ["blood_sugar"], city: "Athens", online_ok: true})
        )

      assert Enum.map(matches, & &1.display_name) == ["Athens Office", "Patras Online"]
    end

    test "online only, no city" do
      matches = NutritionistWaitlist.matches(entry(%{topics: ["weight"], online_ok: true}))
      assert Enum.map(matches, & &1.display_name) == ["Patras Online"]
    end

    test "no shared topic or only \"other\" matches nobody" do
      assert NutritionistWaitlist.matches(entry(%{topics: ["kidney"], city: "Athens"})) == []
      assert NutritionistWaitlist.matches(entry(%{topics: ["other"], city: "Athens"})) == []
    end
  end

  describe "who the directory lists (5-I)" do
    test "a dietitian title and a stated credential; a life coach is left out" do
      profile(%{display_name: "Dietitian With Degree"})

      profile(%{
        display_name: "Greek Title",
        specialization: "Διαιτολόγος - Διατροφολόγος",
        degree: nil,
        licence_number: "Α-1"
      })

      coach = profile(%{display_name: "Life Coach", specialization: "Life Coach", degree: nil})
      no_cred = profile(%{display_name: "No Credential", degree: nil})

      assert names(Professionals.list_public_professionals()) == [
               "Dietitian With Degree",
               "Greek Title"
             ]

      assert Professionals.directory_gaps(coach) == [:profession, :credential]
      assert Professionals.directory_gaps(no_cred) == [:credential]
    end

    test "PCOS is a topic" do
      assert "pcos" in ProfessionalProfile.specialties()
      profile(%{display_name: "PCOS Help", specialties: ["pcos"]})
      assert names(Professionals.list_public_professionals(%{topic: "pcos"})) == ["PCOS Help"]
    end

    test "the booking summary: lowest per-session price, free intro, next free slot" do
      p = profile(%{display_name: "Booked", timezone: "Etc/UTC"})

      {:ok, _} =
        Professionals.create_service(%{
          professional_id: p.user_id,
          kind: "session",
          name: "Session",
          duration_minutes: 60,
          price_cents: 6000
        })

      {:ok, _} =
        Professionals.create_service(%{
          professional_id: p.user_id,
          kind: "package",
          name: "Five",
          duration_minutes: 60,
          price_cents: 25_000,
          session_count: 5
        })

      {:ok, _} =
        Professionals.create_service(%{professional_id: p.user_id, kind: "intro", name: "Hello"})

      rows =
        for dow <- 0..6, do: %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[11:00:00]}

      {:ok, _} = Professionals.replace_availabilities(p.user_id, rows)

      summary = Professionals.booking_summary(p.user_id)
      assert summary.from_cents == 5000
      assert summary.free_intro?
      assert %NaiveDateTime{} = summary.next_slot
      assert NaiveDateTime.compare(summary.next_slot, NaiveDateTime.utc_now()) == :gt
    end
  end
end
