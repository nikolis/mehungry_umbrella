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

  describe "practice logo (C-10)" do
    # Storage calls made by these tests (presign, delete) go to a spy, never
    # to the network. The module is not async, so pinning the seam is safe.
    defmodule StorageSpy do
      alias Mehungry.Storage.Supabase

      def public_url(key, opts \\ []), do: Supabase.public_url(key, opts)

      def signed_upload(key, _opts) do
        {:ok,
         %{
           method: "PUT",
           url: "https://test.supabase.co/storage/v1/object/upload/sign/media/#{key}",
           headers: %{},
           key: key,
           public_url: Supabase.public_url(key, [])
         }}
      end

      def delete(key, _opts \\ []) do
        # Called from the LiveView process: report to the test process.
        send(Application.get_env(:mehungry, :storage_spy_test_pid), {:storage_delete, key})
        {:ok, :deleted}
      end
    end

    setup do
      prev = Application.get_env(:mehungry, :storage_impl)
      Application.put_env(:mehungry, :storage_impl, StorageSpy)
      Application.put_env(:mehungry, :storage_spy_test_pid, self())

      on_exit(fn ->
        Application.delete_env(:mehungry, :storage_spy_test_pid)

        if prev,
          do: Application.put_env(:mehungry, :storage_impl, prev),
          else: Application.delete_env(:mehungry, :storage_impl)
      end)

      %{logo: Mehungry.Storage.public_url("practice_logos/a.png")}
    end

    defp save_profile_form(view) do
      view
      |> form("#profile-form",
        professional_profile: %{"display_name" => "Dr. Test", "specialization" => "Clinical"}
      )
      |> render_submit()
    end

    test "the editor has a logo uploader, and no Remove action without a logo", %{conn: conn} do
      {:ok, view, html} = live(conn, "/nutritionist/profile")

      assert html =~ "Practice logo"
      assert has_element?(view, "#practice-logo input[type=file]")
      assert has_element?(view, "#practice-logo label", "Choose logo")
      refute has_element?(view, "#practice-logo-current")
      refute html =~ "Remove logo"
    end

    test "an existing logo is shown and offers removal", %{
      conn: conn,
      nutritionist: n,
      logo: logo
    } do
      create_profile(n.id, %{logo_url: logo})

      {:ok, view, _html} = live(conn, "/nutritionist/profile")

      assert has_element?(view, "#practice-logo-current[src='#{logo}']")
      assert has_element?(view, "#practice-logo label", "Change logo")
      assert has_element?(view, "button", "Remove logo")
    end

    test "Remove logo then save clears it and deletes the stored file", %{
      conn: conn,
      nutritionist: n,
      logo: logo
    } do
      create_profile(n.id, %{logo_url: logo})
      {:ok, view, _html} = live(conn, "/nutritionist/profile")

      html = view |> element("button", "Remove logo") |> render_click()
      assert html =~ "Your logo will be removed when you save."
      refute has_element?(view, "#practice-logo-current")

      save_profile_form(view)

      assert Professionals.get_professional_profile(n.id).logo_url == nil
      assert_received {:storage_delete, "practice_logos/a.png"}
    end

    test "Remove logo can be undone before saving", %{conn: conn, nutritionist: n, logo: logo} do
      create_profile(n.id, %{logo_url: logo})
      {:ok, view, _html} = live(conn, "/nutritionist/profile")

      view |> element("button", "Remove logo") |> render_click()
      html = view |> element("button", "Keep current logo") |> render_click()

      assert has_element?(view, "#practice-logo-current[src='#{logo}']")
      refute html =~ "Your logo will be removed when you save."

      save_profile_form(view)
      assert Professionals.get_professional_profile(n.id).logo_url == logo
      refute_received {:storage_delete, _}
    end

    test "an uploaded logo is stored under practice_logos/ and replaces the old one", %{
      conn: conn,
      nutritionist: n,
      logo: logo
    } do
      create_profile(n.id, %{logo_url: logo})
      {:ok, view, _html} = live(conn, "/nutritionist/profile")

      upload =
        file_input(view, "#profile-form", :logo, [
          %{name: "logo.png", content: String.duplicate("a", 100), type: "image/png"}
        ])

      assert render_upload(upload, "logo.png") =~ "100%"
      save_profile_form(view)

      new_logo = Professionals.get_professional_profile(n.id).logo_url
      assert String.starts_with?(new_logo, Mehungry.Storage.public_url("practice_logos/"))
      assert String.ends_with?(new_logo, ".png")
      refute new_logo == logo
      assert_received {:storage_delete, "practice_logos/a.png"}
    end

    test "a logo over 2 MB is refused with the 2 MB message", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/nutritionist/profile")

      upload =
        file_input(view, "#profile-form", :logo, [
          %{name: "big.png", content: String.duplicate("a", 2_000_001), type: "image/png"}
        ])

      assert {:ok, %{errors: errors}} = preflight_upload(upload)
      assert [[%{reason: :too_large}]] = Map.values(errors)
      assert render(view) =~ "That image is too large (max 2 MB)."
    end

    test "a hand-made form post cannot point the logo at another address", %{
      conn: conn,
      nutritionist: n,
      logo: logo
    } do
      create_profile(n.id, %{logo_url: logo})
      {:ok, view, _html} = live(conn, "/nutritionist/profile")

      render_submit(view, "save", %{
        "professional_profile" => %{
          "display_name" => "Dr. Test",
          "specialization" => "Clinical",
          "logo_url" => "https://evil.example/storage/v1/object/public/media/practice_logos/x.png"
        }
      })

      assert Professionals.get_professional_profile(n.id).logo_url == logo
      refute_received {:storage_delete, _}
    end

    test "a hand-made form post cannot adopt another practice's stored logo", %{
      conn: conn,
      nutritionist: n,
      logo: logo
    } do
      create_profile(n.id, %{logo_url: logo})
      {:ok, view, _html} = live(conn, "/nutritionist/profile")

      # A well-formed address under practice_logos/ that this practice never uploaded.
      render_submit(view, "save", %{
        "professional_profile" => %{
          "display_name" => "Dr. Test",
          "specialization" => "Clinical",
          "logo_url" => Mehungry.Storage.public_url("practice_logos/someone-else.png")
        }
      })

      profile = Professionals.get_professional_profile(n.id)
      assert profile.display_name == "Dr. Test"
      assert profile.logo_url == logo
      refute_received {:storage_delete, _}
    end

    test "the availability page has no logo block and saving there keeps the logo", %{
      conn: conn,
      nutritionist: n,
      logo: logo
    } do
      create_profile(n.id, %{logo_url: logo})
      {:ok, view, html} = live(conn, "/nutritionist/availability")

      refute html =~ "Practice logo"
      refute has_element?(view, "#practice-logo")

      view
      |> form("#profile-form", professional_profile: %{"appointment_slot_minutes" => "45"})
      |> render_submit()

      profile = Professionals.get_professional_profile(n.id)
      assert profile.appointment_slot_minutes == 45
      assert profile.logo_url == logo
      refute_received {:storage_delete, _}
    end
  end

  describe "timezone" do
    test "the picker lists IANA zones and flags a profile with none saved", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/nutritionist/availability")

      assert html =~ ~s(<option value="Europe/London">)
      assert html =~ "treated as UTC"
    end

    test "saving stores the chosen timezone", %{conn: conn, nutritionist: nutritionist} do
      create_profile(nutritionist.id)

      {:ok, view, _html} = live(conn, "/nutritionist/availability")

      html =
        view
        |> form("#profile-form",
          professional_profile: %{"timezone" => "Europe/London"}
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
      {:ok, view, html} = live(conn, "/nutritionist/availability")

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
      {:ok, view, _html} = live(conn, "/nutritionist/availability")

      view
      |> form("#profile-form", %{"availability" => %{"2" => %{"enabled" => "true"}}})
      |> render_change()

      view |> element(~s(#day-2 button[phx-click="add_window"])) |> render_click()

      html =
        view
        |> form("#profile-form", %{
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
      {:ok, view, _html} = live(conn, "/nutritionist/availability")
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

  describe "cancellation rule for sessions paid online (D-12)" do
    defp payments(on) do
      prev = Application.get_env(:mehungry, :consultation_payments_enabled)
      Application.put_env(:mehungry, :consultation_payments_enabled, on)

      on_exit(fn ->
        if is_nil(prev),
          do: Application.delete_env(:mehungry, :consultation_payments_enabled),
          else: Application.put_env(:mehungry, :consultation_payments_enabled, prev)
      end)
    end

    test "the choice is on the availability page and saves", %{conn: conn, nutritionist: n} do
      payments(true)
      create_profile(n.id)

      {:ok, view, html} = live(conn, "/nutritionist/availability")

      assert has_element?(view, "#cancellation-rule")
      assert html =~ "48h or more before"
      assert has_element?(view, ~s(#cancellation-rule input[value="standard"][checked]))

      view
      |> form("#profile-form", professional_profile: %{"cancellation_policy" => "strict"})
      |> render_submit()

      assert Professionals.get_professional_profile(n.id).cancellation_policy == "strict"
    end

    test "hidden while online payment is off", %{conn: conn, nutritionist: n} do
      payments(false)
      create_profile(n.id)

      {:ok, view, _html} = live(conn, "/nutritionist/availability")
      refute has_element?(view, "#cancellation-rule")
    end

    test "a forged value is not saved", %{conn: conn, nutritionist: n} do
      payments(true)
      create_profile(n.id)

      {:ok, view, _html} = live(conn, "/nutritionist/availability")

      render_submit(view, "save", %{
        "professional_profile" => %{"cancellation_policy" => "none"}
      })

      assert Professionals.get_professional_profile(n.id).cancellation_policy == "standard"
    end
  end

  describe "follow-up reminders (D-7)" do
    test "all off, shown even while online payment is off", %{conn: conn, nutritionist: n} do
      payments(false)
      create_profile(n.id)

      {:ok, view, html} = live(conn, "/nutritionist/availability")

      assert has_element?(view, "#follow-up-reminders")
      assert html =~ "Follow-up reminders"
      assert has_element?(view, ~s(select[name="professional_profile[note_reminder_hours]"]))
      assert has_element?(view, ~s(select[name="professional_profile[logging_nudge_days]"]))

      # The nudge goes only to clients who gave health-data consent.
      assert html =~
               "Only clients who have given consent to share health information get it."

      refute has_element?(view, "#follow-up-reminders option[selected][value=\"2\"]")
      refute has_element?(view, "#quiet-digest input[type=checkbox][checked]")
    end

    test "not on the public page form", %{conn: conn, nutritionist: n} do
      create_profile(n.id)
      {:ok, view, _html} = live(conn, "/nutritionist/profile")
      refute has_element?(view, "#follow-up-reminders")
    end

    test "saving stores the settings for this nutritionist only", %{conn: conn, nutritionist: n} do
      create_profile(n.id)
      other = Mehungry.AccountsFixtures.user_fixture()
      create_profile(other.id, %{display_name: "Dr. Other"})

      {:ok, view, _html} = live(conn, "/nutritionist/availability")

      view
      |> form("#profile-form",
        professional_profile: %{
          "note_reminder_hours" => "24",
          "logging_nudge_days" => "7",
          "quiet_digest_enabled" => "true"
        }
      )
      |> render_submit()

      assert %{note_reminder_hours: 24, logging_nudge_days: 7, quiet_digest_enabled: true} =
               Professionals.get_professional_profile(n.id)

      assert %{note_reminder_hours: nil, logging_nudge_days: nil, quiet_digest_enabled: false} =
               Professionals.get_professional_profile(other.id)

      # Back to Off.
      {:ok, view, _html} = live(conn, "/nutritionist/availability")

      view
      |> form("#profile-form",
        professional_profile: %{
          "note_reminder_hours" => "",
          "logging_nudge_days" => "",
          "quiet_digest_enabled" => "false"
        }
      )
      |> render_submit()

      assert %{note_reminder_hours: nil, logging_nudge_days: nil, quiet_digest_enabled: false} =
               Professionals.get_professional_profile(n.id)
    end

    test "a forged value is not saved", %{conn: conn, nutritionist: n} do
      create_profile(n.id)
      {:ok, view, _html} = live(conn, "/nutritionist/availability")

      render_submit(view, "save", %{"professional_profile" => %{"note_reminder_hours" => "1"}})

      assert Professionals.get_professional_profile(n.id).note_reminder_hours == nil
    end

    test "renders in Greek", %{conn: conn, nutritionist: n} do
      create_profile(n.id)
      conn = Plug.Conn.put_session(conn, "locale", "el")

      {:ok, _view, html} = live(conn, "/nutritionist/availability")

      assert html =~ "Υπενθυμίσεις παρακολούθησης"
      assert html =~ "24 ώρες μετά τη συνεδρία"
      assert html =~ "Μετά από 7 ημέρες χωρίς καταγραφή"
      assert html =~ "Ανενεργή"
    end
  end
end
