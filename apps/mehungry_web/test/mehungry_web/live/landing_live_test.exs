defmodule MehungryWeb.LandingLiveTest do
  # Not async: these tests read (and one clears) the shared `ReferenceCache`
  # landing bundle.
  use MehungryWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Mehungry.FactMining.ConditionMinedFact
  alias Mehungry.Repo

  defp mine_fact(condition, pmid) do
    %ConditionMinedFact{}
    |> ConditionMinedFact.changeset(%{
      condition_id: condition.id,
      pmid: to_string(pmid),
      fact_id: "f-#{System.unique_integer([:positive])}",
      text: "A mined finding.",
      label: "verified",
      certainty: "high",
      scope_kind: "relational"
    })
    |> Repo.insert!()
  end

  describe "GET /welcome (nutritionist-led landing)" do
    test "renders the story, the three audiences and the practice", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/welcome")

      # Hero.
      assert html =~ "Every change on your plate"
      assert html =~ "begins with a reason."

      # Story (the pinned plate-ring sequence).
      assert html =~ ~s(id="story")
      assert html =~ "This is where M3Hungry comes in."

      # The three audiences, each with its own way in.
      assert html =~ ~s(id="for-you")
      assert html =~ "Made for the way you eat."
      assert html =~ "Nutritionists"
      assert html =~ "Clients"
      assert html =~ "Self-guided"

      # The practice slider, with the literature assistant.
      assert html =~ ~s(id="practice")
      assert html =~ ~s(id="literature")
      assert html =~ "The evidence, graded."
      assert html =~ "The conclusion, yours."
      assert html =~ "it stays defensibly yours"

      # Pricing, questions, closing.
      assert html =~ ~s(id="pricing")
      assert html =~ "Nutritionists work on Pro."
      assert html =~ ~s(id="faq")
      assert html =~ "unmistakably yours."
    end

    test "each audience card leads somewhere real", %{conn: conn} do
      {:ok, lv, _html} = live(conn, "/en/welcome")

      assert has_element?(lv, ~s(#for-you a[href="#practice"]))
      assert has_element?(lv, ~s(#for-you a[href="/en/nutritionists"]))
      assert has_element?(lv, ~s(#for-you a[href="/en/foods"]))
    end

    test "scroll motion is a hook over a complete static page", %{conn: conn} do
      {:ok, lv, html} = live(conn, "/welcome")

      assert has_element?(lv, ~s(#landing[phx-hook="LandingScroll"]))
      # The dead render carries no hidden-until-JS state.
      refute html =~ "lp-enhanced"
    end

    test "makes no claim the product does not keep", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/welcome")

      # The in-app full-text reader is a legacy shell; research is not "live".
      refute html =~ "Read the full text in-app"
      refute html =~ "updated as the evidence moves"
      # Pro-gated tools are never promised for free; payments are not switched on.
      refute html =~ "Join free"
      refute html =~ "Payouts"
      refute html =~ "billing"
      # Unverifiable badge and the removed consumer blocks.
      refute html =~ "Most popular"
      refute html =~ "Follow creators"
      # A client draft waits for the nutritionist's approval
      # (Professionals.PlanDrafts) — the page says so.
      assert html =~ "Nothing reaches your client until you approve it"
      # Research notes are a link from the client file, not shown on it.
      refute html =~ "Your notes appear on the file"
      # No unverifiable competitor pricing.
      refute html =~ "four-figure"
    end

    test "renders the real evidence-hierarchy ladder, without the filing bucket", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/welcome")

      # Rungs come straight from Mehungry.Literature.ResearchType.buckets/0.
      assert html =~ "Systematic reviews &amp; meta-analyses"
      assert html =~ "Randomized &amp; controlled trials"
      assert html =~ "Preclinical &amp; other"
      refute html =~ "Unclassified"
    end

    test "omits the research proof numbers on an empty research DB", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/welcome")

      refute html =~ "papers cited"
      refute html =~ "conditions covered"
    end

    test "counts mined facts for the research proof numbers", %{conn: conn} do
      {:ok, condition} = Mehungry.Health.create_condition(%{name: "Ulcerative Colitis"})
      mine_fact(condition, 55_001)
      mine_fact(condition, 55_002)
      # Two facts from the same paper count once.
      mine_fact(condition, 55_002)
      Mehungry.ReferenceCache.clear()

      {:ok, _lv, html} = live(conn, "/welcome")

      assert html =~ "papers cited"
      # One condition is too few to advertise; the count shows from ten up.
      refute html =~ "conditions covered"
      assert Mehungry.FactMining.count_publications_with_condition_facts() == 2
      assert Mehungry.FactMining.count_conditions_with_mined_facts() == 1
    end

    test "the nutrient figure is counted, never typed in", %{conn: conn} do
      Mehungry.ReferenceCache.clear()
      {:ok, _lv, html} = live(conn, "/welcome")

      case Mehungry.Food.count_tracked_nutrients() do
        0 ->
          # Nothing to count: the copy drops the number.
          assert html =~ "Full nutrition tracking"
          assert html =~ "Nutrients tracked from USDA data"

        count ->
          assert html =~ "#{count} nutrients tracked, from USDA data"
          assert html =~ "Nutrition tracking across #{count} nutrients"
      end
    end

    test "plan allowances are read from Subscriptions", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/welcome")

      trial = Mehungry.Subscriptions.free_trial_meal_plans()
      drafts = Mehungry.Subscriptions.monthly_limit("pro", "nutritionist_meal_plan")

      assert html =~ "#{trial} AI meal plans to try"
      assert html =~ "#{drafts} client meal-plan drafts / month"
      assert html =~ "#{drafts} client meal-plan drafts a month on Pro"

      # Plans run cheapest to dearest, so "Everything in …" always refers back.
      # Looked up inside the pricing section: "Start your practice" is also the
      # hero's button.
      [_, pricing] = String.split(html, ~s(id="pricing"), parts: 2)

      [free, plus, pro] =
        Enum.map(
          ["Create a free account", "Get M3Hungry Plus", "Start your practice"],
          fn label ->
            {pos, _} = :binary.match(pricing, label)
            pos
          end
        )

      assert free < plus and plus < pro
    end

    test "advertises the Pro free trial that checkout really grants", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/welcome")

      days = Mehungry.Subscriptions.nutritionist_trial_length_days()
      assert days > 0

      # Hero, the cost question and closing CTA share one sentence; the Pro card
      # carries the short form.
      assert html =~ "First #{days} days free, then €29.90 a month. Cancel anytime."
      assert html =~ "First #{days} days free · or €290 a year"
      refute html =~ "Pro is €29.90 a month."
    end

    test "shows the Android app on the clients card and in the footer, not as a CTA", %{
      conn: conn
    } do
      {:ok, _lv, html} = live(conn, "/welcome")

      assert html =~ "/images/google-play-badge-en.png"
      assert html =~ "utm_medium%3Dlanding"
      assert html =~ "utm_medium%3Dlanding_footer"
      assert html =~ "trademarks of Google LLC"
    end

    test "nav offers sign in, a menu and a language switch; footer logo is legible", %{conn: conn} do
      {:ok, lv, html} = live(conn, "/welcome")

      assert has_element?(lv, ~s(nav a[href="/login"]))
      assert has_element?(lv, ~s(details#landing-menu a[href="#pricing"]))
      assert html =~ "/users/language/el?return_to="
      assert html =~ "/users/language/en?return_to="
      # The footer wordmark overrides its dark default fill on the ink background.
      assert has_element?(lv, ~s(#footer-logo-wrap[style*="--logo-text-color"]))
    end

    test "says who owns the clients, and only promises a live profile when there is one", %{
      conn: conn
    } do
      {:ok, _lv, html} = live(conn, "/welcome")

      assert html =~ "Who owns my clients and their records?"
      # No public nutritionist in the test DB, so the link goes to the directory.
      assert html =~ "Browse nutritionist profiles"
      refute html =~ "See a live profile"
    end

    test "practice buttons carry the Pro intent; the Free card does not", %{conn: conn} do
      {:ok, lv, _html} = live(conn, "/welcome")

      assert has_element?(
               lv,
               ~s(section[aria-labelledby="hero-heading"] a[href="/register?plan=pro"])
             )

      assert has_element?(
               lv,
               ~s(section[aria-labelledby="cta-heading"] a[href="/register?plan=pro"])
             )

      # One name for one action: nav, hero, Pro card and closing all say the same.
      assert has_element?(lv, ~s(#pricing a[href="/register?plan=pro"]), "Start your practice")
      assert has_element?(lv, ~s(nav a[href="/register?plan=pro"]), "Start your practice")
      assert has_element?(lv, ~s(#pricing a[href="/register"]), "Create a free account")
    end

    test "the Greek page is translated, including the evidence ladder", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/el/welcome")

      assert html =~ "Συστηματικές ανασκοπήσεις"
      assert html =~ "Οι διατροφολόγοι δουλεύουν με το Pro."
      assert html =~ "Φτιαγμένο για τον τρόπο που τρώτε."
      assert html =~ "Εδώ μπαίνει το M3Hungry."
      refute html =~ "Made for the way you eat."
      refute html =~ "This is where M3Hungry comes in."
      refute html =~ "Systematic reviews"
      refute html =~ "Cohort studies"
      refute html =~ "Saturated Fat"
    end
  end
end
