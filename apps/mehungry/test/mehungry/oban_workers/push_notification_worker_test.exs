defmodule Mehungry.ObanWorkers.PushNotificationWorkerTest do
  use Mehungry.DataCase
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures, only: [user_fixture: 0]

  alias Mehungry.Notifications
  alias Mehungry.ObanWorkers.PushNotificationWorker

  setup do
    on_exit(fn -> Application.delete_env(:mehungry, :expo_push_stub) end)
    :ok
  end

  defp notification(overrides \\ %{}) do
    Map.merge(
      %{
        "id" => 1,
        "type" => "follow",
        "actor" => %{"id" => 2, "alias" => "Maria", "avatar_url" => nil},
        "subject" => %{"type" => "user", "id" => 2},
        "data" => %{},
        "read" => false,
        "inserted_at" => "2026-10-20T10:12:00Z"
      },
      overrides
    )
  end

  test "sends one Expo message per registered token" do
    user = user_fixture()
    {:ok, _} = Notifications.register_device(user.id, "ExpoTok[a]", "ios")
    {:ok, _} = Notifications.register_device(user.id, "ExpoTok[b]", "android")

    test_pid = self()

    Application.put_env(:mehungry, :expo_push_stub,
      push: fn messages ->
        send(test_pid, {:expo_push, messages})
        {:ok, Enum.map(messages, fn _ -> %{"status" => "ok"} end)}
      end
    )

    assert :ok =
             perform_job(PushNotificationWorker, %{
               "recipient_id" => user.id,
               "notification" => notification()
             })

    assert_received {:expo_push, messages}
    assert length(messages) == 2
    assert Enum.map(messages, & &1.to) |> Enum.sort() == ["ExpoTok[a]", "ExpoTok[b]"]
    assert Enum.all?(messages, &(&1.title == "New follower"))
    assert hd(messages).data["type"] == "follow"
  end

  test "comment copy uses the recipe title" do
    user = user_fixture()
    {:ok, _} = Notifications.register_device(user.id, "ExpoTok[a]", "ios")
    test_pid = self()

    Application.put_env(:mehungry, :expo_push_stub,
      push: fn messages ->
        send(test_pid, {:expo_push, messages})
        {:ok, Enum.map(messages, fn _ -> %{"status" => "ok"} end)}
      end
    )

    note = notification(%{"type" => "comment", "data" => %{"recipe_title" => "Fasolada"}})

    assert :ok =
             perform_job(PushNotificationWorker, %{
               "recipient_id" => user.id,
               "notification" => note
             })

    assert_received {:expo_push, [msg]}
    assert msg.title == "New comment"
    assert msg.body == "Maria commented on Fasolada"
  end

  describe "copy in the recipient's language" do
    setup do
      test_pid = self()

      Application.put_env(:mehungry, :expo_push_stub,
        push: fn messages ->
          send(test_pid, {:expo_push, messages})
          {:ok, Enum.map(messages, fn _ -> %{"status" => "ok"} end)}
        end
      )

      :ok
    end

    defp device_user(language) do
      user = user_fixture()

      if language do
        {:ok, _} =
          user.id
          |> Mehungry.Accounts.get_user_profile_by_user_id()
          |> Mehungry.Accounts.update_user_profile(%{language_preference: language})
      end

      {:ok, _} = Notifications.register_device(user.id, "ExpoTok[#{user.id}]", "ios")
      user
    end

    defp push_to(user, note) do
      assert :ok =
               perform_job(PushNotificationWorker, %{
                 "recipient_id" => user.id,
                 "notification" => note
               })

      assert_received {:expo_push, [msg]}
      msg
    end

    test "an invitation that carries the questionnaire says so (D-6)" do
      note = fn data -> notification(%{"type" => "invitation", "data" => data}) end

      en = device_user(nil)
      assert push_to(en, note.(%{})).body == "Maria invited you to connect as their client"

      assert push_to(en, note.(%{"questionnaire" => true})).body ==
               "Maria invited you to connect and sent you their questionnaire"

      el = device_user("el")

      assert push_to(el, note.(%{"questionnaire" => true})).body ==
               "Maria σας προσκάλεσε να συνδεθείτε και σας έστειλε το ερωτηματολόγιό του/της"
    end

    test "a Greek user gets Greek copy" do
      user = device_user("el")

      msg = push_to(user, notification(%{"type" => "message"}))
      assert msg.title == "Νέο μήνυμα"
      assert msg.body == "Maria σας έστειλε μήνυμα"

      msg =
        push_to(
          user,
          notification(%{
            "type" => "appointment_reminder",
            "data" => %{"other_name" => "Dr. Nutri", "scheduled_at" => "2099-01-01T10:00:00Z"}
          })
        )

      assert msg.title == "Επερχόμενο ραντεβού"
      assert msg.body == "Έχετε ραντεβού με Dr. Nutri μέσα στις επόμενες 24 ώρες"

      msg = push_to(user, notification(%{"type" => "follow", "actor" => nil}))
      assert msg.body == "Κάποιος σας ακολουθεί πλέον"
    end

    test "an English user, or one with no language set, gets English copy" do
      for language <- ["en", nil] do
        user = device_user(language)

        msg = push_to(user, notification(%{"type" => "appointment_rescheduled"}))
        assert msg.title == "Appointment moved"
        assert msg.body == "Maria changed the time of your appointment"
      end
    end

    test "every known type has Greek copy, never the English fallback" do
      user = device_user("el")

      for type <-
            ~w(follow comment comment_answer ai_ready invitation message appointment_rescheduled
               appointment_reminder basket_invitation basket_joined content_removed recipe_filter_failed) do
        # A Greek actor name, so any Latin word left in the body is untranslated copy.
        actor = %{"id" => 2, "alias" => "Μαρία", "avatar_url" => nil}
        msg = push_to(user, notification(%{"type" => type, "actor" => actor}))
        refute msg.body =~ ~r/[a-z]{4,}/, "#{type}: #{msg.body}"
        refute msg.title == "M3Hungry", type
      end
    end
  end

  test "prunes a token Expo reports as DeviceNotRegistered" do
    user = user_fixture()
    {:ok, _} = Notifications.register_device(user.id, "ExpoTok[dead]", "ios")

    Application.put_env(:mehungry, :expo_push_stub,
      push: fn _messages ->
        {:ok, [%{"status" => "error", "details" => %{"error" => "DeviceNotRegistered"}}]}
      end
    )

    assert :ok =
             perform_job(PushNotificationWorker, %{
               "recipient_id" => user.id,
               "notification" => notification()
             })

    assert Notifications.tokens_for_user(user.id) == []
  end

  test "no devices → no Expo call, still :ok" do
    user = user_fixture()
    test_pid = self()

    Application.put_env(:mehungry, :expo_push_stub,
      push: fn messages ->
        send(test_pid, {:expo_push, messages})
        {:ok, []}
      end
    )

    assert :ok =
             perform_job(PushNotificationWorker, %{
               "recipient_id" => user.id,
               "notification" => notification()
             })

    refute_received {:expo_push, _}
  end

  test "transport error returns {:error, _} for Oban retry" do
    user = user_fixture()
    {:ok, _} = Notifications.register_device(user.id, "ExpoTok[a]", "ios")

    Application.put_env(:mehungry, :expo_push_stub,
      push: fn _ -> {:error, {:transport_error, :timeout}} end
    )

    assert {:error, _} =
             perform_job(PushNotificationWorker, %{
               "recipient_id" => user.id,
               "notification" => notification()
             })
  end
end
