defmodule MehungryWeb.NutritionistWaitlistLiveTest do
  @moduledoc """
  The nutritionist waitlist end to end: the empty directory shows the form,
  submitting it stores the request + emails a confirmation with a working
  one-click removal link, food pages link to it, and the admin list is gated.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import Mehungry.AccountsFixtures

  alias Mehungry.NutritionistWaitlist
  alias Mehungry.NutritionistWaitlist.Entry
  alias Mehungry.Repo

  @admin_email Application.compile_env(:mehungry, :admin_email)

  defp form_params(overrides \\ %{}) do
    Map.merge(
      %{
        "email" => "seeker@example.com",
        "city" => "Athens",
        "online_ok" => "false",
        "topics" => ["", "blood_sugar"],
        "note" => "",
        "consent" => "true"
      },
      overrides
    )
  end

  describe "directory waitlist form" do
    test "the empty directory offers the form instead of a dead end", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/nutritionists")

      assert html =~ ~s(id="find-help")
      assert html =~ "Looking for a nutritionist?"
      refute html =~ "No nutritionists found"
    end

    test "the empty directory says so, names no country and invites professionals", %{
      conn: conn
    } do
      {:ok, lv, html} = live(conn, "/en/nutritionists")

      assert html =~ "No profiles are public yet."
      refute html =~ "Browse qualified nutritionists"
      refute html =~ "Greece"
      # Nothing to filter yet.
      refute has_element?(lv, "#nutritionist-filter-form")
      assert has_element?(lv, ~s(#first-profiles a[href="/register?plan=pro"]))
      assert has_element?(lv, ~s(#first-profiles a[href="/en/for-nutritionists"]))
    end

    test "a search that matches nobody keeps the filter and the search heading", %{conn: conn} do
      {:ok, lv, html} = live(conn, "/en/nutritionists?city=Nowhere")

      assert html =~ "No nutritionist in Nowhere yet"
      assert has_element?(lv, "#nutritionist-filter-form")
      refute has_element?(lv, "#first-profiles")
    end

    test "submitting stores the request and emails a removal link", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/en/nutritionists?from=food")

      html =
        view
        |> form("#nutritionist-waitlist-form", entry: form_params())
        |> render_submit()

      assert html =~ "You&#39;re on the list"

      assert [%Entry{} = entry] = Repo.all(Entry)
      assert entry.topics == ["blood_sugar"]
      assert entry.source == "food_page"
      assert entry.locale == "en"

      assert_email_sent(fn email ->
        assert email.to == [{"", "seeker@example.com"}]
        assert email.text_body =~ "/nutritionist-waitlist/remove/#{entry.unsubscribe_token}"
      end)
    end

    test "Greek visitors get a Greek-locale entry", %{conn: conn} do
      {:ok, view, html} = live(conn, "/el/nutritionists")
      assert html =~ "Ψάχνετε διατροφολόγο;"
      assert html =~ "Σάκχαρο / διαβήτης"

      view |> form("#nutritionist-waitlist-form", entry: form_params()) |> render_submit()

      assert [%Entry{locale: "el", source: "directory"}] = Repo.all(Entry)
    end

    test "without consent nothing is stored", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/nutritionists")

      view
      |> form("#nutritionist-waitlist-form", entry: form_params(%{"consent" => "false"}))
      |> render_submit()

      assert Repo.all(Entry) == []
      assert_no_email_sent()
    end
  end

  describe "removal link" do
    test "deletes the entry once", %{conn: conn} do
      {:ok, entry} = NutritionistWaitlist.join(form_params())

      conn1 = get(conn, "/nutritionist-waitlist/remove/#{entry.unsubscribe_token}")
      assert redirected_to(conn1) == "/nutritionists"
      assert Phoenix.Flash.get(conn1.assigns.flash, :info) =~ "deleted"
      refute Repo.get(Entry, entry.id)

      conn2 = get(conn, "/nutritionist-waitlist/remove/#{entry.unsubscribe_token}")
      assert Phoenix.Flash.get(conn2.assigns.flash, :error) =~ "invalid"
    end
  end

  describe "admin list" do
    test "non-admin is redirected", %{conn: conn} do
      conn = log_in_user(conn, user_fixture())
      assert {:error, {:redirect, _}} = live(conn, "/professional/nutritionist-waitlist")
    end

    test "admin sees demand and can mark a request contacted", %{conn: conn} do
      {:ok, entry} = NutritionistWaitlist.join(form_params())
      conn = log_in_user(conn, user_fixture(%{email: @admin_email}))

      {:ok, view, html} = live(conn, "/professional/nutritionist-waitlist")
      assert html =~ "seeker@example.com"
      assert html =~ "Blood sugar / diabetes"

      view
      |> element("#entry-#{entry.id} button", "Mark contacted")
      |> render_click()

      assert Repo.get!(Entry, entry.id).status == "contacted"
    end

    test "each open request lists the nutritionists who fit it", %{conn: conn} do
      {:ok, entry} = NutritionistWaitlist.join(form_params())

      {:ok, _} =
        Mehungry.Professionals.create_professional_profile(%{
          user_id: user_fixture().id,
          specialization: "Dietitian",
          display_name: "Fitting Nutritionist",
          city: entry.city || "Athens",
          bio: "Clinical dietitian for diabetes.",
          specialties: entry.topics -- ["other"],
          consults_online: true,
          is_public: true,
          degree: "BSc Nutrition and Dietetics"
        })

      conn = log_in_user(conn, user_fixture(%{email: @admin_email}))
      {:ok, view, _html} = live(conn, "/professional/nutritionist-waitlist")

      assert view |> element("#entry-#{entry.id}-matches") |> render() =~ "Fitting Nutritionist"
    end
  end
end
