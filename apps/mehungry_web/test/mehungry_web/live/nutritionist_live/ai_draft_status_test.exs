defmodule MehungryWeb.NutritionistLive.AiDraftStatusTest do
  @moduledoc """
  Worklist 7-D: an AI draft that is running or has failed shows on the Plan,
  the client file's Planning tab and Today — failed with why in the workspace
  language and the client's limits in words (not the planner's word stems) —
  and the draft form takes a brief and names the week it covers.
  """
  use MehungryWeb.ConnCase

  import Ecto.Query
  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.ObanWorkers.NutritionistAgentWorker
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)

    {:ok, record} =
      Professionals.set_client_allergies(record, %{
        "allergens" => ["peanuts"],
        "intolerances" => ["lactose"]
      })

    {:ok, _} = Professionals.update_client_record(record, %{full_name: "Maria Test"})

    %{conn: log_in_user(conn, pro), pro: pro, client: client}
  end

  defp failed_run(ctx, reason) do
    at = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:second)

    job =
      %{"professional_id" => ctx.pro.id, "client_id" => ctx.client.id}
      |> NutritionistAgentWorker.new()
      |> Oban.insert!()

    from(j in Oban.Job, where: j.id == ^job.id)
    |> Repo.update_all(
      set: [
        state: "discarded",
        discarded_at: at,
        errors: [%{"attempt" => 1, "at" => at, "error" => "{:error, #{inspect(reason)}}"}]
      ]
    )
  end

  defp running_run(ctx) do
    %{"professional_id" => ctx.pro.id, "client_id" => ctx.client.id}
    |> NutritionistAgentWorker.new()
    |> Oban.insert!()
  end

  test "the Plan says a draft failed, why, and the limits in words; Try again reopens the form",
       ctx do
    failed_run(ctx, :max_iterations_reached)

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan")

    banner = view |> element("#ai-draft-status") |> render()
    assert banner =~ "didn&#39;t finish"
    assert banner =~ "dishes that fit this client"
    assert banner =~ "Peanuts"
    assert banner =~ "Lactose intolerance"
    # Not the planner's internal word stems.
    refute banner =~ "groundnut"

    view |> element(~s(#ai-draft-status button[phx-click="ai_retry"])) |> render_click()
    refute has_element?(view, "#ai-draft-status")

    refute view |> element("#nutri-ai-panel") |> render() =~
             ~s(class="mt-2 bg-ink-panel border border-ink-panel2 rounded-xl p-4 hidden")
  end

  test "a failure reported live turns into the reason once the job row says it", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan")

    send(view.pid, {:nutritionist_agent, ctx.client.id, {:error, "English text"}})
    assert view |> element("#ai-draft-status") |> render() =~ "Something went wrong"

    failed_run(ctx, :no_meals_created)
    send(view.pid, :ai_status_refresh)
    assert view |> element("#ai-draft-status") |> render() =~ "no meals for the days left"
  end

  test "in Greek", ctx do
    failed_run(ctx, :max_iterations_reached)
    conn = Plug.Conn.put_session(ctx.conn, "locale", "el")

    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{ctx.client.id}/plan")
    banner = view |> element("#ai-draft-status") |> render()
    assert banner =~ "Το προσχέδιο AI δεν ολοκληρώθηκε"
    assert banner =~ "Αράπικα φιστίκια"
  end

  test "the Plan tab's status line shows a running and a failed draft (8-H)", ctx do
    running_run(ctx)

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}?tab=planning")
    assert has_element?(view, "#plan-status-state", "AI drafting")

    send(view.pid, {:nutritionist_agent, ctx.client.id, {:error, "English text"}})
    assert has_element?(view, "#plan-status-state", "the AI draft did not finish")
    # The full banner, with Retry, is on the Plan.
    assert has_element?(view, "#open-plan")
  end

  test "Today lists drafting and failed runs, live", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist")
    refute has_element?(view, "#ai-runs")

    failed_run(ctx, :crashed)
    send(view.pid, {:nutritionist_agent, ctx.client.id, {:done, "ok"}})

    run = view |> element("#ai-run-#{ctx.client.id}") |> render()
    assert run =~ "Maria Test"
    assert run =~ "didn&#39;t finish"
    assert run =~ "/nutritionist/clients/#{ctx.client.id}/plan"
  end

  test "the draft form has a labelled brief and names the week it covers", ctx do
    next = Date.add(Date.beginning_of_week(Date.utc_today()), 7)

    {:ok, view, _html} =
      live(ctx.conn, "/nutritionist/clients/#{ctx.client.id}/plan/#{Date.to_iso8601(next)}")

    assert has_element?(view, ~s(label[for="ai-brief"]), "Brief for this week")
    covers = view |> element("#ai-draft-covers") |> render()
    assert covers =~ "Covers the week"
    assert covers =~ MehungryWeb.DateFmt.strftime(next, "%-d %b")
    refute render(view) =~ "covers today onward"
  end
end
