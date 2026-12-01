defmodule MehungryWeb.Plugs.CaptureAcquisitionTest do
  use MehungryWeb.ConnCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.Accounts.Acquisition
  alias MehungryWeb.Plugs.CaptureAcquisition

  defp capture(path, headers \\ []) do
    conn =
      Enum.reduce(headers, build_conn(:get, path), fn {k, v}, c -> put_req_header(c, k, v) end)

    conn
    |> init_test_session(%{})
    |> CaptureAcquisition.call([])
  end

  describe "call/2" do
    test "stores UTM labels, landing path and external referrer host" do
      conn =
        capture("/en/welcome?utm_source=google&utm_medium=cpc&utm_campaign=uk_test&x=1", [
          {"referer", "https://www.google.com/search?q=dietitian+software"}
        ])

      data = CaptureAcquisition.get(conn)
      assert data["utm_source"] == "google"
      assert data["utm_medium"] == "cpc"
      assert data["utm_campaign"] == "uk_test"
      assert data["landing_path"] == "/en/welcome"
      assert data["referrer_host"] == "www.google.com"
      assert data["first_seen_at"]
      refute Map.has_key?(data, "x")
    end

    test "untagged visits store nothing" do
      conn = capture("/en/welcome", [{"referer", "https://www.google.com/"}])
      assert CaptureAcquisition.get(conn) == nil
    end

    test "a bare gclid is attributed to Google Ads" do
      data = capture("/en/welcome?gclid=abc123") |> CaptureAcquisition.get()
      assert data["gclid"] == "abc123"
      assert data["utm_source"] == "google"
      assert data["utm_medium"] == "cpc"
    end

    test "first touch wins" do
      conn =
        build_conn(:get, "/?utm_source=second")
        |> init_test_session(%{"acquisition" => %{"utm_source" => "first"}})
        |> CaptureAcquisition.call([])

      assert CaptureAcquisition.get(conn)["utm_source"] == "first"
    end

    test "long values are capped" do
      data = capture("/?utm_campaign=" <> String.duplicate("a", 500)) |> CaptureAcquisition.get()
      assert String.length(data["utm_campaign"]) == 150
    end
  end

  describe "sign-up through the browser" do
    @tag :capture_log
    test "email registration records the campaign that brought the visitor in", %{conn: conn} do
      email = unique_user_email()

      conn
      |> get("/register?utm_source=google&utm_medium=cpc&utm_campaign=uk_test&gclid=g1")
      |> recycle()
      |> post(Routes.user_registration_path(conn, :create), %{
        "user" => valid_user_attributes(email: email)
      })

      user = Mehungry.Accounts.get_user_by_email(email)
      acq = Acquisition.get_for_user(user.id)

      assert acq.signup_method == "email"
      assert acq.utm_campaign == "uk_test"
      assert acq.landing_path == "/register"
      # No cookie consent was given → the ad click id is not kept.
      assert acq.gclid == nil

      assert [%{source: "google", campaign: "uk_test", signups: 1}] =
               Acquisition.signups_by_source(30)
               |> Enum.filter(&(&1.campaign == "uk_test"))
    end

    @tag :capture_log
    test "an untagged registration is still counted (direct / organic)", %{conn: conn} do
      email = unique_user_email()

      post(conn, Routes.user_registration_path(conn, :create), %{
        "user" => valid_user_attributes(email: email)
      })

      user = Mehungry.Accounts.get_user_by_email(email)
      acq = Acquisition.get_for_user(user.id)
      assert acq.signup_method == "email"
      assert acq.utm_source == nil
    end
  end

  describe "Acquisition.record_signup/4" do
    test "keeps click ids only with consent and is written once per user" do
      user = user_fixture()
      data = %{"utm_source" => "google", "gclid" => "g1", "fbclid" => "f1"}

      assert {:ok, acq} = Acquisition.record_signup(user, :google, data, consent: true)
      assert acq.gclid == "g1"
      assert acq.fbclid == "f1"
      assert acq.signup_method == "google"

      # A second write is a no-op (first touch is kept).
      Acquisition.record_signup(user, :email, %{"utm_source" => "other"})
      assert Acquisition.get_for_user(user.id).utm_source == "google"
    end

    test "drops click ids without consent" do
      user = user_fixture()

      {:ok, _} =
        Acquisition.record_signup(user, "email", %{"utm_source" => "google", "gclid" => "g1"})

      acq = Acquisition.get_for_user(user.id)
      assert acq.utm_source == "google"
      assert acq.gclid == nil
    end
  end
end
