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
    |> form("form.profile-form",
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
        |> form("form.profile-form",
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
      |> form("form.profile-form",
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
      |> form("form.profile-form",
        professional_profile: %{"display_name" => "Dr. Test", "specialties" => [""]}
      )
      |> render_submit()

      assert Professionals.get_professional_profile(nutritionist.id).specialties == []
    end
  end
end
