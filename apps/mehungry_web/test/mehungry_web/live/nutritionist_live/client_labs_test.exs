defmodule MehungryWeb.NutritionistLive.ClientLabsTest do
  @moduledoc """
  Outside review D-2: lab values on the Record tab — typed by date in each
  marker's unit, trended per marker, deleted by their nutritionist only,
  shown read-only on the record page and never to the client or on paper.
  """
  use MehungryWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{ClientLabValue, TutorClientAssignment}

  setup %{conn: conn} do
    pro = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    %{conn: log_in_user(conn, pro), pro: pro, client: client}
  end

  defp record(ctx) do
    {:ok, record} = Professionals.ensure_client_record(ctx.pro.id, ctx.client)
    record
  end

  defp labs(ctx, record, on, values, extra \\ %{}) do
    {:ok, saved} =
      Professionals.create_client_lab_values(
        ctx.pro.id,
        record,
        Map.merge(%{"measured_on" => on, "values" => values}, extra)
      )

    saved
  end

  defp intake(record, attrs) do
    {:ok, _} =
      Professionals.create_intake(
        Map.merge(%{professional_client_id: record.id, assessed_on: Date.utc_today()}, attrs)
      )
  end

  defp record_tab(conn, client) do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}?tab=record")
    view
  end

  defp submit(view, labs) do
    view |> form("#client-labs-form", labs: labs) |> render_submit()
  end

  test "the Record tab shows the panel; a save lists the values and creates the file", ctx do
    assert Professionals.get_client_record_by_user(ctx.pro.id, ctx.client.id) == nil
    view = record_tab(ctx.conn, ctx.client)

    assert has_element?(view, "#client-labs", "Lab values")
    assert has_element?(view, "#client-labs-empty")
    assert has_element?(view, "#client-labs-value-hba1c[inputmode=decimal]")
    assert has_element?(view, "#client-labs-form", "µIU/mL")

    html =
      submit(view, %{measured_on: "2026-03-02", values: %{hba1c: "6,1", potassium: "4.2"}})

    assert html =~ "Lab values saved."
    assert has_element?(view, "#client-labs-marker-hba1c", "6.1 %")
    assert has_element?(view, "#client-labs-marker-potassium", "4.2 mmol/L")
    assert Professionals.get_client_record_by_user(ctx.pro.id, ctx.client.id)
    assert Repo.aggregate(ClientLabValue, :count) == 2
  end

  test "a failed save keeps the form open with errors in Greek", ctx do
    conn = Plug.Conn.put_session(ctx.conn, "locale", "el")
    view = record_tab(conn, ctx.client)

    html = submit(view, %{measured_on: "2026-03-02", values: %{potassium: "45", hdl: "abc"}})

    assert html =~ "Συμπληρώστε σε mmol/L (1,5–9)."
    assert html =~ "Συμπληρώστε αριθμό."
    assert has_element?(view, "#client-labs-add[open]")
    assert has_element?(view, ~s(#client-labs-value-potassium[value="45"]))
    assert Repo.aggregate(ClientLabValue, :count) == 0

    assert render_submit(view, "labs_save", %{"labs" => %{"measured_on" => "2026-03-02"}}) =~
             "Συμπληρώστε τουλάχιστον μία τιμή."
  end

  test "two dates draw a trend; two readings on one date do not", ctx do
    record = record(ctx)
    labs(ctx, record, "2026-03-02", %{"ldl" => "130", "tsh" => "2.35"})
    labs(ctx, record, "2026-03-02", %{"tsh" => "2.5"})
    labs(ctx, record, "2026-05-02", %{"ldl" => "118"})

    view = record_tab(ctx.conn, ctx.client)
    view |> element("#client-labs-marker-tsh button") |> render_click()
    refute has_element?(view, "#client-labs-chart")
    assert has_element?(view, "#client-labs-detail", "2.35")

    view |> element("#client-labs-marker-ldl button") |> render_click()
    assert has_element?(view, "#client-labs-chart svg.mh-chart")

    assert has_element?(
             view,
             "#client-labs-detail",
             "Reference ranges differ between labs; the report's own range applies."
           )
  end

  test "a forged marker in select is ignored", ctx do
    labs(ctx, record(ctx), "2026-03-02", %{"ldl" => "130"})
    view = record_tab(ctx.conn, ctx.client)

    render_click(view, "labs_select", %{"marker" => "<script>"})
    assert has_element?(view, "#client-labs-detail", "LDL cholesterol")
  end

  test "the usual range shows for an adult, not for a child or in pregnancy", ctx do
    record = record(ctx)
    labs(ctx, record, "2026-03-02", %{"hba1c" => "6.1"})
    range = "Usual adult range: below 5.7 %"

    intake(record, %{age: 40, sex: "female", assessed_on: Date.add(Date.utc_today(), -20)})
    assert render(record_tab(ctx.conn, ctx.client)) =~ range

    intake(record, %{
      age: 40,
      sex: "female",
      pregnancy_weeks: 20,
      assessed_on: Date.add(Date.utc_today(), -10)
    })

    refute render(record_tab(ctx.conn, ctx.client)) =~ range

    intake(record, %{age: 11, sex: "female"})
    refute render(record_tab(ctx.conn, ctx.client)) =~ range
  end

  test "a forged delete id leaves another nutritionist's value", ctx do
    other_pro = user_fixture()
    other_client = user_fixture()

    Repo.insert!(%TutorClientAssignment{
      professional_id: other_pro.id,
      client_id: other_client.id
    })

    {:ok, other_record} = Professionals.ensure_client_record(other_pro.id, other_client)

    {:ok, [theirs]} =
      Professionals.create_client_lab_values(other_pro.id, other_record, %{
        "measured_on" => "2026-03-02",
        "values" => %{"ldl" => "130"}
      })

    view = record_tab(ctx.conn, ctx.client)

    for id <- [to_string(theirs.id), "x"] do
      assert render_click(view, "labs_delete", %{"id" => id}) =~ "Lab value not found."
    end

    assert Repo.get(ClientLabValue, theirs.id)
  end

  test "the owner deletes a value", ctx do
    [value] = labs(ctx, record(ctx), "2026-03-02", %{"ldl" => "130"})
    view = record_tab(ctx.conn, ctx.client)

    assert view |> element("#client-lab-value-#{value.id} button", "Delete") |> render_click() =~
             "Lab value deleted."

    refute Repo.get(ClientLabValue, value.id)
    assert has_element?(view, "#client-labs-empty")
  end

  test "a visit of another file is refused", ctx do
    record(ctx)
    other_client = user_fixture()

    Repo.insert!(%TutorClientAssignment{
      professional_id: ctx.pro.id,
      client_id: other_client.id
    })

    {:ok, other_record} = Professionals.ensure_client_record(ctx.pro.id, other_client)

    {:ok, foreign} =
      Professionals.create_consultation_note(%{
        professional_client_id: other_record.id,
        visit_date: ~D[2026-03-02],
        visit_number: 1
      })

    view = record_tab(ctx.conn, ctx.client)

    html =
      render_submit(view, "labs_save", %{
        "labs" => %{
          "measured_on" => "2026-03-02",
          "consultation_note_id" => to_string(foreign.id),
          "values" => %{"ldl" => "130"}
        }
      })

    assert html =~ "Choose one of this client&#39;s visits."
    assert Repo.aggregate(ClientLabValue, :count) == 0
  end

  test "after a visit is deleted its number is gone from the table", ctx do
    record = record(ctx)

    {:ok, note} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_date: ~D[2026-03-02],
        visit_number: 7
      })

    [value] =
      labs(ctx, record, "", %{"ldl" => "130"}, %{"consultation_note_id" => to_string(note.id)})

    view = record_tab(ctx.conn, ctx.client)
    assert has_element?(view, "#client-lab-value-#{value.id}", "Visit 7")
    assert has_element?(view, "#client-labs-visit option", "Visit 7")

    render_click(view, "delete_visit", %{"id" => to_string(note.id)})

    refute has_element?(view, "#client-lab-value-#{value.id}", "Visit 7")
    assert has_element?(view, "#client-lab-value-#{value.id}", "—")
  end

  test "the Timeline and the access log name the values' date only", ctx do
    labs(ctx, record(ctx), "2026-03-02", %{"hba1c" => "6.1", "ldl" => "130"})

    {:ok, view, _html} =
      live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}?tab=timeline")

    assert render(view) =~ "2 lab values recorded"
    assert render(view) =~ "HbA1c 6.1 %"

    assert has_element?(
             view,
             ~s(a[href="/nutritionist/clients/#{ctx.client.id}?tab=record#client-labs"])
           )

    view |> element("#access-log-show") |> render_click()

    assert has_element?(
             view,
             ~s(#access-log-entries [data-action="lab_values_added"]),
             "Added lab values"
           )

    refute has_element?(view, "#access-log-entries", "HbA1c")
  end

  test "the record page shows them read-only, off the paper, with the CSV link", ctx do
    record = record(ctx)
    [value] = labs(ctx, record, "2026-03-02", %{"ldl" => "130"})
    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/records/#{record.id}")

    assert has_element?(view, "#record-labs.print\\:hidden #client-lab-value-#{value.id}", "130")
    refute has_element?(view, "#client-labs-form")
    refute has_element?(view, "#client-lab-value-#{value.id} button")

    assert has_element?(
             view,
             ~s(a#export-labs-csv[href="/nutritionist/exports/clients/#{record.id}/labs.csv"])
           )
  end

  test "the Record tab renders in Greek", ctx do
    labs(ctx, record(ctx), "2026-03-02", %{"hba1c" => "6.1"})
    conn = Plug.Conn.put_session(ctx.conn, "locale", "el")
    html = render(record_tab(conn, ctx.client))

    assert html =~ "Εργαστηριακές τιμές"
    assert html =~ "Τις βλέπετε μόνο εσείς"
    assert html =~ "6,1 %"
    assert html =~ "Γλυκόζη νηστείας"
  end

  test "in the client's own copy of the file", ctx do
    record = record(ctx)
    labs(ctx, record, "2026-03-02", %{"ferritin" => "4321"})

    copy = Professionals.client_record_export(ctx.client.id, record.id)
    assert [%{marker: "ferritin", measured_on: ~D[2026-03-02]} = lab] = copy.lab_values
    assert inspect(lab.value) =~ "4321"
  end

  test "never on the client's pages or the printouts", ctx do
    record = record(ctx)
    labs(ctx, record, "2026-03-02", %{"ferritin" => "4321"})

    client_conn = log_in_user(build_conn(), ctx.client)
    {:ok, _view, html} = live(client_conn, "/en/my-nutritionist")
    refute html =~ "4321"
    refute html =~ "Ferritin"

    {:ok, _view, html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}/plan/print")
    refute html =~ "4321"

    {:ok, _view, html} = live(ctx.conn, ~p"/nutritionist/records/#{record.id}/progress")
    refute html =~ "4321"
  end
end
