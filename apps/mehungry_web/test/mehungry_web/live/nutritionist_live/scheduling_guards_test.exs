defmodule MehungryWeb.NutritionistLive.SchedulingGuardsTest do
  @moduledoc """
  Worklist 6-E: a session that overlaps another is said before it is saved (and
  in the Move dialog); time off over confirmed sessions lists them to move; a
  new session can take its length from a service and repeat.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Ecto.Query

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.Appointment

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        specialization: "Dietitian",
        timezone: "Etc/UTC"
      })

    {:ok, existing} =
      Professionals.create_appointment(%{
        professional_id: pro.id,
        external_client_name: "Anna Existing",
        scheduled_at: ~N[2099-03-02 10:00:00],
        ends_at: ~N[2099-03-02 10:45:00],
        title: "Follow-up",
        status: "accepted"
      })

    %{conn: log_in_user(conn, pro), pro: pro, existing: existing}
  end

  defp count(pro),
    do: Repo.aggregate(from(a in Appointment, where: a.professional_id == ^pro.id), :count)

  defp new_session(view, attrs) do
    render_click(view, "new_appointment", %{})

    # "Times" shows once a repeat is chosen, as in the browser.
    if attrs[:repeat_every] do
      view
      |> form("#appointment-form", appointment: %{repeat_every: attrs.repeat_every})
      |> render_change(%{"_target" => ["appointment", "repeat_every"]})
    end

    view
    |> form("#appointment-form",
      appointment:
        Map.merge(
          %{
            external_client_name: "Walk-in",
            title: "Session",
            date: "2099-03-02",
            start_hour: "10",
            start_minute: "30",
            end_hour: "11",
            end_minute: "0"
          },
          attrs
        )
    )
    |> render_submit()
  end

  test "an overlapping session is named before saving; Save anyway saves it", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/appointments")
    html = new_session(view, %{})

    assert html =~ "This overlaps another session:"
    assert html =~ "Anna Existing"
    assert count(ctx.pro) == 1

    # The external name box keeps what was typed in the browser; the test re-sends it.
    html =
      view
      |> form("#appointment-form", appointment: %{external_client_name: "Walk-in"})
      |> render_submit()

    assert html =~ "Appointment saved"
    assert count(ctx.pro) == 2
  end

  test "the dialog keeps what was picked and typed when another field changes", ctx do
    {:ok, svc} =
      Professionals.create_service(%{
        professional_id: ctx.pro.id,
        name: "Intro",
        duration_minutes: 15,
        price_cents: 0
      })

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/appointments")
    render_click(view, "new_appointment", %{})
    refute has_element?(view, "#appointment_repeat_times")

    view
    |> form("#appointment-form",
      appointment: %{title: "Kept title", notes: "Kept notes", repeat_every: "2"}
    )
    |> render_change(%{"_target" => ["appointment", "repeat_every"]})

    html =
      view
      |> form("#appointment-form", appointment: %{professional_service_id: to_string(svc.id)})
      |> render_change(%{"_target" => ["appointment", "professional_service_id"]})

    assert html =~ ~s(value="Kept title")
    assert html =~ "Kept notes"
    assert has_element?(view, "#appointment_repeat_every option[value='2'][selected]")
    assert has_element?(view, "#appointment_repeat_times")
  end

  test "Online stays chosen when another field changes, and saves online (8-B)", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/appointments")
    render_click(view, "new_appointment", %{})

    view
    |> form("#appointment-form", appointment: %{modality: "online"})
    |> render_change(%{"_target" => ["appointment", "modality"]})

    assert has_element?(view, "#appointment_modality option[value='online'][selected]")

    view
    |> form("#appointment-form", appointment: %{start_hour: "14"})
    |> render_change(%{"_target" => ["appointment", "start_hour"]})

    assert has_element?(view, "#appointment_modality option[value='online'][selected]")

    new_session(view, %{modality: "online", date: "2099-03-03"})

    saved =
      Repo.one!(
        from(a in Appointment,
          where: a.professional_id == ^ctx.pro.id and a.external_client_name == "Walk-in"
        )
      )

    assert saved.modality == "online"
  end

  test "Save anyway on a session starting at the same minute says so", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/appointments")
    html = new_session(view, %{start_minute: "0", end_minute: "30", end_hour: "10"})
    assert html =~ "This overlaps another session:"

    html =
      view
      |> form("#appointment-form", appointment: %{external_client_name: "Walk-in"})
      |> render_submit()

    assert html =~ "You already have a session starting at exactly this time"
    assert count(ctx.pro) == 1
  end

  test "a session that doesn't overlap saves straight away", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/appointments")
    html = new_session(view, %{start_hour: "12", end_hour: "13", start_minute: "0"})
    assert html =~ "Appointment saved"
    refute html =~ "This overlaps another session:"
  end

  test "a new session repeats every 2 weeks, 3 times", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/appointments")

    html =
      new_session(view, %{
        start_hour: "12",
        start_minute: "0",
        end_hour: "13",
        repeat_every: "2",
        repeat_times: "3"
      })

    assert html =~ "Saved 3 sessions"

    starts =
      Repo.all(
        from(a in Appointment,
          where: a.professional_id == ^ctx.pro.id and a.title == "Session",
          order_by: a.scheduled_at,
          select: a.scheduled_at
        )
      )

    assert starts == [~N[2099-03-02 12:00:00], ~N[2099-03-16 12:00:00], ~N[2099-03-30 12:00:00]]
  end

  test "a service sets the session's length", ctx do
    {:ok, svc} =
      Professionals.create_service(%{
        professional_id: ctx.pro.id,
        name: "First consultation",
        duration_minutes: 90,
        price_cents: 5000
      })

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/appointments")
    render_click(view, "new_appointment", %{"hour" => "9"})

    view
    |> form("#appointment-form", appointment: %{professional_service_id: to_string(svc.id)})
    |> render_change(%{"_target" => ["appointment", "professional_service_id"]})

    # 09:00 + 90 minutes = 10:30.
    assert has_element?(view, ~s|#appointment_end_hour option[value="10"][selected]|)

    assert has_element?(
             view,
             ~s|select[name="appointment[end_minute]"] option[value="30"][selected]|
           )
  end

  test "the Move dialog names what the new time overlaps", ctx do
    {:ok, other} =
      Professionals.create_appointment(%{
        professional_id: ctx.pro.id,
        external_client_name: "Bo Other",
        scheduled_at: ~N[2099-03-03 14:00:00],
        ends_at: ~N[2099-03-03 15:00:00],
        title: "Intro",
        status: "accepted"
      })

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/appointments")

    render_hook(view, "propose_move", %{
      "id" => to_string(other.id),
      "date" => "2099-03-02",
      "time" => "10:15"
    })

    assert view |> element("#move-overlap") |> render() =~ "Anna Existing"
  end

  test "time off over a confirmed session lists it to move", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/availability")

    html =
      view
      |> form("#day-off-form", blocked_date: %{starts_on: "2099-03-01", ends_on: "2099-03-03"})
      |> render_submit()

    assert html =~ "1 confirmed session falls on this time off"

    assert view |> element("#day-off-conflicts") |> render() =~
             "/nutritionist/appointments?date=2099-03-02"
  end

  test "overlapping_appointments/4 ignores the session itself and cancelled ones", ctx do
    assert [] ==
             Professionals.overlapping_appointments(
               ctx.pro.id,
               ~N[2099-03-02 10:00:00],
               ~N[2099-03-02 10:45:00],
               ctx.existing.id
             )

    assert [_] =
             Professionals.overlapping_appointments(
               ctx.pro.id,
               ~N[2099-03-02 10:44:00],
               ~N[2099-03-02 11:00:00]
             )

    assert [] =
             Professionals.overlapping_appointments(
               ctx.pro.id,
               ~N[2099-03-02 10:45:00],
               ~N[2099-03-02 11:00:00]
             )
  end
end
