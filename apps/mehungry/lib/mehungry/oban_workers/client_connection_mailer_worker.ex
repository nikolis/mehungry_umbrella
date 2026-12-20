defmodule Mehungry.ObanWorkers.ClientConnectionMailerWorker do
  @moduledoc """
  Emails for the nutritionist ↔ client connection, sent off the request cycle on
  the `:mailers` queue:

    * `"invitation"` — a nutritionist invited a registered user. Sent at once;
      skipped if the invitation is no longer pending when the job runs.
    * `"questionnaire"` — the nutritionist asked the client to fill in their
      questionnaire ("Send questionnaire" on the client file). Skipped if the
      client has started it meanwhile, or isn't connected or invited.
    * `"consent"` — the nutritionist asked the client for their health-data
      consent (5-B, "Request consent" on the client file's Food & safety card).
      Skipped if the client has given it meanwhile or is no longer a client.
    * `"plan_published"` — the nutritionist approved an AI draft into the
      client's calendar (`PlanDrafts.approve/1`).
    * `"message"` — the first unread message in a thread. Queued a couple of
      minutes after the message so someone who has the thread open (and so has
      already read it) is not emailed; skipped if the message was read meanwhile.

  Both are queued from `Mehungry.Professionals` (`invite_client_by_id/4`,
  `send_message/4`), so every client — LiveView, REST, mobile — triggers them.
  Addresses that can't receive mail (a Facebook login's placeholder address, an
  unclaimed managed client) are skipped. Links are built with
  `Mehungry.AppLinks.site_url/1`.
  """

  use Oban.Worker, queue: :mailers, max_attempts: 3

  alias Mehungry.Accounts
  alias Mehungry.Accounts.{User, UserNotifier}
  alias Mehungry.AppLinks
  alias Mehungry.Professionals
  alias Mehungry.Professionals.{AssignmentMessage, TutorInvitation}
  alias Mehungry.Repo

  # How long a message may sit unread before its email goes out.
  @message_delay_seconds 120

  @doc "Queue the invitation email for a just-created (or re-opened) invitation."
  def enqueue_invitation(%TutorInvitation{id: id}) do
    %{"kind" => "invitation", "invitation_id" => id} |> new() |> Oban.insert()
  end

  @doc "Queue the questionnaire request email from `professional_id` to `client_id`."
  def enqueue_questionnaire(professional_id, client_id) do
    %{"kind" => "questionnaire", "professional_id" => professional_id, "client_id" => client_id}
    |> new()
    |> Oban.insert()
  end

  @doc "Queue the health-data consent request email from `professional_id` to `client_id`."
  def enqueue_consent(professional_id, client_id) do
    %{"kind" => "consent", "professional_id" => professional_id, "client_id" => client_id}
    |> new()
    |> Oban.insert()
  end

  @doc """
  Queue the 'your meal plan is ready' email for an approved draft, or for a week
  the nutritionist sent (`%{professional_id, client_id, start_date}`, 8-E).
  """
  def enqueue_plan_published(%{professional_id: _, client_id: _, start_date: %Date{}} = draft) do
    %{
      "kind" => "plan_published",
      "professional_id" => draft.professional_id,
      "client_id" => draft.client_id,
      "start_date" => Date.to_iso8601(draft.start_date)
    }
    |> new()
    |> Oban.insert()
  end

  @doc "Queue the unread-message email, delayed so an open thread is not emailed."
  def enqueue_message(%AssignmentMessage{id: id}) do
    %{"kind" => "message", "message_id" => id}
    |> new(schedule_in: @message_delay_seconds)
    |> Oban.insert()
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"kind" => "invitation", "invitation_id" => id}}) do
    with %TutorInvitation{status: "pending"} = inv <- Repo.get(TutorInvitation, id),
         %User{} = client <- Repo.get(User, inv.client_id),
         true <- emailable?(client) do
      UserNotifier.deliver_client_invitation(
        client.email,
        Professionals.professional_display_name(inv.professional_id),
        AppLinks.site_url("/#{locale(client)}/my-nutritionist"),
        inv.message,
        locale(client),
        # The questionnaire went with the invitation (D-6).
        questionnaire?: not is_nil(inv.questionnaire_requested_at)
      )
      |> result()
    else
      _ -> :ok
    end
  end

  def perform(%Oban.Job{
        args: %{"kind" => "questionnaire", "professional_id" => pid, "client_id" => cid}
      }) do
    with %User{} = client <- Repo.get(User, cid),
         true <- emailable?(client),
         kind when kind in [:answer, :accept_invitation_first] <-
           Professionals.questionnaire_request(pid, cid) do
      path =
        if kind == :answer,
          do: "/#{locale(client)}/nutritionist-onboarding/#{pid}",
          else: "/#{locale(client)}/my-nutritionist"

      UserNotifier.deliver_questionnaire_request(
        client.email,
        Professionals.professional_display_name(pid),
        kind,
        AppLinks.site_url(path),
        locale(client)
      )
      |> result()
    else
      _ -> :ok
    end
  end

  def perform(%Oban.Job{
        args: %{"kind" => "consent", "professional_id" => pid, "client_id" => cid}
      }) do
    with %User{} = client <- Repo.get(User, cid),
         true <- emailable?(client),
         %{} <- Professionals.get_assignment(pid, cid),
         false <- Professionals.clinical_consent_granted?(cid) do
      UserNotifier.deliver_consent_request(
        client.email,
        Professionals.professional_display_name(pid),
        AppLinks.site_url("/#{locale(client)}/my-nutritionist"),
        locale(client)
      )
      |> result()
    else
      _ -> :ok
    end
  end

  def perform(%Oban.Job{
        args: %{
          "kind" => "plan_published",
          "professional_id" => pid,
          "client_id" => cid,
          "start_date" => start
        }
      }) do
    with %User{} = client <- Repo.get(User, cid),
         true <- emailable?(client) do
      UserNotifier.deliver_plan_published(
        client.email,
        Professionals.professional_display_name(pid),
        Date.from_iso8601!(start),
        # The hub leads with the week's plan and its PDF (8-E).
        AppLinks.site_url("/#{locale(client)}/my-nutritionist"),
        locale(client)
      )
      |> result()
    else
      _ -> :ok
    end
  end

  def perform(%Oban.Job{args: %{"kind" => "message", "message_id" => id}}) do
    with %AssignmentMessage{read_at: nil} = message <- Repo.get(AssignmentMessage, id),
         recipient_id = recipient_id(message),
         %User{} = recipient <- Repo.get(User, recipient_id),
         true <- emailable?(recipient) do
      UserNotifier.deliver_new_message(
        recipient.email,
        sender_name(message),
        thread_url(message, recipient),
        locale(recipient)
      )
      |> result()
    else
      _ -> :ok
    end
  end

  defp result({:ok, _email}), do: :ok
  defp result({:error, reason}), do: {:error, reason}

  defp recipient_id(%AssignmentMessage{
         sender_user_id: sender,
         professional_id: pro,
         client_id: client
       }),
       do: if(sender == pro, do: client, else: pro)

  # The nutritionist signs with their public display name; a client with their
  # account name.
  defp sender_name(%AssignmentMessage{sender_user_id: pro, professional_id: pro}),
    do: Professionals.professional_display_name(pro)

  defp sender_name(%AssignmentMessage{sender_user_id: sender}) do
    case Repo.get(User, sender) do
      %User{name: name} when is_binary(name) and name != "" -> name
      %User{email: email} -> email
      _ -> "Your client"
    end
  end

  # The client reads on their hub; the nutritionist on that client's file.
  defp thread_url(%AssignmentMessage{client_id: client_id}, %User{id: client_id} = client),
    do: AppLinks.site_url("/#{locale(client)}/my-nutritionist#messages")

  defp thread_url(%AssignmentMessage{client_id: client_id}, _professional),
    do: AppLinks.site_url("/nutritionist/clients/#{client_id}?tab=messages")

  defp locale(%User{id: id}) do
    if Accounts.get_user_language(id) == "el", do: "el", else: "en"
  end

  @doc "Whether this person can be emailed: a real address and a login of their own."
  def emailable?(%User{email: email} = user) do
    is_binary(email) and not String.ends_with?(email, "@facebook.user") and
      not Accounts.managed_unclaimed?(user)
  end
end
