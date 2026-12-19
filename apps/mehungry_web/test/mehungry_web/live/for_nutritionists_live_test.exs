defmodule MehungryWeb.ForNutritionistsLiveTest do
  # Not async: these tests read (and one clears) the shared `ReferenceCache`
  # for-nutritionists bundle.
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

  describe "GET /:locale/for-nutritionists" do
    test "renders the hero, the practice, pricing, questions and closing", %{conn: conn} do
      {:ok, lv, html} = live(conn, "/en/for-nutritionists")

      assert has_element?(lv, ~s(footer a[href="/en/for-nutritionists#pricing"]), "Pricing")
      assert html =~ "Grow your practice."
      assert html =~ "Keep it yours."
      assert html =~ ~s(id="practice")
      assert html =~ ~s(id="literature")
      assert html =~ "The evidence, graded."
      assert html =~ "it stays defensibly yours"
      assert html =~ ~s(id="pricing")
      assert html =~ "Nutritionists work on Pro."
      assert html =~ ~s(id="faq")
      assert html =~ "unmistakably yours."
      # The self-guided Plus plan is not sold here.
      refute html =~ "Get M3Hungry Plus"
    end

    test "says what it is, how client data is handled and who runs it", %{conn: conn} do
      {:ok, lv, html} = live(conn, "/en/for-nutritionists")

      assert page_title(lv) =~ "Practice Software for Dietitians"
      assert html =~ "Practice software for dietitians and nutritionists"
      assert has_element?(lv, "#client-data", "Your client files are yours")
      assert has_element?(lv, "#client-data", "Anthropic")
      assert has_element?(lv, ~s(#client-data a[href="/privacy_policy"]))
      assert has_element?(lv, "#client-data", "Who runs M3Hungry")
      # No personal mailbox on the ad destination's own sections.
      refute has_element?(lv, "#client-data", "gmail.com")
    end

    test "shows real screens of the workspace, labelled as fictional clients", %{conn: conn} do
      {:ok, lv, _html} = live(conn, "/en/for-nutritionists")

      assert has_element?(lv, ~s(#screens img[src*="/images/landing/pro-client-file"][alt]))
      assert has_element?(lv, ~s(#screens img[src*="/images/landing/pro-appointments"][alt]))
      assert has_element?(lv, "#screens", "The clients shown are fictional.")
    end

    test "the AI draft is described as a filter, not an allergen check", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/en/for-nutritionists")

      assert html =~ "not an allergen check"
      refute html =~ "and the foods they avoid"
    end

    test "plan allowances are read from Subscriptions", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/en/for-nutritionists")
      drafts = Mehungry.Subscriptions.monthly_limit("pro", "nutritionist_meal_plan")

      assert html =~ "#{drafts} client meal-plan drafts / month"
      assert html =~ "#{drafts} client meal-plan drafts a month on Pro"
    end

    test "practice buttons carry the Pro intent; the clients' Free card does not", %{conn: conn} do
      {:ok, lv, _html} = live(conn, "/en/for-nutritionists")

      for scope <- [
            ~s(section[aria-labelledby="hero-heading"]),
            ~s(section[aria-labelledby="cta-heading"]),
            "#pricing",
            "nav"
          ] do
        assert has_element?(lv, ~s(#{scope} a[href="/register?plan=pro"]), "Start your practice")
      end

      assert has_element?(lv, ~s(#pricing a[href="/register"]), "Create a free account")
    end

    test "the Greek page is translated, including the evidence ladder", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/el/for-nutritionists")

      assert html =~ "Συστηματικές ανασκοπήσεις"
      assert html =~ "Οι διατροφολόγοι δουλεύουν με το Pro."
      refute html =~ "Systematic reviews"
      refute html =~ "Grow your practice."
    end

    test "makes no claim the product does not keep", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/en/for-nutritionists")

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
      {:ok, _lv, html} = live(conn, "/en/for-nutritionists")

      # Rungs come straight from Mehungry.Literature.ResearchType.buckets/0.
      assert html =~ "Systematic reviews &amp; meta-analyses"
      assert html =~ "Randomized &amp; controlled trials"
      assert html =~ "Preclinical &amp; other"
      refute html =~ "Unclassified"
    end

    test "omits the research proof numbers on an empty research DB", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/en/for-nutritionists")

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

      {:ok, _lv, html} = live(conn, "/en/for-nutritionists")

      assert html =~ "papers cited"
      # One condition is too few to advertise; the count shows from ten up.
      refute html =~ "conditions covered"
      assert Mehungry.FactMining.count_publications_with_condition_facts() == 2
      assert Mehungry.FactMining.count_conditions_with_mined_facts() == 1
    end

    test "the Greek page writes prices the Greek way", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/el/for-nutritionists")

      assert html =~ "29,90\u00A0€ τον μήνα"
      refute html =~ "€29.90"
    end

    # The hero's second grid track holds the pricing sentence. An `auto` track
    # grows to that sentence's full length and squeezes the intro paragraph
    # into a ~136 px column on desktop (worse in Greek, where it is longer).
    test "the hero's side column is bounded, not sized by its content", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/el/for-nutritionists")

      assert html =~ "lg:grid-cols-[minmax(0,1fr)_minmax(0,26rem)]"
      refute html =~ "lg:grid-cols-[1fr_auto]"
    end

    test "advertises the Pro free trial that checkout really grants", %{conn: conn} do
      {:ok, _lv, html} = live(conn, "/en/for-nutritionists")

      days = Mehungry.Subscriptions.nutritionist_trial_length_days()
      assert days > 0

      # Hero, the cost question and closing CTA share one sentence; the Pro card
      # carries the short form.
      assert html =~
               "First #{days} days free, then €29.90 a month. Card required to start; cancel before then and you pay nothing."

      assert html =~ "Prices are in euros (EUR)"
      assert html =~ "First #{days} days free · or €290 a year"
      refute html =~ "Pro is €29.90 a month."
    end

    test "says who owns the clients, and only promises a live profile when there is one", %{
      conn: conn
    } do
      {:ok, _lv, html} = live(conn, "/en/for-nutritionists")

      assert html =~ "Who owns my clients and their records?"
      # No public nutritionist in the test DB, so there is no profile link.
      refute html =~ "Browse nutritionist profiles"
      refute html =~ "See a live profile"
    end

    test "sells the public page, not client discovery, while the directory is empty", %{
      conn: conn
    } do
      {:ok, lv, html} = live(conn, "/en/for-nutritionists")

      assert html =~ "Your own public page."
      assert html =~ "A public profile page of your own"
      refute html =~ "Clients find you"
      refute html =~ "clients find"
      # No link of the page's own to the (empty) directory: not in the nav, not
      # under the slide. The shared footer keeps its link.
      refute has_element?(lv, ~s(nav[aria-label="Main navigation"] a[href="/en/nutritionists"]))
      refute has_element?(lv, ~s(#practice a[href="/en/nutritionists"]))
    end
  end
end
