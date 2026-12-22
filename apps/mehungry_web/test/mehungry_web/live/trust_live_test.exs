defmodule MehungryWeb.TrustLiveTest do
  use MehungryWeb.ConnCase, async: false

  describe "/about" do
    test "dead render names the operator, the disclaimer and the correction path", %{conn: conn} do
      html = conn |> get("/en/about") |> html_response(200)

      assert html =~ "About M3Hungry"
      assert html =~ "Nikolaos Galerakis"
      assert html =~ ~s(id="disclaimer")
      assert html =~ ~s(id="corrections")
      assert html =~ "mailto:nikolisgal@gmail.com?subject=Correction"
      assert html =~ ~s("@type":"AboutPage")
      assert html =~ ~s(<link rel="canonical" href="https://www.m3hungry.com/en/about">)
      assert html =~ ~s(<meta name="robots" content="index, follow")
    end

    test "Greek version is written in Greek", %{conn: conn} do
      html = conn |> get("/el/about") |> html_response(200)

      assert html =~ "Σχετικά με το M3Hungry"
      assert html =~ "Ιατρική αποποίηση ευθύνης"
      assert html =~ ~s(<html lang="el")
    end
  end

  describe "/methodology" do
    test "documents every data source in both languages", %{conn: conn} do
      html = conn |> get("/en/methodology") |> html_response(200)

      for anchor <- ~w(nutrition badges research recipes images) do
        assert html =~ ~s(id="#{anchor}")
      end

      assert html =~ "USDA FoodData Central"
      assert html =~ "1169/2011"
      assert html =~ "PubMed"

      el = conn |> get("/el/methodology") |> html_response(200)
      assert el =~ "Πώς λειτουργούν τα δεδομένα μας"
    end
  end

  test "both pages are in the sitemap", %{conn: conn} do
    xml = conn |> get("/sitemap.xml") |> response(200)
    assert xml =~ "https://www.m3hungry.com/en/about"
    assert xml =~ "https://www.m3hungry.com/el/methodology"
  end

  describe "/features" do
    test "dead render states the apps, payments and calendar facts as text", %{conn: conn} do
      html = conn |> get("/en/features") |> html_response(200)

      assert html =~ "What M3Hungry does"
      assert html =~ "Does M3Hungry have an iOS app and an Android app?"
      assert html =~ "apps.apple.com"
      assert html =~ "play.google.com"
      assert html =~ ".ics calendar invite"
      assert html =~ "How does a nutritionist follow client progress?"
      assert html =~ ~s(id="progress")
      assert html =~ "low-FODMAP"
      assert html =~ "recorded with its date"
      assert html =~ "push notifications"
      assert html =~ ~s("@type":"FAQPage")
      assert html =~ ~s("@type":"SoftwareApplication")
      assert html =~ ~s("featureList")
      assert html =~ ~s(<link rel="canonical" href="https://www.m3hungry.com/en/features">)
      assert html =~ ~s(href="/llms.txt")
      assert html =~ ~s(href="/en/for-nutritionists#pricing")
      assert html =~ ~s(<meta name="robots" content="index, follow")
    end

    test "Greek version is written in Greek", %{conn: conn} do
      html = conn |> get("/el/features") |> html_response(200)

      assert html =~ "Τι κάνει το M3Hungry"
      assert html =~ "Έχει το M3Hungry εφαρμογή για iOS και Android;"
      assert html =~ "Πώς παρακολουθεί ο διατροφολόγος την πρόοδο του πελάτη;"
      assert html =~ "Τιμές για διατροφολόγους"
      assert html =~ ~s(href="/el/for-nutritionists#pricing")
      assert html =~ "Οι ίδιες απαντήσεις σε απλό κείμενο, στα αγγλικά (llms.txt)"
    end

    test "a feature that is switched off is not claimed", %{conn: conn} do
      payments = Application.get_env(:mehungry, :consultation_payments_enabled)
      calendar = Application.get_env(:mehungry, :google_calendar_sync)

      on_exit(fn ->
        Application.put_env(:mehungry, :consultation_payments_enabled, payments)
        Application.put_env(:mehungry, :google_calendar_sync, calendar)
      end)

      Application.put_env(:mehungry, :consultation_payments_enabled, false)
      Application.put_env(:mehungry, :google_calendar_sync, :owner_only)
      off = conn |> get("/en/features") |> html_response(200)

      refute off =~ "Does M3Hungry handle online payments?"
      refute off =~ "two-way sync"
      refute off =~ "keeps its balance"

      Application.put_env(:mehungry, :consultation_payments_enabled, true)
      Application.put_env(:mehungry, :google_calendar_sync, true)
      on = conn |> get("/en/features") |> html_response(200)

      assert on =~ "Does M3Hungry handle online payments?"
      assert on =~ "Stripe Connect"
      assert on =~ "keeps its balance"
      assert on =~ "no payment recorded"
      assert on =~ "Does M3Hungry sync with Google Calendar and other calendars?"
    end

    # Regions confirmed by the owner 2026-12-20: database eu-west-1, machines lhr (fly.toml).
    test "the privacy fact says where data is kept" do
      en = Enum.find(MehungryWeb.ProductFacts.facts("en"), &(&1.id == "privacy"))
      el = Enum.find(MehungryWeb.ProductFacts.facts("el"), &(&1.id == "privacy"))

      assert en.answer =~
               "The database is in Ireland (EU) and the application servers are in London (UK)."

      assert el.answer =~ "Ιρλανδία (ΕΕ)"
      assert el.answer =~ "Λονδίνο (Ηνωμένο Βασίλειο)"
    end

    # D-9: optional two-step login for every account.
    test "the privacy fact and group state two-step login" do
      for {locale, text} <- [
            {"en", "two-step login with an authenticator app"},
            {"el", "σύνδεση δύο βημάτων με εφαρμογή επαλήθευσης"}
          ] do
        fact = Enum.find(MehungryWeb.ProductFacts.facts(locale), &(&1.id == "privacy"))
        assert fact.answer =~ text

        group =
          Enum.find(MehungryWeb.ProductFacts.practice_features(locale), &(&1.id == "privacy"))

        assert Enum.any?(group.points, &(&1 =~ text))
      end
    end
  end

  # D-1: documents attached to a client file.
  describe "the records fact (D-1)" do
    test "the records fact and group state documents on the client file" do
      for {locale, fact_text, group_text} <- [
            {"en", "attach documents to a client's file", "Documents in the client file"},
            {"el", "επισυνάψει έγγραφα στον φάκελο του πελάτη", "Έγγραφα στον φάκελο του πελάτη"}
          ] do
        fact = Enum.find(MehungryWeb.ProductFacts.facts(locale), &(&1.id == "records"))
        assert fact.answer =~ fact_text

        group =
          Enum.find(MehungryWeb.ProductFacts.practice_features(locale), &(&1.id == "records"))

        assert Enum.any?(group.points, &(&1 =~ group_text))
      end
    end
  end

  # D-2: structured lab values on the client file.
  describe "the records fact (D-2)" do
    test "the records fact and group state lab values on the client file" do
      for {locale, fact_text, group_text, csv_text} <- [
            {"en", "record lab values for common markers", "Lab values in the client file",
             "one client's lab values, as CSV files"},
            {"el", "καταγράφει εργαστηριακές τιμές για συνήθεις δείκτες",
             "Εργαστηριακές τιμές στον φάκελο του πελάτη",
             "τις εργαστηριακές τιμές ενός πελάτη, ως αρχεία CSV"}
          ] do
        fact = Enum.find(MehungryWeb.ProductFacts.facts(locale), &(&1.id == "records"))
        assert fact.answer =~ fact_text

        group =
          Enum.find(MehungryWeb.ProductFacts.practice_features(locale), &(&1.id == "records"))

        assert Enum.any?(group.points, &(&1 =~ group_text))
        assert Enum.any?(group.points, &(&1 =~ csv_text))
      end
    end
  end

  # D-1/D-2 follow-up: lab values and documents in the client's own copy.
  describe "the client's copy (D-1/D-2 follow-up)" do
    test "the privacy and records facts say the copy holds lab values and documents" do
      for {locale, privacy_text, records_text} <- [
            {"en", "including lab values and documents",
             "as links that work for 7 days, in the copy of the file a past client downloads"},
            {"el", "μαζί με τις εργαστηριακές τιμές και τα έγγραφα",
             "ως σύνδεσμοι που λειτουργούν για 7 ημέρες, στο αντίγραφο του φακέλου"}
          ] do
        privacy = Enum.find(MehungryWeb.ProductFacts.facts(locale), &(&1.id == "privacy"))
        assert privacy.answer =~ privacy_text

        privacy_group =
          Enum.find(MehungryWeb.ProductFacts.practice_features(locale), &(&1.id == "privacy"))

        assert Enum.any?(privacy_group.points, &(&1 =~ privacy_text))

        records = Enum.find(MehungryWeb.ProductFacts.facts(locale), &(&1.id == "records"))
        assert records.answer =~ records_text

        group =
          Enum.find(MehungryWeb.ProductFacts.practice_features(locale), &(&1.id == "records"))

        assert Enum.any?(group.points, &(&1 =~ records_text))
      end
    end
  end

  describe "ProductFacts.practice_features/1 (the list on /for-nutritionists)" do
    setup do
      payments = Application.get_env(:mehungry, :consultation_payments_enabled)
      on_exit(fn -> Application.put_env(:mehungry, :consultation_payments_enabled, payments) end)
      :ok
    end

    test "every group points at a stated fact; payments follow the switch" do
      for payments? <- [false, true], locale <- ["en", "el"] do
        Application.put_env(:mehungry, :consultation_payments_enabled, payments?)
        fact_ids = Enum.map(MehungryWeb.ProductFacts.facts(locale), & &1.id)
        groups = MehungryWeb.ProductFacts.practice_features(locale)

        for group <- groups do
          assert group.fact in fact_ids
          assert group.points != []
        end

        assert Enum.any?(groups, &(&1.id == "payments")) == payments?
      end
    end

    # Outside review C-1: the action works for every session, so it is stated
    # under appointments; only the refund sentence follows the payments switch.
    test "the no-show action is stated whether or not payments are on" do
      for payments? <- [false, true] do
        Application.put_env(:mehungry, :consultation_payments_enabled, payments?)

        for {locale, text} <- [{"en", "as a no-show"}, {"el", "ως μη εμφάνιση"}] do
          group =
            Enum.find(
              MehungryWeb.ProductFacts.practice_features(locale),
              &(&1.id == "appointments")
            )

          assert Enum.any?(group.points, &(&1 =~ text))
        end

        answers = Enum.map_join(MehungryWeb.ProductFacts.facts("en"), " ", & &1.answer)

        assert answers =~ "marked as a no-show is not refunded" == payments?
      end
    end

    test "no point says where data is hosted" do
      for payments? <- [false, true], locale <- ["en", "el"] do
        Application.put_env(:mehungry, :consultation_payments_enabled, payments?)

        for group <- MehungryWeb.ProductFacts.practice_features(locale), point <- group.points do
          refute point =~ ~r/London|Ireland|hosted|Λονδίν|Ιρλανδ|φιλοξεν/u
        end
      end
    end
  end

  test "the .ics invite is stated for the client, not for both sides", %{conn: conn} do
    html = conn |> get("/en/features") |> html_response(200)

    assert html =~ "sends the client an email with a standard .ics calendar invite"
    refute html =~ "sends both sides an email"
    refute html =~ "Both sides get a confirmation email"
  end

  test "GET /llms.txt serves the same facts as Markdown", %{conn: conn} do
    conn = get(conn, "/llms.txt")
    body = response(conn, 200)

    assert ["text/plain" <> _] = get_resp_header(conn, "content-type")
    assert body =~ "# M3Hungry"
    assert body =~ "### Does M3Hungry have an iOS app and an Android app?"
    assert body =~ "### How does a nutritionist follow client progress?"
    assert body =~ "https://www.m3hungry.com/en/features"
    assert body =~ "https://www.m3hungry.com/en/for-nutritionists#pricing"
    assert body =~ "https://www.m3hungry.com/en/eat-well#pricing"
  end
end
