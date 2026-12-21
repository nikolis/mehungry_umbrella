defmodule MehungryWeb.Api.V1.CancellationPolicyApiTest do
  @moduledoc """
  Outside review D-12 on the mobile API: the nutritionist's cancellation rule on
  the profile, the booking's own rule on the appointment, and a paid booking
  refused (409) when the app showed another rule.
  """
  # Not async: toggles the global :consultation_payments_enabled flag.
  use MehungryWeb.ConnCase, async: false

  alias Mehungry.AccountsFixtures
  alias Mehungry.Professionals
  alias Mehungry.Professionals.Appointment
  alias Mehungry.Repo

  import Ecto.Query, only: [from: 2]

  defmodule StripeStub do
    @moduledoc false
    def create_consultation_checkout(_opts),
      do: {:ok, %{url: "https://checkout.stripe.test/session", session_id: "cs_api_rule"}}
  end

  setup :register_and_log_in_api_user

  setup do
    prev_enabled = Application.get_env(:mehungry, :consultation_payments_enabled)
    prev_client = Application.get_env(:mehungry, :stripe_payment_client)
    Application.put_env(:mehungry, :consultation_payments_enabled, true)
    Application.put_env(:mehungry, :stripe_payment_client, StripeStub)

    on_exit(fn ->
      restore(:consultation_payments_enabled, prev_enabled)
      restore(:stripe_payment_client, prev_client)
    end)
  end

  defp restore(key, nil), do: Application.delete_env(:mehungry, key)
  defp restore(key, value), do: Application.put_env(:mehungry, key, value)

  # A payable nutritionist on `policy`, open 09:00–17:00 UTC, with a €50 session
  # and a free intro.
  defp nutritionist(policy) do
    user = AccountsFixtures.user_fixture()

    {:ok, profile} =
      Professionals.create_professional_profile(%{
        user_id: user.id,
        display_name: "Dr. Rule",
        specialization: "Clinical",
        bio: "Bio",
        city: "Athens",
        is_public: true,
        timezone: "Etc/UTC",
        cancellation_policy: policy
      })

    profile
    |> Ecto.Changeset.change(stripe_connect_account_id: "acct_api", stripe_charges_enabled: true)
    |> Repo.update!()

    {:ok, _} =
      Professionals.replace_availabilities(
        user.id,
        for(
          dow <- 0..6,
          do: %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[17:00:00]}
        )
      )

    {:ok, service} =
      Professionals.create_service(%{
        professional_id: user.id,
        kind: "session",
        name: "Consult",
        price_cents: 5000,
        currency: "eur",
        duration_minutes: 60
      })

    {:ok, intro} = Professionals.set_intro_offered(user.id, true)

    today = Date.utc_today()
    [slot | _] = Professionals.available_slots(user.id, Date.add(today, 2), Date.add(today, 9))

    %{user: user, profile: profile, service: service, intro: intro, slot: slot}
  end

  defp book(conn, n, service, extra \\ %{}) do
    params =
      Map.merge(
        %{
          "professional_id" => n.user.id,
          "scheduled_at" => NaiveDateTime.to_iso8601(n.slot) <> "Z",
          "service_id" => service.id,
          "success_url" => "https://app.test/ok",
          "cancel_url" => "https://app.test/no"
        },
        extra
      )

    post(conn, ~p"/api/v1/me/appointments", params)
  end

  defp appointments_of(n),
    do: Repo.all(from(a in Appointment, where: a.professional_id == ^n.user.id))

  test "the profile carries its cancellation rule", %{conn: conn} do
    n = nutritionist("strict")

    body = conn |> get(~p"/api/v1/nutritionists/#{n.profile.slug}") |> json_response(200)

    assert body["data"]["cancellation_policy"] == %{
             "key" => "strict",
             "full_refund_hours" => 48,
             "half_refund_hours" => 12
           }
  end

  test "a paid booking without the param under a strict rule is refused: 409, nothing booked",
       %{conn: conn} do
    n = nutritionist("strict")

    body = conn |> book(n, n.service) |> json_response(409)

    assert body["errors"]["code"] == "cancellation_policy_changed"
    assert body["errors"]["detail"] =~ "cancellation rule is different"
    assert appointments_of(n) == []
  end

  test "the same under the standard rule books (201)", %{conn: conn} do
    n = nutritionist("standard")

    assert %{"checkout_url" => _} =
             conn |> book(n, n.service) |> json_response(201) |> Map.get("data")
  end

  test "with the matching key under strict it books, and the appointment carries the rule",
       %{conn: conn, user: client} do
    n = nutritionist("strict")

    conn |> book(n, n.service, %{"cancellation_policy" => "strict"}) |> json_response(201)
    [appt] = appointments_of(n)
    assert appt.cancel_full_refund_hours == 48

    # The nutritionist changes the rule; the booking keeps its own.
    {:ok, _} =
      Professionals.update_professional_profile(n.profile, %{cancellation_policy: "flexible"})

    data =
      conn |> get(~p"/api/v1/me/appointments/#{appt.id}") |> json_response(200) |> Map.get("data")

    assert data["cancellation_policy"] == %{"full_refund_hours" => 48, "half_refund_hours" => 12}

    # Another client cannot read it.
    other = AccountsFixtures.user_fixture()
    other_conn = put_api_token(build_conn(), other)
    assert other_conn |> get(~p"/api/v1/me/appointments/#{appt.id}") |> json_response(404)
    assert client.id != other.id
  end

  test "a free booking under strict without the param books, with no rule on it",
       %{conn: conn} do
    n = nutritionist("strict")

    data = conn |> book(n, n.intro) |> json_response(201) |> Map.get("data")
    assert data["checkout_url"] == nil
    assert data["appointment"]["cancellation_policy"] == nil
    assert [%{cancel_full_refund_hours: 48}] = appointments_of(n)
  end
end
