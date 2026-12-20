defmodule Mehungry.Professionals.QuestionnaireRequestTest do
  @moduledoc """
  Worklist P1-05: the nutritionist's questionnaire reaches a new client before
  the first session — in the booking-accepted email, and on demand ("Send
  questionnaire"). `Professionals.questionnaire_request/2` decides whether to
  ask and where the link goes; it never nags someone who has started answering.
  """
  use Mehungry.DataCase, async: true
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Swoosh.TestAssertions

  alias Mehungry.{Onboarding, Professionals, Repo}
  alias Mehungry.ObanWorkers.{AppointmentMailerWorker, ClientConnectionMailerWorker}
  alias Mehungry.Professionals.TutorClientAssignment

  setup do
    professional = user_fixture()
    client = user_fixture()

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: professional.id,
        display_name: "Dr. Questions",
        specialization: "Clinical"
      })

    {:ok, question} =
      Onboarding.create_question(%{
        scope: "client",
        professional_id: professional.id,
        prompt_en: "What do you usually eat for breakfast?",
        question_type: "value",
        value_kind: "text",
        active: true
      })

    %{professional: professional, client: client, question: question}
  end

  defp connect(%{professional: p, client: c}),
    do: Repo.insert!(%TutorClientAssignment{professional_id: p.id, client_id: c.id})

  describe "questionnaire_request/2" do
    test "a stranger is not asked", %{professional: p, client: c} do
      assert Professionals.questionnaire_request(p.id, c.id) == nil
    end

    test "a client is sent straight to it", ctx do
      connect(ctx)
      assert Professionals.questionnaire_request(ctx.professional.id, ctx.client.id) == :answer
    end

    test "an invited booker is told to accept the invitation first", %{professional: p, client: c} do
      {:ok, _} = Professionals.invite_client_by_id(p.id, c.id)
      assert Professionals.questionnaire_request(p.id, c.id) == :accept_invitation_first
    end

    test "someone who has started answering is not asked again", ctx do
      connect(ctx)
      {:ok, record} = Professionals.ensure_client_record(ctx.professional.id, ctx.client)

      Onboarding.upsert_answers(
        "professional_client",
        record.id,
        %{to_string(ctx.question.id) => %{"value_text" => "Oats"}},
        [ctx.question]
      )

      assert Professionals.questionnaire_request(ctx.professional.id, ctx.client.id) == nil

      assert %{total: 1, answered: 1} =
               Professionals.questionnaire_status(ctx.professional.id, ctx.client.id)
    end

    test "a saved blank is not counted as answered (9-E)", ctx do
      connect(ctx)
      {:ok, record} = Professionals.ensure_client_record(ctx.professional.id, ctx.client)

      Onboarding.upsert_answers(
        "professional_client",
        record.id,
        %{to_string(ctx.question.id) => %{"value_text" => "  "}},
        [ctx.question]
      )

      assert %{total: 1, answered: 0} =
               Professionals.questionnaire_status(ctx.professional.id, ctx.client.id)
    end
  end

  describe "booking-accepted email" do
    defp accepted_appointment(%{professional: p, client: c}) do
      {:ok, appt} =
        Professionals.create_appointment(%{
          professional_id: p.id,
          client_id: c.id,
          scheduled_at: ~N[2099-03-01 10:00:00],
          ends_at: ~N[2099-03-01 11:00:00],
          title: "First consult",
          status: "accepted"
        })

      appt
    end

    test "asks a client to answer the questionnaire, linking to it", ctx do
      connect(ctx)
      appt = accepted_appointment(ctx)

      :ok =
        perform_job(AppointmentMailerWorker, %{"kind" => "accepted", "appointment_id" => appt.id})

      assert_email_sent(fn email ->
        assert email.text_body =~ "answer Dr. Questions's questionnaire"
        assert email.text_body =~ "/nutritionist-onboarding/#{ctx.professional.id}"
      end)
    end

    test "tells an invited booker to accept first, linking to their hub", ctx do
      {:ok, _} = Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id)
      appt = accepted_appointment(ctx)

      :ok =
        perform_job(AppointmentMailerWorker, %{"kind" => "accepted", "appointment_id" => appt.id})

      assert_email_sent(fn email ->
        email.text_body =~ "Accept the invitation" and email.text_body =~ "/my-nutritionist"
      end)
    end

    test "says nothing about it to someone who is neither", ctx do
      appt = accepted_appointment(ctx)

      :ok =
        perform_job(AppointmentMailerWorker, %{"kind" => "accepted", "appointment_id" => appt.id})

      assert_email_sent(fn email -> not (email.text_body =~ "questionnaire") end)
    end
  end

  describe "Send questionnaire email" do
    test "emails a client the link", ctx do
      connect(ctx)

      {:ok, _job} =
        ClientConnectionMailerWorker.enqueue_questionnaire(ctx.professional.id, ctx.client.id)

      assert %{success: 1} = Oban.drain_queue(queue: :mailers)

      assert_email_sent(fn email ->
        assert [{_, to}] = email.to
        assert to == ctx.client.email
        assert email.text_body =~ "/nutritionist-onboarding/#{ctx.professional.id}"
      end)
    end

    test "sends nothing to someone who isn't a client or invited", ctx do
      {:ok, _job} =
        ClientConnectionMailerWorker.enqueue_questionnaire(ctx.professional.id, ctx.client.id)

      Oban.drain_queue(queue: :mailers)
      refute_email_sent()
    end
  end

  # Outside review D-6: the questionnaire can go with the invitation.
  describe "invite and send questionnaire" do
    defp greek(user) do
      {:ok, _} =
        user.id
        |> Mehungry.Accounts.get_user_profile_by_user_id()
        |> Mehungry.Accounts.update_user_profile(%{language_preference: "el"})

      user
    end

    defp answer(ctx, text) do
      {:ok, record} = Professionals.ensure_client_record(ctx.professional.id, ctx.client)

      Onboarding.upsert_answers(
        "professional_client",
        record.id,
        %{to_string(ctx.question.id) => %{"value_text" => text}},
        [ctx.question]
      )
    end

    test "stamps the invitation, flags the notification and says so in the email", ctx do
      {:ok, inv} =
        Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id, nil,
          questionnaire: true
        )

      assert %DateTime{} = inv.questionnaire_requested_at

      assert [n] = Mehungry.Notifications.list(ctx.client.id)
      assert n.type == "invitation"
      assert n.data["questionnaire"] == true

      assert %{failure: 0} = Oban.drain_queue(queue: :mailers)

      assert_email_sent(fn email ->
        assert email.text_body =~ "They have also sent you their questionnaire"
        assert email.html_body =~ "They have also sent you their questionnaire"
        assert email.text_body =~ "consent"
        assert email.text_body =~ "/en/my-nutritionist"
      end)
    end

    test "a Greek client reads it in Greek", ctx do
      greek(ctx.client)

      {:ok, _} =
        Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id, nil,
          questionnaire: true
        )

      Oban.drain_queue(queue: :mailers)

      assert_email_sent(fn email ->
        assert email.text_body =~ "Σας έστειλε επίσης το ερωτηματολόγιό του/της"
        assert email.text_body =~ "/el/my-nutritionist"
      end)
    end

    test "a plain invitation has none of it", ctx do
      {:ok, inv} = Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id)

      assert inv.questionnaire_requested_at == nil
      assert [n] = Mehungry.Notifications.list(ctx.client.id)
      refute Map.has_key?(n.data, "questionnaire")

      Oban.drain_queue(queue: :mailers)
      assert_email_sent(fn email -> not (email.text_body =~ "questionnaire") end)
    end

    test "is ignored when the nutritionist asks their clients nothing", ctx do
      {:ok, _} = Onboarding.update_question(ctx.question, %{active: false})

      {:ok, inv} =
        Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id, nil,
          questionnaire: true
        )

      assert inv.questionnaire_requested_at == nil
      assert [n] = Mehungry.Notifications.list(ctx.client.id)
      refute Map.has_key?(n.data, "questionnaire")
    end

    test "a plain re-invite of someone who declined clears the old stamp", ctx do
      {:ok, inv} =
        Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id, nil,
          questionnaire: true
        )

      {:ok, _} = Professionals.decline_invitation(inv.id, ctx.client.id)
      {:ok, again} = Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id)

      assert again.id == inv.id
      assert again.questionnaire_requested_at == nil
    end

    test "a pending invitation is not upgraded", ctx do
      {:ok, inv} = Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id)

      assert {:error, :already_invited} =
               Professionals.invite_client_by_id(ctx.professional.id, ctx.client.id, nil,
                 questionnaire: true
               )

      assert Repo.reload(inv).questionnaire_requested_at == nil
    end

    test "by email: the same answer for a known and an unknown address", ctx do
      claim = fn token -> "https://example.test/claim/" <> token end

      assert {:ok, :sent} =
               Professionals.invite_by_email(ctx.professional.id, ctx.client.email, nil, claim,
                 questionnaire: true
               )

      assert {:ok, :sent} =
               Professionals.invite_by_email(
                 ctx.professional.id,
                 "newcomer@example.com",
                 nil,
                 claim,
                 questionnaire: true
               )

      assert [%{questionnaire_requested_at: %DateTime{}}] =
               Professionals.list_sent_invitations(ctx.professional.id)

      assert [%{questionnaire_requested_at: %DateTime{}}] =
               Professionals.list_join_invitations(ctx.professional.id)

      # The invitation to join went out at once and mentions the questionnaire.
      assert_email_sent(fn email ->
        assert [{_, "newcomer@example.com"}] = email.to
        assert email.text_body =~ "their questionnaire will be waiting for you"
        assert email.html_body =~ "their questionnaire will be waiting for you"
        assert email.text_body =~ "/claim/"
      end)
    end

    test "by email, plain: the invitation to join says nothing about it", ctx do
      assert {:ok, :sent} =
               Professionals.invite_by_email(
                 ctx.professional.id,
                 "newcomer@example.com",
                 nil,
                 &("https://example.test/claim/" <> &1)
               )

      assert [%{questionnaire_requested_at: nil}] =
               Professionals.list_join_invitations(ctx.professional.id)

      assert_email_sent(fn email -> not (email.text_body =~ "questionnaire") end)
    end

    test "a Greek nutritionist's invitation to join is in Greek", ctx do
      greek(ctx.professional)

      assert {:ok, :sent} =
               Professionals.invite_by_email(
                 ctx.professional.id,
                 "neos@example.com",
                 nil,
                 &("https://example.test/claim/" <> &1),
                 questionnaire: true
               )

      assert_email_sent(fn email ->
        assert email.text_body =~ "θα σας περιμένει το ερωτηματολόγιό του/της"
        assert email.html_body =~ "θα σας περιμένει το ερωτηματολόγιό του/της"
      end)
    end

    test "the Accounts facade passes the option through" do
      assert {:ok, email} =
               Mehungry.Accounts.deliver_client_onboarding_invite(
                 "someone@example.com",
                 "Dr. Questions",
                 "https://example.test/claim/abc",
                 nil,
                 "en",
                 questionnaire?: true
               )

      assert email.text_body =~ "their questionnaire will be waiting for you"
    end

    test "questionnaire_after_connect?/2 — only after accepting, until the first answer", ctx do
      %{professional: p, client: c} = ctx
      other = user_fixture()

      {:ok, inv} = Professionals.invite_client_by_id(p.id, c.id, nil, questionnaire: true)
      refute Professionals.questionnaire_after_connect?(p.id, c.id)

      {:ok, _} = Professionals.accept_invitation(inv.id, c.id)
      assert Professionals.questionnaire_after_connect?(p.id, c.id)
      refute Professionals.questionnaire_after_connect?(other.id, c.id)
      refute Professionals.questionnaire_after_connect?(p.id, other.id)

      answer(ctx, "Oats")
      refute Professionals.questionnaire_after_connect?(p.id, c.id)
    end

    test "questionnaire_after_connect?/2 is false for a plain invitation", ctx do
      %{professional: p, client: c} = ctx
      {:ok, inv} = Professionals.invite_client_by_id(p.id, c.id)
      {:ok, _} = Professionals.accept_invitation(inv.id, c.id)

      refute Professionals.questionnaire_after_connect?(p.id, c.id)
    end

    test "questionnaire_after_connect?/2 is false once the questions are switched off", ctx do
      %{professional: p, client: c} = ctx
      {:ok, inv} = Professionals.invite_client_by_id(p.id, c.id, nil, questionnaire: true)
      {:ok, _} = Professionals.accept_invitation(inv.id, c.id)
      {:ok, _} = Onboarding.update_question(ctx.question, %{active: false})

      refute Professionals.questionnaire_after_connect?(p.id, c.id)
    end
  end

  describe "questionnaire_progress/2" do
    test "nil when the nutritionist asks nothing", ctx do
      {:ok, _} = Onboarding.update_question(ctx.question, %{active: false})
      assert Professionals.questionnaire_progress(ctx.professional.id, ctx.client.id) == nil
    end

    test "not sent, then sent by Send questionnaire", ctx do
      connect(ctx)

      assert %{state: :not_sent, sent_at: nil, answered: 0, total: 1} =
               Professionals.questionnaire_progress(ctx.professional.id, ctx.client.id)

      Professionals.request_questionnaire(ctx.professional.id, ctx.client.id)

      assert %{state: :sent, sent_at: %DateTime{}} =
               Professionals.questionnaire_progress(ctx.professional.id, ctx.client.id)

      # Another nutritionist's view of the same person is untouched.
      other = user_fixture()

      {:ok, _} =
        Onboarding.create_question(%{
          scope: "client",
          professional_id: other.id,
          prompt_en: "Anything else?",
          question_type: "value",
          value_kind: "text",
          active: true
        })

      assert %{state: :not_sent, sent_at: nil} =
               Professionals.questionnaire_progress(other.id, ctx.client.id)
    end

    test "sent with the invitation, then answered", ctx do
      %{professional: p, client: c} = ctx
      {:ok, inv} = Professionals.invite_client_by_id(p.id, c.id, nil, questionnaire: true)
      {:ok, _} = Professionals.accept_invitation(inv.id, c.id)

      assert %{state: :sent, sent_at: sent_at} = Professionals.questionnaire_progress(p.id, c.id)
      assert sent_at == inv.questionnaire_requested_at

      {:ok, record} = Professionals.ensure_client_record(p.id, c)

      Onboarding.upsert_answers(
        "professional_client",
        record.id,
        %{to_string(ctx.question.id) => %{"value_text" => "Oats"}},
        [ctx.question]
      )

      assert %{state: :all_answered, answered: 1, total: 1} =
               Professionals.questionnaire_progress(p.id, c.id)
    end

    test "started: some answered, some not", ctx do
      connect(ctx)

      {:ok, _} =
        Onboarding.create_question(%{
          scope: "client",
          professional_id: ctx.professional.id,
          prompt_en: "And for lunch?",
          question_type: "value",
          value_kind: "text",
          active: true
        })

      {:ok, record} = Professionals.ensure_client_record(ctx.professional.id, ctx.client)

      Onboarding.upsert_answers(
        "professional_client",
        record.id,
        %{to_string(ctx.question.id) => %{"value_text" => "Oats"}},
        [ctx.question]
      )

      assert %{state: :started, answered: 1, total: 2} =
               Professionals.questionnaire_progress(ctx.professional.id, ctx.client.id)
    end
  end
end
