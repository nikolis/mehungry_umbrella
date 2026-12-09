defmodule MehungryWeb.NutritionistLive.ProfileEditTest do
  @moduledoc """
  Tests for the nutritionist profile editor (`/nutritionist/profile`), focused on
  the professional-photo picker: it renders the uploader, shows the current
  photo, and the Remove-photo flow clears `photo_url` on save.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Subscriptions}

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(nutritionist.id)
    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist}
  end

  defp create_profile(user_id, attrs \\ %{}) do
    {:ok, profile} =
      Professionals.create_professional_profile(
        Map.merge(
          %{
            user_id: user_id,
            display_name: "Dr. Test",
            specialization: "Clinical",
            city: "Athens",
            bio: "Experienced clinical dietitian helping clients eat well."
          },
          attrs
        )
      )

    profile
  end

  test "the editor renders the photo uploader", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/nutritionist/profile")

    assert html =~ "Profile photo"
    # the live_file_input is present
    assert html =~ ~s(type="file")
  end

  test "an existing photo is shown and offers removal", %{conn: conn, nutritionist: nutritionist} do
    create_profile(nutritionist.id, %{
      photo_url: "https://example.com/storage/profile_photos/a.jpg"
    })

    {:ok, _view, html} = live(conn, "/nutritionist/profile")

    assert html =~ "https://example.com/storage/profile_photos/a.jpg"
    assert html =~ "Remove photo"
  end

  test "no photo falls back to the display-name initial, no Remove action", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/nutritionist/profile")

    refute html =~ "Remove photo"
  end

  test "Remove photo then save clears photo_url", %{conn: conn, nutritionist: nutritionist} do
    create_profile(nutritionist.id, %{
      photo_url: "https://example.com/storage/profile_photos/a.jpg"
    })

    {:ok, view, _html} = live(conn, "/nutritionist/profile")

    # Arm removal, then confirm the pending-removal notice appears.
    html = view |> element("button", "Remove photo") |> render_click()
    assert html =~ "removed when you save"

    view
    |> form("#profile-form",
      professional_profile: %{"display_name" => "Dr. Test", "specialization" => "Clinical"}
    )
    |> render_submit()

    assert Professionals.get_professional_profile(nutritionist.id).photo_url == nil
  end

  test "Remove photo can be undone before saving", %{conn: conn, nutritionist: nutritionist} do
    create_profile(nutritionist.id, %{
      photo_url: "https://example.com/storage/profile_photos/a.jpg"
    })

    {:ok, view, _html} = live(conn, "/nutritionist/profile")

    view |> element("button", "Remove photo") |> render_click()
    html = view |> element("button", "Keep current photo") |> render_click()

    # Back to showing the photo + the Remove action, no pending-removal notice.
    assert html =~ "https://example.com/storage/profile_photos/a.jpg"
    refute html =~ "removed when you save"
  end

  describe "timezone" do
    test "the picker lists IANA zones and flags a profile with none saved", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/nutritionist/profile")

      assert html =~ ~s(<option value="Europe/London">)
      assert html =~ "treated as UTC"
    end

    test "saving stores the chosen timezone", %{conn: conn, nutritionist: nutritionist} do
      create_profile(nutritionist.id)

      {:ok, view, _html} = live(conn, "/nutritionist/profile")

      html =
        view
        |> form("#profile-form",
          professional_profile: %{
            "display_name" => "Dr. Test",
            "specialization" => "Clinical",
            "timezone" => "Europe/London"
          }
        )
        |> render_submit()

      assert Professionals.get_professional_profile(nutritionist.id).timezone == "Europe/London"
      refute html =~ "treated as UTC"
    end
  end

  describe "practice details and credentials (P2-07)" do
    test "saving stores specialties, languages, modality and credentials", %{
      conn: conn,
      nutritionist: nutritionist
    } do
      create_profile(nutritionist.id)

      {:ok, view, html} = live(conn, "/nutritionist/profile")
      assert html =~ "Your practice"
      assert html =~ "Credentials"

      view
      |> form("#profile-form",
        professional_profile: %{
          "display_name" => "Dr. Test",
          "specialization" => "Clinical",
          "city" => "  thessaloniki  ",
          "specialties" => ["", "blood_sugar", "kidney"],
          "languages" => ["", "el", "en"],
          "consults_in_person" => "true",
          "consults_online" => "true",
          "degree" => "BSc Dietetics",
          "licence_number" => "A-77",
          "registration_body" => "ΠΣΔΔ",
          "registration_number" => "1234"
        }
      )
      |> render_submit()

      profile = Professionals.get_professional_profile(nutritionist.id)
      assert profile.specialties == ["blood_sugar", "kidney"]
      assert profile.languages == ["el", "en"]
      assert profile.consults_online
      assert profile.degree == "BSc Dietetics"
      assert profile.licence_number == "A-77"
      assert profile.registration_body == "ΠΣΔΔ"
      # Cities are tidied on save so the directory lists each once.
      assert profile.city == "Thessaloniki"
    end

    test "unchecking every specialty clears the list", %{conn: conn, nutritionist: nutritionist} do
      create_profile(nutritionist.id, %{specialties: ["sports"]})

      {:ok, view, _html} = live(conn, "/nutritionist/profile")

      view
      |> form("#profile-form",
        professional_profile: %{"display_name" => "Dr. Test", "specialties" => [""]}
      )
      |> render_submit()

      assert Professionals.get_professional_profile(nutritionist.id).specialties == []
    end
  end

  describe "weekly hours, days off and saving (P2-08)" do
    test "a split shift saves as two windows on the day", %{conn: conn, nutritionist: n} do
      create_profile(n.id)
      {:ok, view, html} = live(conn, "/nutritionist/profile")

      # Native selects from 06:00 to 22:00; a day that is off has disabled selects.
      assert html =~ ~s(<option value="06:00")
      refute html =~ ~s(<option value="05:45")
      assert has_element?(view, ~s(#day-1 select[disabled]))

      view
      |> form("#profile-form", %{"availability" => %{"1" => %{"enabled" => "true"}}})
      |> render_change()

      refute has_element?(view, ~s(#day-1 select[disabled]))
      view |> element(~s(#day-1 button[phx-click="add_window"])) |> render_click()

      view
      |> form("#profile-form", %{
        "professional_profile" => %{"display_name" => "Dr. Test"},
        "availability" => %{
          "1" => %{
            "enabled" => "true",
            "windows" => %{
              "0" => %{"start" => "09:00", "end" => "14:00"},
              "1" => %{"start" => "17:00", "end" => "21:00"}
            }
          }
        }
      })
      |> render_submit()

      assert [
               %{day_of_week: 1, start_time: ~T[09:00:00], end_time: ~T[14:00:00]},
               %{day_of_week: 1, start_time: ~T[17:00:00], end_time: ~T[21:00:00]}
             ] = Professionals.list_availabilities(n.id)
    end

    test "overlapping hours are refused and nothing is saved", %{conn: conn, nutritionist: n} do
      create_profile(n.id)
      {:ok, view, _html} = live(conn, "/nutritionist/profile")

      view
      |> form("#profile-form", %{"availability" => %{"2" => %{"enabled" => "true"}}})
      |> render_change()

      view |> element(~s(#day-2 button[phx-click="add_window"])) |> render_click()

      html =
        view
        |> form("#profile-form", %{
          "professional_profile" => %{"display_name" => "Changed"},
          "availability" => %{
            "2" => %{
              "enabled" => "true",
              "windows" => %{
                "0" => %{"start" => "09:00", "end" => "14:00"},
                "1" => %{"start" => "13:00", "end" => "18:00"}
              }
            }
          }
        })
        |> render_submit()

      assert html =~ "These hours overlap."
      assert Professionals.list_availabilities(n.id) == []
      assert Professionals.get_professional_profile(n.id).display_name == "Dr. Test"
    end

    test "days off are added and removed straight away", %{conn: conn, nutritionist: n} do
      create_profile(n.id)
      {:ok, view, _html} = live(conn, "/nutritionist/profile")
      day = Date.add(Date.utc_today(), 10)

      view
      |> form("#day-off-form", %{
        "blocked_date" => %{"starts_on" => Date.to_iso8601(day), "reason" => "Holiday"}
      })
      |> render_submit()

      assert [%{reason: "Holiday"} = blocked] = Professionals.list_blocked_dates(n.id)
      assert has_element?(view, "#day-off-#{blocked.id}", "Holiday")

      view |> element("#day-off-#{blocked.id} button") |> render_click()
      assert Professionals.list_blocked_dates(n.id) == []
    end

    test "after saving a public profile, a View public profile button", %{
      conn: conn,
      nutritionist: n
    } do
      create_profile(n.id, %{is_public: true})
      {:ok, view, html} = live(conn, "/nutritionist/profile")
      refute html =~ "saved-banner"

      html =
        view
        |> form("#profile-form", professional_profile: %{"display_name" => "Dr. Test"})
        |> render_submit()

      assert html =~ "saved-banner"
      assert html =~ "View public profile"
    end
  end

  test "a public page not in the directory says what's missing (5-I)", %{
    conn: conn,
    nutritionist: user
  } do
    create_profile(user.id, %{is_public: true, specialization: "Life Coach"})

    {:ok, view, _html} = live(conn, ~p"/nutritionist/profile")
    gaps = view |> element("#directory-gaps") |> render()
    assert gaps =~ "say so in their title"
    assert gaps =~ "give a degree, a licence number"

    {:ok, _} =
      Professionals.update_professional_profile(
        Professionals.get_professional_profile(user.id),
        %{
          specialization: "Clinical dietitian",
          degree: "BSc Dietetics"
        }
      )

    {:ok, view, _html} = live(conn, ~p"/nutritionist/profile")
    refute has_element?(view, "#directory-gaps")
  end
end
