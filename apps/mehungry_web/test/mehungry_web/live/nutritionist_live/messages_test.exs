defmodule MehungryWeb.NutritionistLive.MessagesTest do
  @moduledoc """
  Worklist 5-K: all conversations in one place — each current client with a
  message, newest first, with their unread count; a row opens the client
  file's Messages tab.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.TutorClientAssignment

  setup %{conn: conn} do
    pro = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)
    %{conn: log_in_user(conn, pro), pro: pro}
  end

  defp client(pro, name) do
    c = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: c.id})

    {:ok, _} =
      Professionals.create_client_record(%{
        professional_id: pro.id,
        user_id: c.id,
        full_name: name
      })

    c
  end

  test "lists conversations newest first, with unread counts", %{conn: conn, pro: pro} do
    anna = client(pro, "Anna Older")
    bob = client(pro, "Bob Newer")
    _quiet = client(pro, "No Messages")

    {:ok, _} = Professionals.send_message(pro.id, anna.id, pro.id, "How was the week?")
    {:ok, _} = Professionals.send_message(pro.id, bob.id, bob.id, "I have a question")
    {:ok, _} = Professionals.send_message(pro.id, bob.id, bob.id, "About dinner")

    threads = Professionals.message_threads(pro.id)
    assert Enum.map(threads, & &1.client.id) == [bob.id, anna.id]
    assert Enum.map(threads, & &1.unread) == [2, 0]

    {:ok, view, html} = live(conn, ~p"/nutritionist/messages")
    assert html =~ "Bob Newer"
    assert html =~ "About dinner"
    assert html =~ "You:"
    refute html =~ "No Messages"

    assert has_element?(
             view,
             ~s(#thread-#{bob.id} a[href="/nutritionist/clients/#{bob.id}?tab=messages"])
           )

    assert view |> element("#thread-#{bob.id}") |> render() =~ ~r/>\s*2\s*</
  end

  test "a new message shows up without reloading", %{conn: conn, pro: pro} do
    cara = client(pro, "Cara")
    {:ok, view, html} = live(conn, ~p"/nutritionist/messages")
    assert html =~ "No messages yet"

    {:ok, _} = Professionals.send_message(pro.id, cara.id, cara.id, "Hello there")
    assert render(view) =~ "Hello there"
  end

  test "someone no longer a client is left out", %{pro: pro} do
    gone = client(pro, "Gone")
    {:ok, _} = Professionals.send_message(pro.id, gone.id, gone.id, "Bye")
    {:ok, _} = Professionals.remove_client(pro.id, gone.id)

    assert Professionals.message_threads(pro.id) == []
  end
end
