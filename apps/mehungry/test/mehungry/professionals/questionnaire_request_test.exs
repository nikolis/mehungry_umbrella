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
end
