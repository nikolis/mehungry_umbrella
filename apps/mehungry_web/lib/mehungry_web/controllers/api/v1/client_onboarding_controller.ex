defmodule MehungryWeb.Api.V1.ClientOnboardingController do
  @moduledoc """
  The per-nutritionist onboarding questionnaire a client fills (spec §18) —
  mirrors `MehungryWeb.ClientOnboardingLive`. Keyed by `:professional_id` (not the
  assignment): open to that nutritionist's client — connected, or already holding a
  `ProfessionalClient` file (`Professionals.questionnaire_access/2`; `404`
  otherwise). Answers persist against that file, which the first `PUT` creates when
  the nutritionist has not started one (`subject_type: "professional_client"`) and surface to the
  nutritionist on the client file. Prompts/options localize via `Accept-Language`
  (resolved by `SetLocale` into `conn.assigns.content_locale`). 🔒.
  """
  use MehungryWeb, :controller

  import MehungryWeb.Api.V1.JSON.Helpers

  alias Mehungry.Onboarding
  alias Mehungry.Professionals
  alias MehungryWeb.Api.V1.NutritionistJSON, as: JSON

  action_fallback MehungryWeb.Api.V1.FallbackController

  def show(conn, %{"professional_id" => professional_id}) do
    with {:ok, record, pro_id} <- fetch_record(conn, professional_id),
         :ok <- require_consent(conn) do
      json(conn, data(%{questions: questions_payload(pro_id, record, conn)}))
    end
  end

  def update(conn, %{"professional_id" => professional_id} = params) do
    with {:ok, record, pro_id} <- fetch_record(conn, professional_id),
         :ok <- require_consent(conn) do
      questions = active_questions(pro_id)
      answers = Map.get(params, "answers", %{})
      {:ok, record} = ensure_record(conn, pro_id, record)
      # The client's own save: the file's access log names them (D-8).
      Onboarding.upsert_answers("professional_client", record.id, answers, questions,
        actor_id: uid(conn)
      )

      json(conn, data(%{questions: questions_payload(pro_id, record, conn)}))
    end
  end

  # ── helpers ──────────────────────────────────────────────────────────────────

  # The questionnaire returns/collects the client's health answers, so it is gated
  # on an active Art. 9 consent (checked after the client-file 404 so "no
  # relationship" stays a 404, not a misleading 403).
  defp require_consent(conn) do
    if Professionals.clinical_consent_granted?(uid(conn)),
      do: :ok,
      else: {:error, :consent_required}
  end

  defp fetch_record(conn, professional_id) do
    with pro_id when is_integer(pro_id) <- to_int(professional_id),
         {:ok, record} <- Professionals.questionnaire_access(pro_id, uid(conn)) do
      {:ok, record, pro_id}
    else
      _ -> {:error, :not_found}
    end
  end

  # A connected client with no file yet: the first answers create it.
  defp ensure_record(conn, pro_id, nil),
    do:
      Professionals.ensure_client_record(pro_id, Mehungry.Accounts.get_user!(uid(conn)),
        actor_id: uid(conn)
      )

  defp ensure_record(_conn, _pro_id, record), do: {:ok, record}

  defp questions_payload(professional_id, record, conn) do
    questions = active_questions(professional_id)
    answers = if record, do: Onboarding.get_answers("professional_client", record.id), else: %{}
    locale = conn.assigns[:content_locale]

    Enum.map(questions, &JSON.question(&1, Map.get(answers, &1.id), locale))
  end

  # Never the clinician-only questions (5-F).
  defp active_questions(professional_id), do: Onboarding.list_client_questions(professional_id)

  defp uid(conn), do: conn.assigns.current_user.id
  defp to_int(v) when is_integer(v), do: v

  defp to_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {i, ""} -> i
      _ -> nil
    end
  end

  defp to_int(_), do: nil
end
