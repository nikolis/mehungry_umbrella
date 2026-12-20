defmodule Mehungry.ObanWorkers.PushNotificationWorker do
  @moduledoc """
  Delivers a notification to a recipient's registered devices via Expo push,
  off the request cycle on the `:mailers` queue. Enqueued by
  `MehungryWeb.Api.PushDispatch` only when the recipient is **not** currently
  connected (an in-app client already got the live `user:<id>` broadcast).

  The job args carry the already-rendered §4 notification payload (same object
  the channel and REST inbox serve), so the worker only needs the recipient's
  device tokens + title/body copy. Tokens Expo reports as `DeviceNotRegistered`
  are pruned. See `docs/implementation/notifications_system.md` §7.
  """
  use Oban.Worker, queue: :mailers, max_attempts: 3

  alias Mehungry.Notifications

  @doc "Enqueue a push for `recipient_id` carrying the §4 `notification` payload."
  def enqueue(recipient_id, notification) do
    %{"recipient_id" => recipient_id, "notification" => notification}
    |> new()
    |> Oban.insert()
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"recipient_id" => recipient_id, "notification" => notification}}) do
    case Notifications.tokens_for_user(recipient_id) do
      [] ->
        :ok

      tokens ->
        {title, body} = copy_for(notification, locale(recipient_id))
        # Unread count → app-icon badge (iOS sets `aps.badge`; Android launchers
        # that support numeric badges use it, otherwise show a dot). Includes the
        # just-persisted notification, so it matches the in-app badge.
        badge = Notifications.unread_count(recipient_id)

        messages =
          Enum.map(tokens, fn token ->
            %{to: token, title: title, body: body, data: notification, badge: badge}
          end)

        case client().push(messages) do
          {:ok, tickets} ->
            prune_dead_tokens(tokens, tickets)
            :ok

          {:error, reason} ->
            # Transport/HTTP failure — let Oban retry.
            {:error, reason}
        end
    end
  end

  # Expo returns one ticket per message, in order; drop tokens it rejects as
  # permanently unroutable so we stop pushing to uninstalled apps.
  defp prune_dead_tokens(tokens, tickets) do
    tokens
    |> Enum.zip(tickets)
    |> Enum.each(fn {token, ticket} ->
      if dead_token?(ticket), do: Notifications.delete_device_token(token)
    end)
  end

  defp dead_token?(%{"status" => "error", "details" => %{"error" => "DeviceNotRegistered"}}),
    do: true

  defp dead_token?(_), do: false

  # Push copy in the recipient's language (`language_preference`, "en" | "el").
  # Core has no Gettext backend, so the text carries explicit EN/EL variants,
  # like the appointment emails (`UserNotifier`).
  defp copy_for(%{"type" => type} = notification, locale) do
    actor = actor_name(notification, locale)
    data = Map.get(notification, "data") || %{}
    title = data["recipe_title"]

    case type do
      "follow" ->
        {tr(locale, "New follower", "Νέος ακόλουθος"),
         tr(locale, "#{actor} started following you", "#{actor} σας ακολουθεί πλέον")}

      "comment" ->
        {tr(locale, "New comment", "Νέο σχόλιο"), comment_body(actor, title, locale)}

      "comment_answer" ->
        {tr(locale, "New reply", "Νέα απάντηση"),
         tr(locale, "#{actor} replied to your comment", "#{actor} απάντησε στο σχόλιό σας")}

      "ai_ready" ->
        {tr(locale, "Your plan is ready", "Το πλάνο σας είναι έτοιμο"),
         tr(
           locale,
           "Your AI meal plan is ready to view",
           "Το πλάνο γευμάτων σας από το AI είναι έτοιμο"
         )}

      "invitation" ->
        {tr(locale, "New invitation", "Νέα πρόσκληση"),
         if data["questionnaire"] do
           tr(
             locale,
             "#{actor} invited you to connect and sent you their questionnaire",
             "#{actor} σας προσκάλεσε να συνδεθείτε και σας έστειλε το ερωτηματολόγιό του/της"
           )
         else
           tr(
             locale,
             "#{actor} invited you to connect as their client",
             "#{actor} σας προσκάλεσε να συνδεθείτε ως πελάτης"
           )
         end}

      "message" ->
        {tr(locale, "New message", "Νέο μήνυμα"),
         tr(locale, "#{actor} sent you a message", "#{actor} σας έστειλε μήνυμα")}

      "appointment_rescheduled" ->
        {tr(locale, "Appointment moved", "Το ραντεβού μετακινήθηκε"),
         tr(
           locale,
           "#{actor} changed the time of your appointment",
           "#{actor} άλλαξε την ώρα του ραντεβού σας"
         )}

      "plan_published" ->
        {tr(locale, "Your meal plan is ready", "Το πλάνο γευμάτων σας είναι έτοιμο"),
         tr(
           locale,
           "#{actor} added your meal plan to your calendar",
           "#{actor} πρόσθεσε το πλάνο γευμάτων σας στο ημερολόγιο"
         )}

      "questionnaire_requested" ->
        {tr(locale, "Questionnaire", "Ερωτηματολόγιο"),
         tr(
           locale,
           "#{actor} asked you to fill in their questionnaire",
           "#{actor} σας ζήτησε να συμπληρώσετε το ερωτηματολόγιό του/της"
         )}

      "food_preferences_requested" ->
        {tr(locale, "Food preferences", "Διατροφικές προτιμήσεις"),
         tr(
           locale,
           "#{actor} asked you to add the foods you love and must avoid",
           "#{actor} σας ζήτησε να προσθέσετε τις τροφές που αγαπάτε και όσες πρέπει να αποφεύγετε"
         )}

      "consent_requested" ->
        {tr(locale, "Your consent", "Η συγκατάθεσή σας"),
         tr(
           locale,
           "#{actor} asked you to share your food preferences and health details with them",
           "#{actor} σας ζήτησε να μοιραστείτε μαζί του/της τις διατροφικές προτιμήσεις και τα στοιχεία υγείας σας"
         )}

      "appointment_request_expired" ->
        {tr(locale, "Request lapsed", "Το αίτημα έληξε"),
         tr(
           locale,
           "#{actor} didn't answer your appointment request in time — pick another time",
           "#{actor} δεν απάντησε εγκαίρως στο αίτημα ραντεβού σας — επιλέξτε άλλη ώρα"
         )}

      "appointment_cancelled" ->
        {tr(locale, "Appointment cancelled", "Το ραντεβού ακυρώθηκε"),
         tr(
           locale,
           "#{actor} cancelled an appointment with you",
           "#{actor} ακύρωσε το ραντεβού μαζί σας"
         )}

      "record_deletion_requested" ->
        {tr(locale, "Deletion request", "Αίτημα διαγραφής"),
         tr(
           locale,
           "#{actor} asked you to delete the file you keep on them",
           "#{actor} σας ζήτησε να διαγράψετε τον φάκελο που διατηρείτε"
         )}

      "appointment_reminder" ->
        {tr(locale, "Upcoming appointment", "Επερχόμενο ραντεβού"), reminder_body(data, locale)}

      "basket_invitation" ->
        {tr(locale, "Shopping list invitation", "Πρόσκληση σε λίστα αγορών"),
         basket_body(actor, :invited, data, locale)}

      "basket_joined" ->
        {tr(locale, "Shopping list shared", "Κοινόχρηστη λίστα αγορών"),
         basket_body(actor, :joined, data, locale)}

      "content_removed" ->
        {tr(locale, "Content removed", "Αφαίρεση περιεχομένου"),
         tr(
           locale,
           "Something you posted was removed for breaking our content rules",
           "Κάτι που δημοσιεύσατε αφαιρέθηκε επειδή παραβίαζε τους κανόνες περιεχομένου μας"
         )}

      "recipe_filter_failed" ->
        {tr(locale, "Recipe kept private", "Η συνταγή παρέμεινε ιδιωτική"),
         recipe_filter_body(title, locale)}

      _ ->
        {"M3Hungry", tr(locale, "You have a new notification", "Έχετε νέα ειδοποίηση")}
    end
  end

  defp reminder_body(%{"other_name" => name}, locale) when is_binary(name) and name != "",
    do:
      tr(
        locale,
        "You have an appointment with #{name} in the next 24 hours",
        "Έχετε ραντεβού με #{name} μέσα στις επόμενες 24 ώρες"
      )

  defp reminder_body(_data, locale),
    do:
      tr(
        locale,
        "You have an appointment in the next 24 hours",
        "Έχετε ραντεβού μέσα στις επόμενες 24 ώρες"
      )

  defp basket_body(actor, kind, data, locale) do
    case {kind, data["basket_title"]} do
      {:invited, t} when is_binary(t) and t != "" ->
        tr(
          locale,
          "#{actor} invited you to share “#{t}”",
          "#{actor} σας προσκάλεσε στη λίστα «#{t}»"
        )

      {:invited, _} ->
        tr(
          locale,
          "#{actor} invited you to share a shopping list",
          "#{actor} σας προσκάλεσε σε μια λίστα αγορών"
        )

      {:joined, t} when is_binary(t) and t != "" ->
        tr(locale, "#{actor} joined “#{t}”", "#{actor} μπήκε στη λίστα «#{t}»")

      {:joined, _} ->
        tr(locale, "#{actor} joined a shopping list", "#{actor} μπήκε σε μια λίστα αγορών σας")
    end
  end

  defp recipe_filter_body(title, locale) when is_binary(title) and title != "",
    do:
      tr(
        locale,
        "“#{title}” didn't pass our recipe check, so only you can see it",
        "Η συνταγή «#{title}» δεν πέρασε τον έλεγχο συνταγών μας, οπότε τη βλέπετε μόνο εσείς"
      )

  defp recipe_filter_body(_title, locale),
    do:
      tr(
        locale,
        "A recipe of yours didn't pass our recipe check, so only you can see it",
        "Μια συνταγή σας δεν πέρασε τον έλεγχο συνταγών μας, οπότε τη βλέπετε μόνο εσείς"
      )

  defp comment_body(actor, nil, locale),
    do: tr(locale, "#{actor} commented on your recipe", "#{actor} σχολίασε τη συνταγή σας")

  defp comment_body(actor, title, locale),
    do: tr(locale, "#{actor} commented on #{title}", "#{actor} σχολίασε τη συνταγή «#{title}»")

  defp actor_name(%{"actor" => %{"alias" => alias}}, _locale) when is_binary(alias), do: alias
  defp actor_name(_notification, locale), do: tr(locale, "Someone", "Κάποιος")

  defp tr("el", _en, el), do: el
  defp tr(_locale, en, _el), do: en

  defp locale(recipient_id),
    do: if(Mehungry.Accounts.get_user_language(recipient_id) == "el", do: "el", else: "en")

  defp client do
    Application.get_env(:mehungry, :expo_push_client, Mehungry.Notifications.ExpoPush)
  end
end
