defmodule MehungryWeb.NutritionistLive.ClientAccessLogTest do
  @moduledoc """
  Outside review D-8: the access log of a client's file — the pages that write
  an "opened" line, the panel under the Timeline (and on a past client's
  record), and that another nutritionist's client logs and shows nothing.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Ecto.Query, only: [from: 2]
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{AccessLog, ClientAccessEvent, TutorClientAssignment}

  setup %{conn: conn} do
    pro = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: pro.id,
        user_id: client.id,
        full_name: "Aoife Byrne"
      })

    Repo.delete_all(ClientAccessEvent)
    %{conn: log_in_user(conn, pro), pro: pro, client: client, record: record}
  end

  # Another nutritionist's client, with a file.
  defp foreign(_ctx) do
    other = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(other.id)
    their_client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: other.id, client_id: their_client.id})

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: other.id,
        user_id: their_client.id,
        full_name: "Not Mine"
      })

    Repo.delete_all(ClientAccessEvent)
    %{other: other, their_client: their_client, their_record: record}
  end

  defp actions(ctx),
    do:
      Repo.all(
        from(e in ClientAccessEvent,
          where: e.professional_id == ^ctx.pro.id and e.client_id == ^ctx.client.id,
          order_by: [asc: e.id],
          select: e.action
        )
      )

  defp count, do: Repo.aggregate(ClientAccessEvent, :count)

  describe "the client's file" do
    test "opening it writes one line; the Timeline tab shows the log on demand", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}?tab=timeline")
      # The static and the connected mount are one line.
      assert actions(ctx) == ~w(opened)

      assert has_element?(view, "#client-access-log #access-log-show")
      refute has_element?(view, "#access-log-entries")

      {:ok, record} = Professionals.update_client_record(ctx.record, %{phone: "+353 1 000"})

      {:ok, _} =
        Professionals.create_consultation_note(%{
          professional_client_id: record.id,
          visit_date: ~D[2026-12-01],
          weight_kg: 80,
          body: "Reflux after late dinners"
        })

      AccessLog.log(ctx.pro.id, ctx.client.id, "client_downloaded_copy", actor_id: ctx.client.id)

      html = view |> element("#access-log-show") |> render_click()
      refute has_element?(view, "#access-log-show")

      assert has_element?(
               view,
               ~s(#access-log-entries li[data-action="opened"]),
               "Opened the file"
             )

      assert has_element?(view, ~s(li[data-action="opened"]), "You")

      assert has_element?(
               view,
               ~s(li[data-action="details_edited"]),
               "Edited the client's details"
             )

      assert has_element?(view, ~s(li[data-action="visit_added"]), "Added a visit · 1 Dec 2026")

      assert has_element?(
               view,
               ~s(li[data-action="client_downloaded_copy"]),
               "Downloaded a copy of the file"
             )

      assert has_element?(view, ~s(li[data-action="client_downloaded_copy"]), "The client")

      # Nothing of the file itself.
      [log_html] = html |> Floki.parse_document!() |> Floki.find("#client-access-log")
      text = Floki.text(log_html)
      refute text =~ "Reflux"
      refute text =~ "+353"
      refute Floki.find(log_html, "a") != []

      # Not on the other tabs.
      {:ok, overview, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}")
      refute has_element?(overview, "#client-access-log")
    end

    test "\"Load older\" continues from the server's place, whatever the browser sends", ctx do
      %{their_client: their_client, other: other} = foreign(ctx)
      for _ <- 1..35, do: AccessLog.log(ctx.pro.id, ctx.client.id, "plan_sent")
      AccessLog.log(other.id, their_client.id, "plan_sent")

      {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}?tab=timeline")
      render_click(view, "access_log_more", %{})
      refute has_element?(view, "#access-log-entries")

      view |> element("#access-log-show") |> render_click()

      assert view
             |> render()
             |> Floki.parse_document!()
             |> Floki.find("#access-log-entries li")
             |> length() == 30

      assert has_element?(view, "#access-log-more")

      render_click(view, "access_log_more", %{
        "client_id" => their_client.id,
        "professional_id" => other.id,
        "cursor" => 0
      })

      rows = view |> render() |> Floki.parse_document!() |> Floki.find("#access-log-entries li")
      # 35 sends and this page's own "opened"; none of the other nutritionist's.
      assert length(rows) == 36
      refute has_element?(view, "#access-log-more")

      # Asking with someone else's ids changes nothing either.
      render_click(view, "access_log_show", %{"client_id" => their_client.id})

      assert view
             |> render()
             |> Floki.parse_document!()
             |> Floki.find("#access-log-entries li")
             |> length() == 30
    end

    test "another nutritionist's client: sent away, nothing written", ctx do
      %{their_client: their_client, their_record: their_record} = foreign(ctx)

      assert {:error, {:redirect, %{to: "/nutritionist/clients"}}} =
               live(ctx.conn, ~p"/nutritionist/clients/#{their_client.id}")

      assert {:error, {:redirect, %{to: "/nutritionist/clients"}}} =
               live(ctx.conn, ~p"/nutritionist/clients/#{their_client.id}/plan")

      for path <- [
            ~p"/nutritionist/clients/#{their_client.id}/client-view",
            ~p"/nutritionist/clients/#{their_client.id}/plan/print",
            ~p"/nutritionist/records/#{their_record.id}",
            ~p"/nutritionist/records/#{their_record.id}/progress"
          ] do
        assert {:error, {_kind, %{to: "/nutritionist/clients"}}} = live(ctx.conn, path)
      end

      assert count() == 0
    end
  end

  describe "the other pages of the file" do
    test "the plan, the client's view and the printable pages each write their line", ctx do
      {:ok, _view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}/plan")
      {:ok, _view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}/client-view")
      # The plan and the client's view are the file: one "opened" this hour.
      assert actions(ctx) == ~w(opened)

      {:ok, _view, _html} = live(ctx.conn, ~p"/nutritionist/records/#{ctx.record.id}")
      {:ok, _view, _html} = live(ctx.conn, ~p"/nutritionist/records/#{ctx.record.id}/progress")
      {:ok, _view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}/plan/print")

      assert actions(ctx) ==
               ~w(opened opened_record opened_progress_report opened_plan_print)

      # A current client's record has the log on the Timeline, not here.
      {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/records/#{ctx.record.id}")
      refute has_element?(view, "#client-access-log")
    end

    test "the client's own plan page writes nothing", ctx do
      conn = log_in_user(build_conn(), ctx.client)
      {:ok, _view, _html} = live(conn, ~p"/my-nutritionist/plan")
      assert count() == 0
    end
  end

  describe "a past client's record" do
    test "carries the log, off the paper", ctx do
      {:ok, _} = Professionals.remove_client(ctx.pro.id, ctx.client.id)

      {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/records/#{ctx.record.id}")
      assert has_element?(view, ".no-print #client-access-log #access-log-show")

      view |> element("#access-log-show") |> render_click()

      assert has_element?(
               view,
               ~s(#access-log-entries li[data-action="opened_record"]),
               "Opened the printable record"
             )
    end
  end

  test "in Greek", ctx do
    AccessLog.log(ctx.pro.id, ctx.client.id, "plan_sent", details: %{"week" => ~D[2026-12-14]})
    AccessLog.log(ctx.pro.id, ctx.client.id, "allergies_changed")
    conn = Plug.Conn.put_session(ctx.conn, "locale", "el")

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{ctx.client.id}?tab=timeline")
    assert has_element?(view, "#client-access-log", "Ιστορικό πρόσβασης")
    html = view |> element("#access-log-show") |> render_click()

    assert html =~ "Άνοιγμα φακέλου"
    assert html =~ "Αλλαγή αλλεργιών"
    assert html =~ "Αποστολή της εβδομάδας 14 Δεκ 2026"
    assert html =~ "Εσείς"
    refute html =~ "Opened the file"
  end

  describe "exports" do
    test "the visits file writes a line; another nutritionist's file does not", ctx do
      %{their_record: their_record} = foreign(ctx)

      assert ctx.conn
             |> get("/nutritionist/exports/clients/#{ctx.record.id}/visits.csv")
             |> response(200)

      assert actions(ctx) == ~w(exported_visits)

      # Another nutritionist's file is the same as a missing one.
      assert ctx.conn
             |> get("/nutritionist/exports/clients/#{their_record.id}/visits.csv")
             |> redirected_to() == "/nutritionist/clients"

      assert count() == 1
    end

    test "the client list writes a line for each client in it", ctx do
      assert ctx.conn |> get("/nutritionist/exports/clients.csv") |> response(200)
      assert actions(ctx) == ~w(exported_client_list)
    end
  end

  describe "the app" do
    test "reading a client's meals writes \"opened\"; a client who is not theirs does not", ctx do
      %{their_client: their_client} = foreign(ctx)
      conn = put_api_token(build_conn(), ctx.pro)
      range = "?start=2026-12-14&end=2026-12-20"

      assert conn
             |> get("/api/v1/nutritionist/clients/#{ctx.client.id}/meals" <> range)
             |> json_response(200)

      assert conn
             |> get("/api/v1/nutritionist/clients/#{ctx.client.id}/meals" <> range)
             |> json_response(200)

      assert actions(ctx) == ~w(opened)

      assert conn
             |> get("/api/v1/nutritionist/clients/#{their_client.id}/meals" <> range)
             |> json_response(404)

      assert count() == 1
    end
  end
end
