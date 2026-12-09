defmodule MehungryWeb.NutritionistLive.TodayPhoneTest do
  @moduledoc """
  Worklist 5-E: the Today dashboard a nutritionist checks on a phone — sessions
  named the nutritionist's way with their actions (Open file · Log visit · Join
  call), a setup card that folds to one line, and the same client count as
  Analytics.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{Appointment, TutorClientAssignment}

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)
    %{conn: log_in_user(conn, pro), pro: pro}
  end

  defp client(pro) do
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    client
  end

  defp session(pro, attrs) do
    today = Date.utc_today()

    Repo.insert!(
      struct(
        %Appointment{
          professional_id: pro.id,
          scheduled_at: NaiveDateTime.new!(today, ~T[12:00:00]),
          ends_at: NaiveDateTime.new!(today, ~T[13:00:00]),
          status: "accepted"
        },
        attrs
      )
    )
  end

  describe "session rows" do
    test "are named by the service, never 'Consultation with <me>'", %{conn: conn, pro: pro} do
      {:ok, service} =
        Professionals.create_service(%{
          professional_id: pro.id,
          kind: "session",
          name: "Follow-up visit",
          duration_minutes: 45
        })

      session(pro, %{client_id: client(pro).id, title: "Consultation with Dr. Me"})

      session(pro, %{
        client_id: client(pro).id,
        title: "Consultation with Dr. Me",
        professional_service_id: service.id,
        scheduled_at: NaiveDateTime.new!(Date.utc_today(), ~T[15:00:00])
      })

      session(pro, %{
        external_client_name: "Walk-in",
        title: "Συνεδρία με Dr. Me",
        scheduled_at: NaiveDateTime.new!(Date.utc_today(), ~T[17:00:00])
      })

      {:ok, view, _html} = live(conn, "/nutritionist")
      sessions = view |> element("#sessions") |> render()

      refute sessions =~ "Consultation with"
      refute sessions =~ "Συνεδρία με"
      assert sessions =~ "Follow-up visit"
      assert sessions =~ "Consultation"
    end

    test "offer Open file, Log visit and Join call", %{conn: conn, pro: pro} do
      c = client(pro)

      appt =
        session(pro, %{
          client_id: c.id,
          title: "Check-in",
          meeting_url: "https://meet.google.com/abc-defg-hij"
        })

      {:ok, view, _html} = live(conn, "/nutritionist")
      row = view |> element("#session-#{appt.id}") |> render()

      assert row =~ ~s(href="/nutritionist/clients/#{c.id}")
      assert row =~ ~s(href="/nutritionist/clients/#{c.id}?tab=record&amp;log_visit=#{appt.id}")
      assert row =~ ~s(href="https://meet.google.com/abc-defg-hij")
      assert row =~ "Join call"
    end

    test "someone who only booked gets no file actions", %{conn: conn, pro: pro} do
      booker = Mehungry.AccountsFixtures.user_fixture()
      appt = session(pro, %{client_id: booker.id, title: "Intro"})

      {:ok, view, _html} = live(conn, "/nutritionist")
      row = view |> element("#session-#{appt.id}") |> render()

      refute row =~ "Open file"
      refute row =~ "Log visit"
    end

    test "Log visit opens the visit form linked to that session", %{conn: conn, pro: pro} do
      c = client(pro)
      appt = session(pro, %{client_id: c.id, title: "Check-in"})

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{c.id}?tab=record&log_visit=#{appt.id}")

      assert has_element?(view, "#new-visit-form")

      assert view
             |> element("select[name='consultation_note[appointment_id]'] option[selected]")
             |> render() =~ ~s(value="#{appt.id}")
    end

    test "Log visit ignores another nutritionist's session", %{conn: conn, pro: pro} do
      c = client(pro)
      other = Mehungry.AccountsFixtures.user_fixture()
      foreign = session(other, %{client_id: c.id, title: "Elsewhere"})

      {:ok, view, _html} =
        live(conn, "/nutritionist/clients/#{c.id}?tab=record&log_visit=#{foreign.id}")

      refute has_element?(view, "#new-visit-form")
    end
  end

  describe "the setup card" do
    test "folds to one line once hidden, and stays so", %{conn: conn, pro: pro} do
      {:ok, _} =
        Professionals.create_professional_profile(%{user_id: pro.id, specialization: "C"})

      {:ok, view, _html} = live(conn, "/nutritionist")
      assert has_element?(view, "#setup-checklist[open]")

      view |> element("#hide-setup") |> render_click()
      refute has_element?(view, "#setup-checklist[open]")
      assert has_element?(view, "#setup-checklist")
      assert has_element?(view, "#setup-next-step")

      {:ok, view, _html} = live(conn, "/nutritionist")
      refute has_element?(view, "#setup-checklist[open]")
      refute has_element?(view, "#hide-setup")
    end
  end

  test "Analytics counts active clients like Today, from the first render", %{
    conn: conn,
    pro: pro
  } do
    client(pro)
    client(pro)

    {:ok, _view, html} = live(conn, "/nutritionist/analytics")
    assert html =~ "active clients: 2"
  end
end
