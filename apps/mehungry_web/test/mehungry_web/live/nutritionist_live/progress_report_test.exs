defmodule MehungryWeb.NutritionistLive.ProgressReportTest do
  @moduledoc """
  The printable progress report (outside review C-9): the goal, a chart per
  measurement and the change from visit to visit, under the letterhead — and
  nothing clinical, since the paper is handed to the client.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures
  import Ecto.Query, only: [from: 2]

  alias Mehungry.{Accounts, Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    nutritionist = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(nutritionist.id)

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: nutritionist.id,
        display_name: "Eleni Papadopoulou",
        specialization: "Dietitian",
        registration_body: "ΠΣΔΔ",
        registration_number: "1234"
      })

    %{conn: log_in_user(conn, nutritionist), nutritionist: nutritionist}
  end

  defp client_with_file(nutritionist, attrs \\ %{}) do
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    {:ok, record} =
      Professionals.create_client_record(
        Map.merge(
          %{professional_id: nutritionist.id, user_id: client.id, full_name: "Maria Linked"},
          attrs
        )
      )

    {client, record}
  end

  defp visit(record, date, attrs) do
    {:ok, note} =
      Professionals.create_consultation_note(
        Map.merge(%{professional_client_id: record.id, visit_date: date}, attrs)
      )

    note
  end

  defp full_file(nutritionist) do
    {client, record} =
      client_with_file(nutritionist, %{
        date_of_birth: ~D[1985-03-09],
        email: "maria.private@example.com"
      })

    {:ok, _} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "assessed_on" => "2026-01-10",
        "goal" => "Fit the blue dress by summer",
        "goal_type" => "lose",
        "ideal_weight_kg" => 70.0,
        "height_m" => 1.7,
        "sex" => "female",
        "age" => 41,
        "weight_kg" => 84.0
      })

    visit(record, ~D[2026-02-05], %{
      weight_kg: 82.4,
      waist_cm: 92.0,
      body: "CLINICAL-NOTE-XYZ",
      todo: "TODO-SECRET-XYZ"
    })

    visit(record, ~D[2026-03-05], %{weight_kg: 81.2, waist_cm: 90.5})
    visit(record, ~D[2026-04-02], %{weight_kg: 80.9, waist_cm: 90.5})

    {:ok, condition} = Mehungry.Health.create_condition(%{name: "Gout-Condition-XYZ"})
    {:ok, _} = Professionals.add_client_condition(record.id, condition.id)

    {:ok, _} =
      Professionals.set_client_allergies(record, %{
        "allergens" => ["peanuts"],
        "allergy_notes" => "ALLERGY-NOTE-XYZ"
      })

    {client, record}
  end

  defp report_path(record, query \\ []),
    do: ~p"/nutritionist/records/#{record.id}/progress?#{query}"

  test "the goal, a chart per measurement and the change between visits", ctx do
    {_client, record} = full_file(ctx.nutritionist)
    {:ok, view, html} = live(ctx.conn, report_path(record, lang: "en"))

    assert html =~ "Eleni Papadopoulou"
    assert html =~ "1234"
    assert html =~ "Maria Linked"
    assert html =~ "Measurements from 10 Jan 2026 to 2 Apr 2026"

    goal = view |> element("#report-goal") |> render()
    assert goal =~ "Fit the blue dress by summer"
    assert goal =~ "Goal weight: 70 kg"

    assert has_element?(view, "#report-chart-weight_kg svg.mh-axis-chart")
    assert has_element?(view, "#report-chart-waist_cm svg.mh-axis-chart")
    assert has_element?(view, "#report-chart-weight_kg", "Dashed orange line: goal")
    assert has_element?(view, "#report-chart-weight_kg", "Healthy range: ")

    changes = view |> element("#report-changes") |> render()
    assert changes =~ "Weight (kg)"
    assert changes =~ "Waist (cm)"
    assert changes =~ "5 Feb 2026"
    assert changes =~ "82.4"
    assert changes =~ "▼ 1.2"

    total = view |> element("#report-total") |> render()
    assert total =~ "Since the first measurement"
    assert total =~ "▼ 3.1"
    assert total =~ "▼ 1.5"

    refute has_element?(view, "#report-print[disabled]")
  end

  test "nothing clinical or personal is on the page", ctx do
    {client, record} = full_file(ctx.nutritionist)
    {:ok, _view, html} = live(ctx.conn, report_path(record, lang: "en"))

    refute html =~ "CLINICAL-NOTE-XYZ"
    refute html =~ "TODO-SECRET-XYZ"
    refute html =~ "Gout-Condition-XYZ"
    refute html =~ "ALLERGY-NOTE-XYZ"
    refute html =~ "Peanut"
    refute html =~ "maria.private@example.com"
    refute html =~ client.email
    refute html =~ "09/03/1985"
    refute html =~ "1985"
    refute html =~ "BMR"
    refute html =~ "TDEE"
  end

  test "another nutritionist's file is not shown", ctx do
    other = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(other.id)
    {_client, record} = full_file(other)

    assert {:error, {:live_redirect, %{to: "/nutritionist/clients"}}} =
             live(ctx.conn, report_path(record))

    assert {:error, {:live_redirect, %{to: "/nutritionist/clients"}}} =
             live(ctx.conn, "/nutritionist/records/not-a-number/progress")
  end

  test "the language follows the client, and can be switched", ctx do
    {client, record} = full_file(ctx.nutritionist)

    {:ok, view, html} = live(ctx.conn, report_path(record))
    assert html =~ "Progress report"
    assert has_element?(view, ~s|#report-language a[aria-current="true"]|, "English")

    profile = Accounts.create_user_profile_if_needed(client)
    {:ok, _} = Accounts.update_user_language(profile, "el")

    {:ok, view, html} = live(ctx.conn, report_path(record))
    assert html =~ "Αναφορά προόδου"
    assert html =~ "Αλλαγή από επίσκεψη σε επίσκεψη"
    assert has_element?(view, "#report-changes", "82,4")
    assert has_element?(view, ~s|#report-language a[aria-current="true"]|, "Ελληνικά")

    {:ok, _view, html} = live(ctx.conn, report_path(record, lang: "en"))
    assert html =~ "Change between visits"
    refute html =~ "Αναφορά προόδου"
  end

  test "a client with no login gets the workspace language", ctx do
    {:ok, %{user: managed}} = Professionals.create_managed_client(ctx.nutritionist.id, "Liam")
    {:ok, record} = Professionals.ensure_client_record(ctx.nutritionist.id, managed)
    visit(record, ~D[2026-02-05], %{weight_kg: 82.0})
    visit(record, ~D[2026-03-05], %{weight_kg: 81.0})

    {:ok, _view, html} = live(ctx.conn, report_path(record))
    assert html =~ "Change between visits"

    conn = Plug.Conn.put_session(ctx.conn, "locale", "el")
    {:ok, _view, html} = live(conn, report_path(record))
    assert html =~ "Αλλαγή από επίσκεψη σε επίσκεψη"
  end

  test "a past client's report still opens", ctx do
    {client, record} = full_file(ctx.nutritionist)
    {:ok, _} = Professionals.remove_client(ctx.nutritionist.id, client.id)

    {:ok, view, html} = live(ctx.conn, report_path(record, lang: "en"))
    assert html =~ "Past clients"
    assert has_element?(view, "#report-changes")
  end

  test "one reading is not enough for a report", ctx do
    {_client, record} = client_with_file(ctx.nutritionist)

    {:ok, _} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "goal" => "Feel lighter",
        "weight_kg" => 84.0
      })

    {:ok, view, html} = live(ctx.conn, report_path(record, lang: "en"))

    assert html =~ "There are not enough measurements for a report yet."
    refute has_element?(view, "#report-changes")
    refute has_element?(view, "#report-charts")
    refute has_element?(view, "#report-goal")
    assert has_element?(view, "#report-print[disabled]")
  end

  test "a visit dated in the future is left out", ctx do
    {_client, record} = full_file(ctx.nutritionist)
    future = Date.add(Date.utc_today(), 30)
    # The form refuses a future date; an older row may still carry one.
    note = visit(record, Date.utc_today(), %{weight_kg: 55.5})

    Repo.update_all(
      from(n in Mehungry.Professionals.ConsultationNote, where: n.id == ^note.id),
      set: [visit_date: future]
    )

    {:ok, _view, html} = live(ctx.conn, report_path(record, lang: "en"))

    refute html =~ "55.5"
    assert html =~ "to 2 Apr 2026"
  end

  test "in pregnancy: no BMI, no weight goal, the IOM range is named", ctx do
    {_client, record} = client_with_file(ctx.nutritionist)
    today = Date.utc_today()

    {:ok, _} =
      Professionals.create_intake(%{
        "professional_client_id" => record.id,
        "assessed_on" => Date.to_iso8601(Date.add(today, -28)),
        "goal_type" => "lose",
        "ideal_weight_kg" => 60.0,
        "height_m" => 1.65,
        "sex" => "female",
        "age" => 30,
        "weight_kg" => 66.0,
        "pregnancy_weeks" => 20,
        "pre_pregnancy_weight_kg" => 62.0
      })

    visit(record, Date.add(today, -14), %{weight_kg: 67.0})
    visit(record, today, %{weight_kg: 68.0})

    {:ok, view, html} = live(ctx.conn, report_path(record, lang: "en"))

    assert has_element?(
             view,
             "#report-chart-weight_kg",
             "Shaded band: IOM 2009 gain range for the week"
           )

    refute has_element?(view, "#report-chart-bmi")
    refute has_element?(view, "#report-changes th", "BMI")
    refute has_element?(view, "#report-goal")
    refute html =~ "Goal weight"
  end

  test "blood pressure is one chart and one column", ctx do
    {_client, record} = client_with_file(ctx.nutritionist)
    visit(record, ~D[2026-02-05], %{bp_systolic: 132, bp_diastolic: 86})
    visit(record, ~D[2026-03-05], %{bp_systolic: 128, bp_diastolic: 84})

    {:ok, view, _html} = live(ctx.conn, report_path(record, lang: "en"))

    assert has_element?(
             view,
             "#report-chart-bp_systolic",
             "Solid line: systolic. Dashed line: diastolic."
           )

    refute has_element?(view, "#report-chart-bp_diastolic")

    changes = view |> element("#report-changes") |> render()
    assert changes =~ "Blood pressure (mmHg)"
    assert changes =~ "128/84"
    assert changes =~ "−4/−2"
  end

  describe "the links to the report" do
    test "on the client Overview once there are two readings", ctx do
      {client, record} = client_with_file(ctx.nutritionist)
      visit(record, ~D[2026-02-05], %{weight_kg: 82.0})

      {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{client.id}")
      refute has_element?(view, "#progress-report-link")

      visit(record, ~D[2026-03-05], %{weight_kg: 81.0})

      {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{client.id}")

      assert has_element?(
               view,
               ~s|a#progress-report-link[href="/nutritionist/records/#{record.id}/progress"]|
             )
    end

    test "on the printable record, also for a past client", ctx do
      {client, record} = full_file(ctx.nutritionist)
      link = ~s|a#record-progress-report-link[href="/nutritionist/records/#{record.id}/progress"]|

      {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/records/#{record.id}")
      assert has_element?(view, link)

      {:ok, _} = Professionals.remove_client(ctx.nutritionist.id, client.id)
      {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/records/#{record.id}")
      assert has_element?(view, link)
    end
  end
end
