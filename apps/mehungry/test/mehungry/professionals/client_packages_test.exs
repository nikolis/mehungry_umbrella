defmodule Mehungry.Professionals.ClientPackagesTest do
  @moduledoc "Outside review C-4: package balances — sessions used, booked and left."
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures

  alias Mehungry.Professionals
  alias Mehungry.Professionals.{Appointment, ClientPackage, ClientPackages, PracticePayments}
  alias Mehungry.Repo

  setup do
    pro = user_fixture()
    client = user_fixture()
    assign(pro, client)

    %{pro: pro, client: client, package: package_service(pro), single: single_service(pro)}
  end

  defp assign(pro, client) do
    Repo.insert!(%Professionals.TutorClientAssignment{
      professional_id: pro.id,
      client_id: client.id
    })
  end

  defp package_service(pro, count \\ 3) do
    {:ok, service} =
      Professionals.create_service(%{
        professional_id: pro.id,
        kind: "package",
        name: "Three sessions",
        duration_minutes: 45,
        price_cents: 12_000,
        session_count: count
      })

    service
  end

  defp single_service(pro) do
    {:ok, service} =
      Professionals.create_service(%{
        professional_id: pro.id,
        name: "Follow-up",
        duration_minutes: 45,
        price_cents: 5000
      })

    service
  end

  # A confirmed session `days` from now (negative = in the past).
  defp session(ctx, days, attrs \\ %{}) do
    at =
      NaiveDateTime.utc_now(:second)
      |> NaiveDateTime.add(86_400 * days)
      |> NaiveDateTime.add(next_offset() * 3600)

    {:ok, appt} =
      Professionals.create_appointment(
        Map.merge(
          %{
            professional_id: ctx.pro.id,
            client_id: ctx.client.id,
            scheduled_at: at,
            ends_at: NaiveDateTime.add(at, 2700),
            title: "Session",
            status: "accepted",
            professional_service_id: ctx.single.id
          },
          attrs
        )
      )

    appt
  end

  # Each session an hour apart, so two on the same day never share a slot.
  defp next_offset do
    n = Process.get(:session_offset, 0)
    Process.put(:session_offset, n + 1)
    -rem(n, 12)
  end

  defp pay(ctx, appt, attrs \\ %{"amount" => "120", "method" => "cash"}),
    do: PracticePayments.record(ctx.pro.id, appt.id, attrs)

  # The client buys the package: a past session on the package service, paid.
  defp buy(ctx) do
    purchase = session(ctx, -10, %{professional_service_id: ctx.package.id})
    {:ok, purchase} = pay(ctx, purchase)
    purchase
  end

  defp balance(ctx) do
    case ClientPackages.balances(ctx.pro.id, ctx.client.id) do
      [b] -> b
      other -> other
    end
  end

  defp online_payment(ctx, appt, status) do
    {:ok, payment} =
      Professionals.create_appointment_payment(%{
        appointment_id: appt.id,
        professional_id: ctx.pro.id,
        client_id: ctx.client.id,
        amount_cents: 12_000,
        platform_fee_cents: 650,
        currency: "eur",
        status: status
      })

    payment
  end

  describe "opening a package" do
    test "a payment recorded on a package session opens it; that session is the first", ctx do
      purchase = buy(ctx)

      assert %{name: "Three sessions", total: 3, used: 1, booked: 0, left: 2, by_hand?: false} =
               b = balance(ctx)

      assert purchase.client_package_id == b.id
      assert b.purchase_appointment_id == purchase.id
    end

    test "not for no charge, a zero amount, a non-package service or an outside client", ctx do
      free = session(ctx, -3, %{professional_service_id: ctx.package.id})
      {:ok, _} = pay(ctx, free, %{"method" => "free"})

      zero = session(ctx, -4, %{professional_service_id: ctx.package.id})
      {:ok, _} = pay(ctx, zero, %{"amount" => "0", "method" => "cash"})

      plain = session(ctx, -5)
      {:ok, _} = pay(ctx, plain, %{"amount" => "50", "method" => "cash"})

      outside =
        session(ctx, -6, %{
          client_id: nil,
          external_client_name: "Walk-in",
          professional_service_id: ctx.package.id
        })

      {:ok, _} = pay(ctx, outside)

      assert Repo.aggregate(ClientPackage, :count) == 0
    end

    test "not for a package service of another nutritionist", ctx do
      foreign = package_service(user_fixture())
      appt = session(ctx, -3, %{professional_service_id: foreign.id})
      {:ok, _} = pay(ctx, appt)

      assert Repo.aggregate(ClientPackage, :count) == 0
    end

    test "a second payment on the same package opens no second one while sessions remain",
         ctx do
      buy(ctx)
      again = session(ctx, -2, %{professional_service_id: ctx.package.id})
      {:ok, again} = pay(ctx, again, %{"amount" => "60", "method" => "cash"})

      assert Repo.aggregate(ClientPackage, :count) == 1
      assert again.client_package_id == nil
      assert %{used: 1, left: 2} = balance(ctx)
    end

    test "a captured card payment opens it once and the capture result is unchanged", ctx do
      appt = session(ctx, 2, %{professional_service_id: ctx.package.id})
      payment = online_payment(ctx, appt, "authorized")

      assert {:ok, %{status: "paid"} = paid} = Professionals.mark_payment_paid(payment, "ch_1")
      assert {:ok, %{status: "paid"}} = Professionals.mark_payment_paid(paid, "ch_1")

      assert Repo.aggregate(ClientPackage, :count) == 1
      assert %{total: 3, used: 0, booked: 1, left: 2} = balance(ctx)
      assert Repo.get!(Appointment, appt.id).client_package_id == balance(ctx).id
    end

    test "a captured payment for a single session opens nothing", ctx do
      appt = session(ctx, 2)
      payment = online_payment(ctx, appt, "authorized")

      assert {:ok, _} = Professionals.mark_payment_paid(payment, "ch_1")
      assert Repo.aggregate(ClientPackage, :count) == 0
    end

    test "the snapshot stays when the service changes afterwards", ctx do
      buy(ctx)
      {:ok, _} = Professionals.update_service(ctx.package, %{session_count: 10, name: "Ten"})

      assert %{name: "Three sessions", total: 3} = balance(ctx)
    end
  end

  describe "counting sessions" do
    test "used, booked and left; a cancelled session comes back, a no-show stays used", ctx do
      buy(ctx)
      past = session(ctx, -2)
      future = session(ctx, 3)

      assert {:ok, drawn} = ClientPackages.draw(ctx.pro.id, past.id)
      assert drawn.client_package_id == balance(ctx).id
      assert {:ok, _} = ClientPackages.draw(ctx.pro.id, future.id)
      assert %{used: 2, booked: 1, left: 0} = balance(ctx)

      future |> Ecto.Changeset.change(status: "cancelled") |> Repo.update!()
      assert %{used: 2, booked: 0, left: 1} = balance(ctx)

      Repo.get!(Appointment, past.id)
      |> Ecto.Changeset.change(status: "no_show")
      |> Repo.update!()

      assert %{used: 2, booked: 0, left: 1} = balance(ctx)
    end

    test "refused for a paid session, a requested one, and when already counted", ctx do
      buy(ctx)

      paid = session(ctx, -2)
      {:ok, _} = pay(ctx, paid, %{"amount" => "50", "method" => "cash"})
      assert {:error, :already_paid} = ClientPackages.draw(ctx.pro.id, paid.id)

      online = session(ctx, -3)
      online_payment(ctx, online, "paid")
      assert {:error, :paid_online} = ClientPackages.draw(ctx.pro.id, online.id)

      requested = session(ctx, 4, %{status: "requested"})
      assert {:error, :not_found} = ClientPackages.draw(ctx.pro.id, requested.id)

      ok = session(ctx, -4)
      assert {:ok, _} = ClientPackages.draw(ctx.pro.id, ok.id)
      assert {:error, :already_drawn} = ClientPackages.draw(ctx.pro.id, ok.id)

      assert %{used: 2, left: 1} = balance(ctx)
    end

    test "the last session is given once", ctx do
      buy(ctx)
      a = session(ctx, -2)
      b = session(ctx, -3)
      c = session(ctx, -4)

      assert {:ok, _} = ClientPackages.draw(ctx.pro.id, a.id)
      assert {:ok, _} = ClientPackages.draw(ctx.pro.id, b.id)
      assert {:error, :no_sessions_left} = ClientPackages.draw(ctx.pro.id, c.id)
      assert %{used: 3, left: 0} = balance(ctx)
    end

    test "another nutritionist can't count or remove; another client's package never covers",
         ctx do
      buy(ctx)
      mine = session(ctx, -2)
      stranger = user_fixture()

      assert {:error, :not_found} = ClientPackages.draw(stranger.id, mine.id)
      assert {:error, :not_found} = ClientPackages.draw(ctx.pro.id, "nope")

      other_client = user_fixture()
      theirs = session(ctx, -3, %{client_id: other_client.id})
      assert {:error, :no_sessions_left} = ClientPackages.draw(ctx.pro.id, theirs.id)

      {:ok, _} = ClientPackages.draw(ctx.pro.id, mine.id)
      assert {:error, :not_found} = ClientPackages.undraw(stranger.id, mine.id)
      assert Repo.get!(Appointment, mine.id).client_package_id
    end

    test "a counted session moved to another client stops counting and is unpaid again", ctx do
      buy(ctx)
      appt = session(ctx, -2)
      {:ok, appt} = ClientPackages.draw(ctx.pro.id, appt.id)
      assert %{used: 2} = balance(ctx)

      other = user_fixture()
      {:ok, moved} = Professionals.update_appointment(appt, %{client_id: other.id})

      assert %{used: 1, left: 2} = balance(ctx)
      refute ClientPackages.covers?(moved)
      assert moved.id in Enum.map(PracticePayments.unpaid_sessions(ctx.pro.id), & &1.id)
      assert ClientPackages.balances(ctx.pro.id, other.id) == []
    end

    test "undraw releases a session, but not the one that paid for the package", ctx do
      purchase = buy(ctx)
      appt = session(ctx, -2)
      {:ok, _} = ClientPackages.draw(ctx.pro.id, appt.id)

      assert {:ok, released} = ClientPackages.undraw(ctx.pro.id, appt.id)
      assert released.client_package_id == nil
      assert {:error, :purchase} = ClientPackages.undraw(ctx.pro.id, purchase.id)
      assert %{used: 1, left: 2} = balance(ctx)
    end
  end

  describe "a package lives while its purchase is paid" do
    test "marked unpaid: gone, its sessions unpaid again; no charge does not revive; paid does",
         ctx do
      purchase = buy(ctx)
      appt = session(ctx, -2)
      {:ok, _} = ClientPackages.draw(ctx.pro.id, appt.id)
      refute appt.id in Enum.map(PracticePayments.unpaid_sessions(ctx.pro.id), & &1.id)

      {:ok, _} = PracticePayments.clear(ctx.pro.id, purchase.id)
      assert balance(ctx) == []
      assert ClientPackages.list_for_client(ctx.client.id) == []
      assert appt.id in Enum.map(PracticePayments.unpaid_sessions(ctx.pro.id), & &1.id)

      {:ok, _} = pay(ctx, purchase, %{"method" => "free"})
      assert balance(ctx) == []

      {:ok, _} = PracticePayments.clear(ctx.pro.id, purchase.id)
      {:ok, _} = pay(ctx, purchase)
      assert %{used: 2, left: 1} = balance(ctx)
      assert Repo.aggregate(ClientPackage, :count) == 1
    end

    test "a session whose package is gone can be counted again or paid", ctx do
      purchase = buy(ctx)
      appt = session(ctx, -2)
      {:ok, _} = ClientPackages.draw(ctx.pro.id, appt.id)
      {:ok, _} = PracticePayments.clear(ctx.pro.id, purchase.id)

      # A second package, added by hand: the stale pointer does not block it.
      {:ok, by_hand} =
        ClientPackages.add(ctx.pro.id, ctx.client.id, %{
          "professional_service_id" => ctx.package.id
        })

      assert {:ok, redrawn} = ClientPackages.draw(ctx.pro.id, appt.id)
      assert redrawn.client_package_id == by_hand.id
    end

    test "a refunded, partly refunded or disputed card payment ends it", ctx do
      appt = session(ctx, -2, %{professional_service_id: ctx.package.id})
      payment = online_payment(ctx, appt, "authorized")
      {:ok, payment} = Professionals.mark_payment_paid(payment, "ch_1")
      assert %{left: 2} = balance(ctx)

      payment =
        Enum.reduce(~w(refunded partially_refunded disputed), payment, fn status, payment ->
          {:ok, payment} = Professionals.update_appointment_payment(payment, %{status: status})
          assert balance(ctx) == [], "still live when #{status}"
          payment
        end)

      {:ok, _} = Professionals.update_appointment_payment(payment, %{status: "paid"})
      assert %{left: 2} = balance(ctx)
    end
  end

  describe "by hand" do
    test "adds a package with the service's count, or the number given", ctx do
      assert {:ok, %ClientPackage{sessions_total: 3, appointment_id: nil}} =
               ClientPackages.add(ctx.pro.id, ctx.client.id, %{
                 "professional_service_id" => ctx.package.id
               })

      assert {:ok, %ClientPackage{sessions_total: 5}} =
               ClientPackages.add(ctx.pro.id, ctx.client.id, %{
                 "professional_service_id" => to_string(ctx.package.id),
                 "sessions_total" => "5"
               })

      assert [%{by_hand?: true, total: 3, used: 0, left: 3}, %{total: 5}] = balance(ctx)
    end

    test "rejects a foreign or non-package service, a non-client and a bad count", ctx do
      attrs = %{"professional_service_id" => ctx.package.id}
      foreign = package_service(user_fixture())

      assert {:error, :not_found} =
               ClientPackages.add(ctx.pro.id, ctx.client.id, %{
                 "professional_service_id" => foreign.id
               })

      assert {:error, :not_found} =
               ClientPackages.add(ctx.pro.id, ctx.client.id, %{
                 "professional_service_id" => ctx.single.id
               })

      assert {:error, :not_found} = ClientPackages.add(ctx.pro.id, user_fixture().id, attrs)
      assert {:error, :not_found} = ClientPackages.add(user_fixture().id, ctx.client.id, attrs)

      for bad <- ["0", "201", "abc"] do
        assert {:error, %Ecto.Changeset{}} =
                 ClientPackages.add(
                   ctx.pro.id,
                   ctx.client.id,
                   Map.put(attrs, "sessions_total", bad)
                 )
      end

      assert Repo.aggregate(ClientPackage, :count) == 0
    end

    test "remove is for the owner only and releases the counted sessions", ctx do
      {:ok, package} =
        ClientPackages.add(ctx.pro.id, ctx.client.id, %{
          "professional_service_id" => ctx.package.id
        })

      appt = session(ctx, -2)
      {:ok, _} = ClientPackages.draw(ctx.pro.id, appt.id)

      assert {:error, :not_found} = ClientPackages.remove(user_fixture().id, package.id)
      assert Repo.get(ClientPackage, package.id)

      assert {:ok, _} = ClientPackages.remove(ctx.pro.id, package.id)
      assert Repo.get!(Appointment, appt.id).client_package_id == nil
      assert appt.id in Enum.map(PracticePayments.unpaid_sessions(ctx.pro.id), & &1.id)
    end
  end

  describe "reads" do
    test "the client sees only their own live packages, with the nutritionist", ctx do
      buy(ctx)

      other = user_fixture()
      assign(user_fixture(), other)
      other_pro = user_fixture()

      Repo.delete_all(
        from(a in Professionals.TutorClientAssignment, where: a.client_id == ^other.id)
      )

      assign(other_pro, other)

      {:ok, _} =
        ClientPackages.add(other_pro.id, other.id, %{
          "professional_service_id" => package_service(other_pro, 4).id
        })

      assert [%{total: 3, professional: %{id: pro_id}}] =
               ClientPackages.list_for_client(ctx.client.id)

      assert pro_id == ctx.pro.id
      assert [%{total: 4}] = ClientPackages.list_for_client(other.id)
    end

    test "for_appointment: purchase, covered, available, stale", ctx do
      purchase = buy(ctx)
      appt = session(ctx, -2)

      assert %{covering: %{left: 2}, purchase?: true} = ClientPackages.for_appointment(purchase)

      assert %{covering: nil, purchase?: false, available: %{left: 2}} =
               ClientPackages.for_appointment(appt)

      {:ok, appt} = ClientPackages.draw(ctx.pro.id, appt.id)
      assert %{covering: %{left: 1}, purchase?: false} = ClientPackages.for_appointment(appt)

      {:ok, _} = PracticePayments.clear(ctx.pro.id, purchase.id)

      assert %{covering: nil, available: nil} =
               ClientPackages.for_appointment(Repo.get!(Appointment, appt.id))
    end

    test "purchase_with_draws?: only once another session is counted", ctx do
      purchase = buy(ctx)
      refute ClientPackages.purchase_with_draws?(purchase)

      appt = session(ctx, -2)
      {:ok, _} = ClientPackages.draw(ctx.pro.id, appt.id)
      assert ClientPackages.purchase_with_draws?(purchase)
      refute ClientPackages.purchase_with_draws?(appt)

      # Deleting the purchase takes the package with it.
      {:ok, _} = ClientPackages.undraw(ctx.pro.id, appt.id)
      {:ok, _} = Professionals.delete_appointment(Repo.get!(Appointment, purchase.id))
      assert Repo.aggregate(ClientPackage, :count) == 0
    end
  end

  describe "practice payments and covered sessions" do
    test "a covered session is not unpaid, gets no reminder and takes no payment", ctx do
      buy(ctx)
      appt = session(ctx, -2)
      {:ok, _} = ClientPackages.draw(ctx.pro.id, appt.id)

      refute appt.id in Enum.map(PracticePayments.unpaid_sessions(ctx.pro.id), & &1.id)
      assert {:error, :not_found} = PracticePayments.send_reminder(ctx.pro.id, appt.id)

      assert {:error, :from_package} =
               pay(ctx, appt, %{"amount" => "50", "method" => "cash"})
    end

    test "recording a payment clears a pointer to a package that is gone", ctx do
      purchase = buy(ctx)
      appt = session(ctx, -2)
      {:ok, _} = ClientPackages.draw(ctx.pro.id, appt.id)
      {:ok, _} = PracticePayments.clear(ctx.pro.id, purchase.id)

      assert {:ok, paid} = pay(ctx, appt, %{"amount" => "50", "method" => "cash"})
      assert paid.client_package_id == nil
      assert paid.practice_amount_cents == 5000
    end
  end
end
