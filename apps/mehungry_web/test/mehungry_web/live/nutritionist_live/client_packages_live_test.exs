defmodule MehungryWeb.NutritionistLive.ClientPackagesLiveTest do
  @moduledoc """
  Outside review C-4: a package's balance — in the session dialog (count a
  session against it, take it off), on the client file (list, add, remove), in
  the unpaid list (covered sessions leave it) and on the client's own page.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{Appointment, ClientPackage, PracticePayments}

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        display_name: "Dr. Package",
        specialization: "Dietitian",
        timezone: "Etc/UTC"
      })

    client = Mehungry.AccountsFixtures.user_fixture()
    assign(pro, client)

    %{
      conn: conn,
      pro_conn: log_in_user(conn, pro),
      pro: pro,
      client: client,
      package: package_service(pro),
      single: service(pro, %{name: "Follow-up", price_cents: 5000})
    }
  end

  defp assign(pro, client) do
    Repo.insert!(%Professionals.TutorClientAssignment{
      professional_id: pro.id,
      client_id: client.id
    })
  end

  defp service(pro, attrs) do
    {:ok, service} =
      Professionals.create_service(
        Map.merge(%{professional_id: pro.id, duration_minutes: 45}, attrs)
      )

    service
  end

  defp package_service(pro),
    do:
      service(pro, %{
        kind: "package",
        name: "Three sessions",
        price_cents: 12_000,
        session_count: 3
      })

  defp session(ctx, days, attrs \\ %{}) do
    at = NaiveDateTime.add(NaiveDateTime.utc_now(:second), days * 86_400)

    {:ok, appt} =
      Professionals.create_appointment(
        Map.merge(
          %{
            professional_id: ctx.pro.id,
            client_id: ctx.client.id,
            scheduled_at: at,
            ends_at: NaiveDateTime.add(at, 2700),
            title: "Follow-up",
            status: "accepted",
            professional_service_id: ctx.single.id
          },
          attrs
        )
      )

    appt
  end

  # The client buys the package: a past session on the package service, paid.
  defp buy(ctx) do
    purchase = session(ctx, -10, %{professional_service_id: ctx.package.id})

    {:ok, purchase} =
      PracticePayments.record(ctx.pro.id, purchase.id, %{"amount" => "120", "method" => "cash"})

    purchase
  end

  defp open_dialog(conn, appt) do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")
    render_click(view, "edit_appointment", %{"id" => to_string(appt.id)})
    view
  end

  describe "the session dialog" do
    test "recording the payment of a package session opens the package", ctx do
      appt = session(ctx, -3, %{professional_service_id: ctx.package.id})
      view = open_dialog(ctx.pro_conn, appt)
      refute has_element?(view, "#session-package")

      view
      |> form("#practice-payment-form", %{"amount" => "120", "method" => "cash"})
      |> render_submit()

      assert has_element?(
               view,
               "#session-package",
               "Package: Three sessions · 2 of 3 sessions left"
             )

      assert has_element?(view, "#practice-payment", "Paid €120.00 · cash")
      refute has_element?(view, "#practice-payment-package-hint")
    end

    test "a later session is counted against the package and can be taken off", ctx do
      buy(ctx)
      appt = session(ctx, -2)
      view = open_dialog(ctx.pro_conn, appt)

      assert has_element?(view, "#session-package-draw", "Count against the package (2 left)")
      assert has_element?(view, "#practice-payment-form")

      html = view |> element("#session-package-draw") |> render_click()
      assert html =~ "Counted against the package."

      assert has_element?(
               view,
               "#session-package",
               "Counted against the package: Three sessions · 1 of 3 left"
             )

      # No payment is taken on a covered session.
      refute has_element?(view, "#practice-payment")
      assert Repo.get!(Appointment, appt.id).client_package_id

      html =
        render_click(view, "record_practice_payment", %{
          "id" => to_string(appt.id),
          "amount" => "50",
          "method" => "cash"
        })

      assert html =~ "This session is counted against a package."
      refute Repo.get!(Appointment, appt.id).practice_paid_at

      html = view |> element("#session-package-remove") |> render_click()
      assert html =~ "Removed from the package."
      assert has_element?(view, "#session-package-draw", "(2 left)")
      refute Repo.get!(Appointment, appt.id).client_package_id
    end

    test "a session already paid says to mark it unpaid first; none left says so", ctx do
      buy(ctx)
      paid = session(ctx, -2)

      {:ok, _} =
        PracticePayments.record(ctx.pro.id, paid.id, %{"amount" => "50", "method" => "cash"})

      view = open_dialog(ctx.pro_conn, paid)
      refute has_element?(view, "#session-package")
      assert has_element?(view, "#practice-payment-package-hint", "mark it unpaid first")

      html = render_click(view, "draw_from_package", %{"id" => to_string(paid.id)})
      assert html =~ "This session already has a payment."

      {:ok, _} = Professionals.draw_from_package(ctx.pro.id, session(ctx, -3).id)
      {:ok, _} = Professionals.draw_from_package(ctx.pro.id, session(ctx, -4).id)

      last = session(ctx, -5)
      view = open_dialog(ctx.pro_conn, last)
      refute has_element?(view, "#session-package")
      html = render_click(view, "draw_from_package", %{"id" => to_string(last.id)})
      assert html =~ "No sessions left in the package."
    end

    test "the session that paid for a package can't be deleted while others are counted", ctx do
      purchase = buy(ctx)
      appt = session(ctx, -2)
      {:ok, _} = Professionals.draw_from_package(ctx.pro.id, appt.id)

      view = open_dialog(ctx.pro_conn, purchase)
      html = render_click(view, "delete_appointment", %{"id" => to_string(purchase.id)})

      assert html =~ "This session paid for a package with sessions counted against it."
      assert Repo.get(Appointment, purchase.id)
      assert Repo.aggregate(ClientPackage, :count) == 1
    end

    test "another nutritionist's session can't be counted or taken off", ctx do
      buy(ctx)
      appt = session(ctx, -2)

      other = Mehungry.AccountsFixtures.user_fixture()
      {:ok, _} = Subscriptions.grant_nutritionist(other.id)

      {:ok, _} =
        Professionals.create_professional_profile(%{
          user_id: other.id,
          specialization: "Dietitian"
        })

      {:ok, view, _html} = live(log_in_user(ctx.conn, other), "/nutritionist/appointments")

      html = render_click(view, "draw_from_package", %{"id" => to_string(appt.id)})
      assert html =~ "Appointment not found."
      refute Repo.get!(Appointment, appt.id).client_package_id

      {:ok, _} = Professionals.draw_from_package(ctx.pro.id, appt.id)
      html = render_click(view, "remove_from_package", %{"id" => to_string(appt.id)})
      assert html =~ "Appointment not found."
      assert Repo.get!(Appointment, appt.id).client_package_id
    end
  end

  describe "the client file" do
    test "lists the balance, marks counted sessions, adds and removes a package", ctx do
      buy(ctx)
      appt = session(ctx, -2)
      {:ok, _} = Professionals.draw_from_package(ctx.pro.id, appt.id)

      {:ok, view, _html} = live(ctx.pro_conn, "/nutritionist/clients/#{ctx.client.id}")

      assert has_element?(view, "#client-packages", "Three sessions · 3 sessions")
      assert has_element?(view, "#client-packages", "2 used · 0 booked · 1 left")
      assert has_element?(view, "[data-from-package]", "From package")

      html =
        view
        |> form("#add-package-form", %{
          "professional_service_id" => ctx.package.id,
          "sessions_total" => "5"
        })
        |> render_submit()

      assert html =~ "Package added."
      assert has_element?(view, "#client-packages", "Three sessions · 5 sessions")
      assert has_element?(view, "#client-packages", "0 used · 0 booked · 5 left")

      [first | _] = Professionals.client_package_balances(ctx.pro.id, ctx.client.id)
      html = render_click(view, "remove_package", %{"id" => to_string(first.id)})

      assert html =~ "Package removed."
      refute has_element?(view, "#client-packages", "2 used")
      refute has_element?(view, "[data-from-package]")
    end

    test "a foreign service or package id changes nothing", ctx do
      other = Mehungry.AccountsFixtures.user_fixture()
      other_client = Mehungry.AccountsFixtures.user_fixture()
      assign(other, other_client)
      foreign_service = package_service(other)

      {:ok, foreign_package} =
        Professionals.add_client_package(other.id, other_client.id, %{
          "professional_service_id" => foreign_service.id
        })

      {:ok, view, _html} = live(ctx.pro_conn, "/nutritionist/clients/#{ctx.client.id}")

      html =
        render_click(view, "add_package", %{
          "professional_service_id" => to_string(foreign_service.id)
        })

      assert html =~ "Package not found."

      html = render_click(view, "remove_package", %{"id" => to_string(foreign_package.id)})
      assert html =~ "Package not found."

      assert [%ClientPackage{id: id}] = Repo.all(ClientPackage)
      assert id == foreign_package.id
    end

    test "with no package on the price list it points to the Payments page", ctx do
      {:ok, _} = Professionals.delete_service(ctx.package)
      {:ok, view, _html} = live(ctx.pro_conn, "/nutritionist/clients/#{ctx.client.id}")

      assert has_element?(view, "#client-packages a[href='/nutritionist/payments']")
      refute has_element?(view, "#add-package-form")
    end
  end

  test "a covered session is not in the unpaid list", ctx do
    buy(ctx)
    covered = session(ctx, -2)
    unpaid = session(ctx, -3)
    {:ok, _} = Professionals.draw_from_package(ctx.pro.id, covered.id)

    {:ok, view, _html} = live(ctx.pro_conn, "/nutritionist/analytics")

    assert has_element?(view, "#unpaid-#{unpaid.id}")
    refute has_element?(view, "#unpaid-#{covered.id}")

    html =
      render_click(view, "record_payment", %{
        "id" => to_string(covered.id),
        "amount" => "50",
        "method" => "cash"
      })

    assert html =~ "This session is counted against a package."
  end

  describe "the client's own page" do
    test "shows the balance and marks the sessions from the package", ctx do
      purchase = buy(ctx)
      appt = session(ctx, 3)
      {:ok, _} = Professionals.draw_from_package(ctx.pro.id, appt.id)

      # Someone else's package with the same nutritionist stays theirs.
      stranger = Mehungry.AccountsFixtures.user_fixture()
      assign(ctx.pro, stranger)

      {:ok, _} =
        Professionals.add_client_package(ctx.pro.id, stranger.id, %{
          "professional_service_id" => ctx.package.id,
          "sessions_total" => "9"
        })

      {:ok, view, _html} = live(log_in_user(ctx.conn, ctx.client), "/en/my-nutritionist")
      section = view |> element("#my-packages") |> render()

      assert section =~ "Your packages"
      assert section =~ "Dr. Package"
      assert section =~ "Three sessions: 1 of 3 sessions left"
      assert section =~ "1 used · 1 booked"
      refute section =~ "of 9"

      assert has_element?(view, "#my-appt-#{appt.id} [data-from-package]", "From your package")
      # The session that paid for it shows its own payment instead.
      refute has_element?(view, "#my-appt-#{purchase.id} [data-from-package]")
    end

    test "in Greek; and no section without a package", ctx do
      {:ok, view, _html} = live(log_in_user(ctx.conn, ctx.client), "/el/my-nutritionist")
      refute has_element?(view, "#my-packages")

      buy(ctx)
      {:ok, view, _html} = live(log_in_user(ctx.conn, ctx.client), "/el/my-nutritionist")
      section = view |> element("#my-packages") |> render()

      assert section =~ "Τα πακέτα σας"
      assert section =~ "Three sessions: απομένουν 2 από 3 συνεδρίες"
    end
  end
end
