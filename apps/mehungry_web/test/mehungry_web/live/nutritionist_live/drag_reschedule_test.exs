defmodule MehungryWeb.NutritionistLive.DragRescheduleTest do
  @moduledoc """
  Worklist Phase 4 (7): an appointment dragged to another time is moved only
  after the nutritionist confirms, keeps its length, and the client is told.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.Appointment

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()
    client = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(nutritionist.id)

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: nutritionist.id,
        specialization: "Dietitian",
        timezone: "Etc/UTC"
      })

    day = Date.add(Date.utc_today(), 3)

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: nutritionist.id,
        client_id: client.id,
        scheduled_at: NaiveDateTime.new!(day, ~T[10:00:00]),
        ends_at: NaiveDateTime.new!(day, ~T[10:45:00]),
        title: "Follow-up",
        status: "accepted"
      })

    %{conn: log_in_user(conn, nutritionist), appt: appt, day: day}
  end

  test "blocks that can move are draggable", %{conn: conn, appt: appt, day: day} do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")
    render_click(view, "select_date", %{"date" => Date.to_iso8601(day)})

    assert has_element?(view, ~s|#appt-#{appt.id}[draggable="true"]|)
    assert has_element?(view, ~s|#day-view[phx-hook="DragReschedule"]|)
  end

  test "a drop asks first; Move keeps the length and tells the client", %{
    conn: conn,
    appt: appt,
    day: day
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")
    target = Date.add(day, 1)

    html =
      render_hook(view, "propose_move", %{
        "id" => to_string(appt.id),
        "date" => Date.to_iso8601(target),
        "time" => "14:30"
      })

    assert html =~ "Move this appointment?"
    # Nothing has moved yet.
    assert Repo.get!(Appointment, appt.id).scheduled_at == appt.scheduled_at

    view |> element("#move-modal button", "Move") |> render_click()

    moved = Repo.get!(Appointment, appt.id)
    assert moved.scheduled_at == NaiveDateTime.new!(target, ~T[14:30:00])
    assert moved.ends_at == NaiveDateTime.new!(target, ~T[15:15:00])

    Oban.Testing.assert_enqueued(Mehungry.Repo,
      worker: Mehungry.ObanWorkers.AppointmentMailerWorker,
      args: %{"kind" => "rescheduled", "appointment_id" => appt.id}
    )
  end

  test "Keep the old time leaves it where it was", %{conn: conn, appt: appt, day: day} do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    render_hook(view, "propose_move", %{
      "id" => to_string(appt.id),
      "date" => Date.to_iso8601(day),
      "time" => "16:00"
    })

    view |> element("#move-modal button", "Keep the old time") |> render_click()

    refute has_element?(view, "#move-modal")
    assert Repo.get!(Appointment, appt.id).scheduled_at == appt.scheduled_at
  end

  test "a time that has passed is refused", %{conn: conn, appt: appt} do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")

    render_hook(view, "propose_move", %{
      "id" => to_string(appt.id),
      "date" => Date.to_iso8601(Date.add(Date.utc_today(), -2)),
      "time" => "10:00"
    })

    html = view |> element("#move-modal button", "Move") |> render_click()

    assert html =~ "Pick a time that hasn"
    assert Repo.get!(Appointment, appt.id).scheduled_at == appt.scheduled_at
  end

  describe "without a mouse (5-H)" do
    test "a block opens with the keyboard", %{conn: conn, appt: appt, day: day} do
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      render_click(view, "select_date", %{"date" => Date.to_iso8601(day)})

      assert has_element?(view, ~s|#appt-#{appt.id}[role="button"][tabindex="0"]|)

      view |> element("#appt-#{appt.id}") |> render_keydown(%{"key" => "Enter"})
      assert has_element?(view, "#move-appointment")
    end

    test "Move… in the dialog asks first, then moves and tells the client", %{
      conn: conn,
      appt: appt,
      day: day
    } do
      {:ok, view, _html} = live(conn, "/nutritionist/appointments")
      render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})
      target = Date.add(day, 2)

      html =
        view
        |> form("#move-appointment-form", %{"date" => Date.to_iso8601(target), "time" => "09:15"})
        |> render_submit()

      assert html =~ "Move this appointment?"
      view |> element("#move-modal button", "Move") |> render_click()

      assert Repo.get!(Appointment, appt.id).scheduled_at ==
               NaiveDateTime.new!(target, ~T[09:15:00])
    end
  end
end
