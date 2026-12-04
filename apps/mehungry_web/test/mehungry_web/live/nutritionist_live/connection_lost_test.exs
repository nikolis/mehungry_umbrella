defmodule MehungryWeb.NutritionistLive.ConnectionLostTest do
  @moduledoc """
  Worklist P1-03. A dropped connection remounts the LiveView with every modal
  and edit mode closed, so typed visit notes would vanish. The workspace layout
  carries a connection-lost banner (shown by LiveView's disconnect classes, so
  hidden in a normal render), and the clinical forms carry a `DraftKeeper` key
  so the browser keeps their text; a successful save tells the browser to drop
  it. The browser half (assets/js/hooks.js `DraftKeeper`) isn't exercised here.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})

    client = Mehungry.AccountsFixtures.user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})

    %{conn: log_in_user(conn, pro), client: client}
  end

  test "the workspace has a connection-lost banner that starts hidden", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/nutritionist")

    assert has_element?(view, "#connection-lost[hidden]", "Connection lost")
  end

  test "the visit form keeps a draft, cleared when the visit is saved", %{
    conn: conn,
    client: client
  } do
    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}")

    render_click(view, "new_visit")
    key = "visit:#{client.id}:new"

    assert has_element?(
             view,
             ~s|#new-visit-form[phx-hook="DraftKeeper"][data-draft-key="#{key}"]|
           )

    assert has_element?(view, "#visit-draft-notice.hidden")

    view
    |> form("#new-visit-form", %{
      "consultation_note" => %{
        "visit_date" => Date.to_iso8601(Date.utc_today()),
        "body" => "Ate well"
      }
    })
    |> render_submit()

    assert_push_event(view, "draft:clear", %{key: ^key})
  end

  test "a failed save keeps the draft", %{conn: conn, client: client} do
    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}")

    render_click(view, "new_visit")

    view
    |> form("#new-visit-form", %{
      "consultation_note" => %{"visit_date" => "2099-01-01", "body" => "Typed notes"}
    })
    |> render_submit()

    refute_push_event(view, "draft:clear", %{})
    assert has_element?(view, "#new-visit-form")
  end

  test "the intake form keeps a draft, cleared when it is saved", %{conn: conn, client: client} do
    {:ok, view, _html} = live(conn, "/nutritionist/clients/#{client.id}?tab=record")

    render_click(view, "edit_intake")
    key = "intake:#{client.id}:new"
    assert has_element?(view, ~s|#intake-form[data-draft-key="#{key}"]|)

    view
    |> form("#intake-form", %{"intake" => %{"goal" => "Lower HbA1c"}})
    |> render_submit()

    assert_push_event(view, "draft:clear", %{key: ^key})
  end
end
