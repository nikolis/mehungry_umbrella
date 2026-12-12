defmodule MehungryWeb.Api.V1.MyNutritionistTest do
  @moduledoc "Client-facing 'My nutritionist' surface (spec §18)."
  use MehungryWeb.ConnCase, async: true

  alias Mehungry.AccountsFixtures
  alias Mehungry.Professionals

  setup :register_and_log_in_api_user

  defp public_nutritionist(attrs \\ %{}) do
    user = AccountsFixtures.user_fixture()

    {:ok, profile} =
      Professionals.create_professional_profile(
        Map.merge(
          %{
            user_id: user.id,
            display_name: "Maria K.",
            specialization: "Clinical dietitian",
            bio: "Short bio",
            city: "Rethymno",
            is_public: true,
            degree: "BSc Nutrition and Dietetics"
          },
          attrs
        )
      )

    {user, profile}
  end

  describe "directory (GET /nutritionists)" do
    test "lists public profiles with city filters", %{conn: conn} do
      {_user, profile} = public_nutritionist()

      body = conn |> get(~p"/api/v1/nutritionists") |> json_response(200)

      assert %{"data" => data, "meta" => %{"page" => 1}, "cities" => cities} = body
      assert Enum.any?(data, &(&1["professional_id"] == profile.user_id))
      assert "Rethymno" in cities
    end

    test "filters by topic, language and mode, with the practice fields", %{conn: conn} do
      {_user, online} =
        public_nutritionist(%{
          display_name: "Online",
          specialties: ["kidney"],
          languages: ["el"],
          consults_online: true,
          degree: "BSc Dietetics"
        })

      {_user, _office} = public_nutritionist(%{display_name: "Office", specialties: ["sports"]})

      body =
        conn
        |> get(~p"/api/v1/nutritionists?topic=kidney&language=el&mode=online")
        |> json_response(200)

      assert [entry] = body["data"]
      assert entry["slug"] == online.slug
      assert entry["specialties"] == ["kidney"]
      assert entry["languages"] == ["el"]
      assert entry["consults_online"] == true

      profile = conn |> get(~p"/api/v1/nutritionists/#{online.slug}") |> json_response(200)
      assert profile["data"]["degree"] == "BSc Dietetics"
      assert profile["data"]["consults_in_person"] == true
    end

    test "slots follow ?service_id= length (P2-08)", %{conn: conn} do
      {user, profile} = public_nutritionist()

      {:ok, _} =
        Professionals.replace_availabilities(user.id, [
          %{day_of_week: 1, start_time: ~T[09:00:00], end_time: ~T[11:00:00]}
        ])

      {:ok, short} =
        Professionals.create_service(%{
          professional_id: user.id,
          kind: "session",
          name: "Short",
          duration_minutes: 30
        })

      default = conn |> get(~p"/api/v1/nutritionists/#{profile.slug}/slots") |> json_response(200)
      assert default["data"]["slot_minutes"] == 60

      short_slots =
        conn
        |> get(~p"/api/v1/nutritionists/#{profile.slug}/slots?service_id=#{short.id}")
        |> json_response(200)

      assert short_slots["data"]["slot_minutes"] == 30
      assert length(short_slots["data"]["slots"]) > length(default["data"]["slots"])
    end

    test "public profile by slug, 404 for unknown", %{conn: conn} do
      {_user, profile} = public_nutritionist()

      body = conn |> get(~p"/api/v1/nutritionists/#{profile.slug}") |> json_response(200)
      assert %{"data" => %{"slug" => slug, "payments_enabled" => _, "services" => _}} = body
      assert slug == profile.slug

      assert conn |> get(~p"/api/v1/nutritionists/does-not-exist") |> json_response(404)
    end

    test "a paid service carries the booking fee a 24h+ cancellation keeps", %{conn: conn} do
      {user, profile} = public_nutritionist()

      {:ok, _} =
        Professionals.create_service(%{
          professional_id: user.id,
          kind: "session",
          name: "Consult",
          price_cents: 5000,
          currency: "eur",
          duration_minutes: 60
        })

      body = conn |> get(~p"/api/v1/nutritionists/#{profile.slug}") |> json_response(200)
      service = Enum.find(body["data"]["services"], &(&1["name"] == "Consult"))

      assert service["price_eur"] == "€50.00"
      # 5% + €0.50
      assert service["booking_fee_eur"] == "€3.00"
    end
  end

  describe "hub (GET /me/nutritionist)" do
    test "unconnected returns empty state with pending invitations", %{conn: conn, user: user} do
      {nutritionist, _profile} = public_nutritionist()
      {:ok, _inv} = Professionals.invite_client(nutritionist.id, user.email, "join me")

      body = conn |> get(~p"/api/v1/me/nutritionist") |> json_response(200)

      assert %{
               "data" => %{
                 "connected" => false,
                 "nutritionist" => nil,
                 "pending_invitations" => [invite]
               }
             } = body

      assert invite["professional"]["professional_id"] == nutritionist.id
    end

    test "connected returns the nutritionist preview", %{conn: conn, user: user} do
      {nutritionist, profile} = public_nutritionist()
      {:ok, _inv} = Professionals.invite_client(nutritionist.id, user.email, "join me")
      [inv] = Professionals.list_pending_invitations_for_client(user.id)
      {:ok, _assignment} = Professionals.accept_invitation(inv.id, user.id)

      body = conn |> get(~p"/api/v1/me/nutritionist") |> json_response(200)

      assert %{"data" => %{"connected" => true, "nutritionist" => n}} = body
      assert n["professional_id"] == profile.user_id
      assert n["slug"] == profile.slug
    end

    test "connected even when the nutritionist has no public profile row", %{
      conn: conn,
      user: user
    } do
      # A nutritionist with an assignment but no ProfessionalProfile (mirrors the
      # web hub's "connected, no public profile" state — not the empty state).
      nutritionist = AccountsFixtures.user_fixture()
      {:ok, _inv} = Professionals.invite_client(nutritionist.id, user.email, "join me")
      [inv] = Professionals.list_pending_invitations_for_client(user.id)
      {:ok, _assignment} = Professionals.accept_invitation(inv.id, user.id)

      body = conn |> get(~p"/api/v1/me/nutritionist") |> json_response(200)

      assert %{"data" => %{"connected" => true, "nutritionist" => n}} = body
      assert n["professional_id"] == nutritionist.id
      assert n["slug"] == nil
      assert n["display_name"] == (nutritionist.name || nutritionist.email)
    end
  end

  describe "messages" do
    test "unconnected is 404, connected lists + sends", %{conn: conn, user: user} do
      assert conn |> get(~p"/api/v1/me/nutritionist/messages") |> json_response(404)

      {nutritionist, _profile} = public_nutritionist()
      {:ok, _inv} = Professionals.invite_client(nutritionist.id, user.email, "join me")
      [inv] = Professionals.list_pending_invitations_for_client(user.id)
      {:ok, _assignment} = Professionals.accept_invitation(inv.id, user.id)

      listed = conn |> get(~p"/api/v1/me/nutritionist/messages") |> json_response(200)
      assert %{"data" => %{"messages" => [], "nutritionist" => %{}}} = listed

      created =
        conn
        |> post(~p"/api/v1/me/nutritionist/messages", %{"body" => "Hello"})
        |> json_response(201)

      assert %{"data" => %{"body" => "Hello", "from_me" => true}} = created

      empty = conn |> post(~p"/api/v1/me/nutritionist/messages", %{"body" => ""})
      assert json_response(empty, 400)
    end
  end

  describe "appointments" do
    test "empty list, cross-tenant/unknown is 404", %{conn: conn} do
      assert %{"data" => []} = conn |> get(~p"/api/v1/me/appointments") |> json_response(200)
      assert conn |> get(~p"/api/v1/me/appointments/999999") |> json_response(404)
      assert conn |> delete(~p"/api/v1/me/appointments/999999") |> json_response(404)
    end

    test "booking an unavailable slot is a clean 422", %{conn: conn} do
      {nutritionist, _profile} = public_nutritionist()

      conn =
        post(conn, ~p"/api/v1/me/appointments", %{
          "professional_id" => nutritionist.id,
          "scheduled_at" => "2099-01-01T12:00:00Z"
        })

      assert json_response(conn, 422)
    end

    test "a malformed scheduled_at is a 400", %{conn: conn} do
      {nutritionist, _profile} = public_nutritionist()

      conn =
        post(conn, ~p"/api/v1/me/appointments", %{
          "professional_id" => nutritionist.id,
          "scheduled_at" => "not-a-date"
        })

      assert json_response(conn, 400)
    end

    test "a malformed professional_id is a 400", %{conn: conn} do
      conn =
        post(conn, ~p"/api/v1/me/appointments", %{
          "professional_id" => "abc",
          "scheduled_at" => "2099-01-01T12:00:00Z"
        })

      assert json_response(conn, 400)
    end

    test "a valid id for a professional with no profile is a 404", %{conn: conn} do
      conn =
        post(conn, ~p"/api/v1/me/appointments", %{
          "professional_id" => 9_999_999,
          "scheduled_at" => "2099-01-01T12:00:00Z"
        })

      assert json_response(conn, 404)
    end
  end

  describe "onboarding questionnaire" do
    test "404 when the user is neither this nutritionist's client nor on file", %{conn: conn} do
      {nutritionist, _profile} = public_nutritionist()

      assert conn
             |> get(~p"/api/v1/nutritionists/#{nutritionist.id}/onboarding")
             |> json_response(404)
    end

    test "a connected client with no file yet can read and answer; the first PUT starts the file",
         %{conn: conn, user: user} do
      {nutritionist, _profile} = public_nutritionist()

      Mehungry.Repo.insert!(%Mehungry.Professionals.TutorClientAssignment{
        professional_id: nutritionist.id,
        client_id: user.id
      })

      {:ok, _} =
        Mehungry.Onboarding.create_question(%{
          "scope" => "client_default",
          "prompt_en" => "Reason for visit",
          "question_type" => "value"
        })

      path = ~p"/api/v1/nutritionists/#{nutritionist.id}/onboarding"

      # Health data: still consent-gated.
      assert conn |> get(path) |> json_response(403)

      {:ok, _} =
        Professionals.grant_clinical_consent(user.id, Professionals.clinical_consent_version())

      assert %{"data" => %{"questions" => [question]}} = conn |> get(path) |> json_response(200)
      assert Professionals.get_client_record_by_user(nutritionist.id, user.id) == nil

      answers = %{to_string(question["id"]) => %{"value_text" => "Bloating"}}
      assert conn |> put(path, %{"answers" => answers}) |> json_response(200)

      record = Professionals.get_client_record_by_user(nutritionist.id, user.id)
      assert record

      assert [answer] =
               "professional_client" |> Mehungry.Onboarding.get_answers(record.id) |> Map.values()

      assert answer.value_text == "Bloating"
    end
  end

  describe "progress (GET /me/progress)" do
    test "403 consent_required without an active clinical-data consent", %{conn: conn} do
      body = conn |> get(~p"/api/v1/me/progress") |> json_response(403)
      assert %{"errors" => %{"detail" => "consent_required"}} = body
    end

    test "returns the metric list and an empty history once consent is granted", %{
      conn: conn,
      user: user
    } do
      {:ok, _} =
        Professionals.grant_clinical_consent(user.id, Professionals.clinical_consent_version())

      body = conn |> get(~p"/api/v1/me/progress") |> json_response(200)
      assert %{"data" => %{"metrics" => metrics, "history" => [], "context" => %{}}} = body
      assert Enum.any?(metrics, &(&1["key"] == "weight_kg"))
    end
  end

  describe "clinical-data consent (GDPR Art. 9)" do
    test "hub reports consent null until granted, then the record", %{conn: conn} do
      assert %{"data" => %{"consent" => nil}} =
               conn |> get(~p"/api/v1/me/nutritionist") |> json_response(200)

      granted =
        conn
        |> post(~p"/api/v1/me/nutritionist/consent", %{
          "version" => Professionals.clinical_consent_version()
        })
        |> json_response(200)

      assert %{"data" => %{"consent" => %{"granted" => true, "version" => v, "granted_at" => _}}} =
               granted

      assert v == Professionals.clinical_consent_version()

      assert %{"data" => %{"consent" => %{"granted" => true}}} =
               conn |> get(~p"/api/v1/me/nutritionist") |> json_response(200)
    end

    test "granting is idempotent (no duplicate active record)", %{conn: conn, user: user} do
      version = Professionals.clinical_consent_version()
      path = ~p"/api/v1/me/nutritionist/consent"

      assert conn |> post(path, %{"version" => version}) |> json_response(200)
      assert conn |> post(path, %{"version" => version}) |> json_response(200)
      assert Professionals.clinical_consent_granted?(user.id)
    end

    test "a stale version is a 422 consent_version_mismatch", %{conn: conn} do
      body =
        conn
        |> post(~p"/api/v1/me/nutritionist/consent", %{"version" => "1999-01"})
        |> json_response(422)

      assert %{"errors" => %{"detail" => "consent_version_mismatch"}} = body
    end

    test "withdrawing re-gates the clinical surface", %{conn: conn, user: user} do
      {:ok, _} =
        Professionals.grant_clinical_consent(user.id, Professionals.clinical_consent_version())

      assert conn |> get(~p"/api/v1/me/progress") |> json_response(200)

      assert conn |> delete(~p"/api/v1/me/nutritionist/consent") |> response(204)
      refute Professionals.clinical_consent_granted?(user.id)

      assert %{"errors" => %{"detail" => "consent_required"}} =
               conn |> get(~p"/api/v1/me/progress") |> json_response(403)
    end

    test "withdrawing with no active consent is an idempotent 204", %{conn: conn} do
      assert conn |> delete(~p"/api/v1/me/nutritionist/consent") |> response(204)
    end
  end
end
