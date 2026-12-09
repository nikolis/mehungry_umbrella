defmodule MehungryWeb.NutritionistLive.ClientResearchTest do
  @moduledoc """
  Research notes connected to clients (worklist P2-10): the client file shows
  the nutritionist's saved findings for each of the client's conditions with a
  link into that condition's research, and a note reaches a message or the AI
  plan brief only when the nutritionist picks it — as an editable draft.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Health.Condition
  alias Mehungry.Professionals.{AssignmentMessage, ResearchNotes, TutorClientAssignment}

  setup %{conn: conn} do
    nutritionist = user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client.id,
        full_name: "Research Client"
      })

    gout = Repo.insert!(%Condition{name: "Gout", category: "Musculoskeletal", icd10_code: "M10"})
    {:ok, _} = Professionals.add_client_condition(record.id, gout.id)

    %{
      conn: log_in_user(conn, nutritionist),
      nutritionist: nutritionist,
      client: client,
      gout: gout
    }
  end

  test "shows my saved findings per condition with a link into its research", %{
    conn: conn,
    nutritionist: n,
    client: client,
    gout: gout
  } do
    {:ok, mine} =
      ResearchNotes.create_custom(n.id, %{
        condition_id: gout.id,
        body: "Cherries may lower flare risk."
      })

    other = user_fixture()

    {:ok, _} =
      ResearchNotes.create_custom(other.id, %{condition_id: gout.id, body: "Someone else's note"})

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")

    section = view |> element("#client-research-#{gout.id}") |> render()
    assert section =~ "Your saved findings for Gout"
    assert section =~ "Cherries may lower flare risk."
    refute section =~ "Someone else&#39;s note"
    assert section =~ ~s(href="/nutritionist/research/#{gout.id}")
    assert has_element?(view, "#research-note-#{mine.id}")
  end

  test "a condition with nothing saved says so", %{conn: conn, client: client, gout: gout} do
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
    assert view |> element("#client-research-#{gout.id}") |> render() =~ "Nothing saved yet"
  end

  test "Use in a message puts the note in the composer as a draft, sending nothing", %{
    conn: conn,
    nutritionist: n,
    client: client,
    gout: gout
  } do
    {:ok, note} =
      ResearchNotes.create_custom(n.id, %{condition_id: gout.id, body: "Drink more water."})

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")

    view
    |> element(~s|#research-note-#{note.id} button[phx-value-to="message"]|)
    |> render_click()

    assert_patch(view, ~p"/nutritionist/clients/#{client.id}?tab=messages")
    assert has_element?(view, "#note-hint-message")
    assert has_element?(view, "textarea[name=body]", "Drink more water.")
    assert Repo.aggregate(AssignmentMessage, :count) == 0
  end

  test "Use in the plan brief opens Draft with AI with the note in the brief", %{
    conn: conn,
    nutritionist: n,
    client: client,
    gout: gout
  } do
    {:ok, note} =
      ResearchNotes.create_custom(n.id, %{condition_id: gout.id, body: "Low purine dinners."})

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")

    # The AI brief is on the Plan (5-J): the note opens it there.
    {:ok, plan, _html} =
      view
      |> element(~s|#research-note-#{note.id} button[phx-value-to="plan"]|)
      |> render_click()
      |> follow_redirect(conn)

    assert has_element?(plan, "#note-hint-plan")
    assert plan |> element("#ai-brief") |> render() =~ "Low purine dinners."
  end

  test "another nutritionist's note id does nothing", %{conn: conn, client: client, gout: gout} do
    other = user_fixture()

    {:ok, theirs} =
      ResearchNotes.create_custom(other.id, %{condition_id: gout.id, body: "Secret"})

    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{client.id}")
    render_click(view, "use_note", %{"id" => to_string(theirs.id), "to" => "message"})

    refute has_element?(view, "#note-hint-message")
    refute render(view) =~ "Secret"
  end
end
