defmodule MehungryWeb.NutritionistLive.ClientRosterTest do
  @moduledoc """
  The client roster as a table (worklist P2-03): per-client conditions, last
  visit, next appointment, weight trend; search, sort; secondary actions in a
  ⋯ menu; removal only through a confirm dialog.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Health.Condition
  alias Mehungry.Professionals.{Appointment, TutorClientAssignment}

  setup %{conn: conn} do
    nutritionist = user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    anna = client(nutritionist, "Anna Seen")
    zoe = client(nutritionist, "Zoe Booked")

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: anna.id,
        full_name: "Anna Seen"
      })

    condition = Repo.insert!(%Condition{name: "Type 2 Diabetes"})
    Professionals.add_client_condition(record.id, condition.id)

    {:ok, _} =
      Professionals.create_intake(%{
        professional_client_id: record.id,
        assessed_on: ~D[2026-10-01],
        weight_kg: 82.0
      })

    {:ok, _} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_number: 1,
        visit_date: ~D[2026-11-20],
        weight_kg: 79.5
      })

    Repo.insert!(%Appointment{
      professional_id: nutritionist.id,
      client_id: zoe.id,
      scheduled_at:
        NaiveDateTime.utc_now()
        |> NaiveDateTime.add(3 * 86_400)
        |> NaiveDateTime.truncate(:second),
      ends_at:
        NaiveDateTime.utc_now()
        |> NaiveDateTime.add(3 * 86_400 + 3600)
        |> NaiveDateTime.truncate(:second),
      title: "Consultation",
      status: "requested"
    })

    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist, anna: anna, zoe: zoe}
  end

  defp client(nutritionist, name) do
    user = user_fixture()
    user = Repo.update!(Ecto.Changeset.change(user, name: name))
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: user.id})
    user
  end

  test "the overview batches conditions, last visit, next appointment and weights", %{
    nutritionist: nutritionist,
    anna: anna,
    zoe: zoe
  } do
    overview = Professionals.roster_overview(nutritionist.id)

    assert overview[anna.id].conditions == ["Type 2 Diabetes"]
    assert overview[anna.id].last_visit == ~D[2026-11-20]
    assert overview[anna.id].weights == [82.0, 79.5]
    assert overview[zoe.id].next_appointment.status == "requested"
    refute Map.has_key?(overview[zoe.id], :last_visit)
  end

  test "the table shows each client's columns", %{conn: conn, anna: anna, zoe: zoe} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients")

    row = view |> element("#client-row-#{anna.id}") |> render()
    assert row =~ "Type 2 Diabetes"
    assert row =~ "Nov 20, 2026"
    assert row =~ "79.5 kg"
    assert row =~ "2.5 kg"
    assert row =~ ~s(href="/nutritionist/clients/#{anna.id}")

    zoe_row = view |> element("#client-row-#{zoe.id}") |> render()
    assert zoe_row =~ "Requested:"
  end

  test "sorting: next appointment first by default, then by last visit or name", %{
    conn: conn,
    anna: anna,
    zoe: zoe
  } do
    {:ok, view, html} = live(conn, ~p"/nutritionist/clients")
    assert order(html, anna, zoe) == :zoe_first

    html = view |> form("#roster-controls", %{sort: "last_visit"}) |> render_change()
    assert order(html, anna, zoe) == :anna_first

    html = view |> form("#roster-controls", %{sort: "name"}) |> render_change()
    assert order(html, anna, zoe) == :anna_first
  end

  test "search filters by name", %{conn: conn, anna: anna, zoe: zoe} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients")

    view |> form("#roster-controls", %{q: "zoe"}) |> render_change()
    assert has_element?(view, "#client-row-#{zoe.id}")
    refute has_element?(view, "#client-row-#{anna.id}")

    html = view |> form("#roster-controls", %{q: "nobody"}) |> render_change()
    assert html =~ "No client matches"
  end

  test "remove goes through the confirm dialog", %{conn: conn, anna: anna} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients")

    view |> element("#client-menu-t-#{anna.id} button", "Remove client") |> render_click()
    assert has_element?(view, "#confirm-remove-client", "Remove Anna Seen from your clients?")

    view |> element("#confirm-remove-client button", "Keep client") |> render_click()
    refute has_element?(view, "#confirm-remove-client")
    assert has_element?(view, "#client-row-#{anna.id}")

    view |> element("#client-menu-t-#{anna.id} button", "Remove client") |> render_click()
    view |> element("#confirm-remove-client button", "Remove client") |> render_click()
    refute has_element?(view, "#client-row-#{anna.id}")
  end

  defp order(html, anna, zoe) do
    {a, _} = :binary.match(html, "client-row-#{anna.id}")
    {z, _} = :binary.match(html, "client-row-#{zoe.id}")
    if z < a, do: :zoe_first, else: :anna_first
  end
end
