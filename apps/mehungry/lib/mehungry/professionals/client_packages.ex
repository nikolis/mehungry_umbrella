defmodule Mehungry.Professionals.ClientPackages do
  @moduledoc """
  Package balances (outside review C-4): how many sessions of a package a
  client bought are used, booked and left.

  A package is one `ClientPackage` row. It is opened when the money for a
  session booked on a package service is captured online
  (`Professionals.mark_payment_paid/2`) or recorded at the practice
  (`PracticePayments.record/3`), or added by hand on the client file (`add/3`).
  The session that paid for it is session 1; the nutritionist counts each later
  session against it (`draw/2`). A counted session carries no money of its own.

  Two rules, both read at query time so no refund or cancel path has to know
  about packages:

    * a package is **live** when it was added by hand, or the session that
      bought it is still paid (a payment above zero recorded at the practice, or
      a card payment that is exactly `paid` — not refunded, partly refunded or
      disputed) and still belongs to the same client and nutritionist;
    * a session **counts** against a package only while it points at it and has
      the package's client and nutritionist.

  A counted session is *used* when it is confirmed and its time has come, or it
  was a no-show; *booked* when it is confirmed and still ahead. Requested,
  cancelled and declined sessions do not count.
  """
  import Ecto.Query

  require Logger

  alias Mehungry.Repo

  alias Mehungry.Professionals.{
    Appointment,
    AppointmentPayment,
    ClientPackage,
    PracticePayments,
    ProfessionalService,
    TutorClientAssignment
  }

  # ── Queries ────────────────────────────────────────────────────────────────

  @doc "Packages that are live (see the moduledoc). The package is bound as `:pkg`."
  def live_query do
    from(p in ClientPackage,
      as: :pkg,
      where:
        is_nil(p.appointment_id) or
          exists(
            from(a in Appointment,
              left_join: pay in AppointmentPayment,
              on: pay.appointment_id == a.id and pay.status == "paid",
              where:
                a.id == parent_as(:pkg).appointment_id and
                  a.client_id == parent_as(:pkg).client_id and
                  a.professional_id == parent_as(:pkg).professional_id and
                  ((not is_nil(a.practice_paid_at) and a.practice_amount_cents > 0) or
                     not is_nil(pay.id)),
              select: 1
            )
          )
    )
  end

  @doc "Whether the package with this id is live."
  def live?(nil), do: false

  def live?(package_id),
    do: live_query() |> where([p], p.id == ^package_id) |> Repo.exists?()

  defp balances_query do
    now = NaiveDateTime.utc_now()

    from(p in live_query(),
      left_join: a in Appointment,
      on:
        a.client_package_id == p.id and a.client_id == p.client_id and
          a.professional_id == p.professional_id,
      group_by: p.id,
      order_by: [asc: p.inserted_at, asc: p.id],
      select:
        {p,
         filter(
           count(a.id),
           (a.status == "accepted" and a.scheduled_at <= ^now) or a.status == "no_show"
         ), filter(count(a.id), a.status == "accepted" and a.scheduled_at > ^now)}
    )
  end

  defp to_balance({package, used, booked}) do
    %{
      id: package.id,
      name: package.name,
      professional_id: package.professional_id,
      client_id: package.client_id,
      professional_service_id: package.professional_service_id,
      purchase_appointment_id: package.appointment_id,
      total: package.sessions_total,
      used: used,
      booked: booked,
      left: max(package.sessions_total - used - booked, 0),
      added_at: package.inserted_at,
      by_hand?: is_nil(package.appointment_id)
    }
  end

  # ── Reads ──────────────────────────────────────────────────────────────────

  @doc """
  The client's live packages with this nutritionist, oldest first, as maps:
  `%{id, name, professional_id, client_id, total, used, booked, left, added_at,
  by_hand?, purchase_appointment_id, professional_service_id}`.
  """
  def balances(professional_id, client_id)
      when is_integer(professional_id) and is_integer(client_id) do
    balances_query()
    |> where([p], p.professional_id == ^professional_id and p.client_id == ^client_id)
    |> Repo.all()
    |> Enum.map(&to_balance/1)
  end

  def balances(_professional_id, _client_id), do: []

  @doc """
  All of a client's live packages, across nutritionists — for the client's own
  page. Each map also carries `:professional` (with profiles preloaded).
  """
  def list_for_client(client_id) when is_integer(client_id) do
    rows =
      balances_query()
      |> where([p], p.client_id == ^client_id)
      |> Repo.all()

    packages =
      rows
      |> Enum.map(&elem(&1, 0))
      |> Repo.preload(professional: [:user_profile, :professional_profile])
      |> Map.new(&{&1.id, &1})

    Enum.map(rows, fn {package, _used, _booked} = row ->
      row |> to_balance() |> Map.put(:professional, packages[package.id].professional)
    end)
  end

  def list_for_client(_client_id), do: []

  @doc """
  What the session dialog shows for an appointment: `covering` — the live
  package the session counts against (nil when none, or the pointer is stale);
  `purchase?` — the session is the one that paid for that package; `available`
  — the client's oldest live package with a session left.
  """
  def for_appointment(%Appointment{client_id: client_id} = appt) when is_integer(client_id) do
    balances = balances(appt.professional_id, client_id)
    covering = Enum.find(balances, &(&1.id == appt.client_package_id))

    %{
      covering: covering,
      purchase?: covering != nil and covering.purchase_appointment_id == appt.id,
      available: Enum.find(balances, &(&1.left > 0))
    }
  end

  def for_appointment(_appointment), do: %{covering: nil, purchase?: false, available: nil}

  @doc """
  Whether the session paid for a package that other sessions are counted
  against (it then can't be deleted — the package would go with it).
  """
  def purchase_with_draws?(%Appointment{id: id}) do
    Repo.exists?(
      from(p in ClientPackage,
        join: a in Appointment,
        on: a.client_package_id == p.id and a.id != ^id,
        where: p.appointment_id == ^id
      )
    )
  end

  # ── Opening a package ──────────────────────────────────────────────────────

  @doc """
  Opens the package a paid session bought: only for a session of an account
  client whose service is one of the nutritionist's own packages. The session
  becomes the package's first. Idempotent (one package per purchase session).
  `{:ok, package}` or `{:ok, nil}` when there is nothing to open.
  """
  def open_for_appointment(appointment_id) do
    appt =
      Repo.one(from(a in Appointment, where: a.id == ^appointment_id, preload: [:service]))

    with %Appointment{client_id: client_id, service: %{kind: "package"} = service}
         when is_integer(client_id) <- appt,
         true <- service.professional_id == appt.professional_id do
      now = NaiveDateTime.utc_now(:second)

      Repo.insert_all(
        ClientPackage,
        [
          %{
            professional_id: appt.professional_id,
            client_id: client_id,
            professional_service_id: service.id,
            appointment_id: appt.id,
            name: service.name,
            sessions_total: max(service.session_count || 1, 1),
            inserted_at: now,
            updated_at: now
          }
        ],
        on_conflict: :nothing
      )

      package = Repo.get_by(ClientPackage, appointment_id: appt.id)

      if package do
        Repo.update_all(
          from(a in Appointment,
            where:
              a.id == ^appt.id and
                (is_nil(a.client_package_id) or a.client_package_id != ^package.id)
          ),
          set: [client_package_id: package.id]
        )
      end

      {:ok, package}
    else
      _ -> {:ok, nil}
    end
  end

  @doc """
  `open_for_appointment/1` for a money path: it never raises and never fails
  the payment that called it — a package that did not open is added by hand.
  """
  def open_for_appointment_safely(appointment_id) do
    open_for_appointment(appointment_id)
  rescue
    error ->
      Logger.error(
        "ClientPackages: could not open a package for appointment #{inspect(appointment_id)}: " <>
          Exception.message(error)
      )

      {:ok, nil}
  end

  @doc """
  After a payment was recorded at the practice on `appt`: drops a pointer to a
  package that is no longer live (or is another client's), and opens the
  package the payment bought — unless the client already has a live package of
  the same service with sessions left (a second payment on the same package
  does not open a second one). Never raises.
  """
  def after_practice_payment(%Appointment{} = appt) do
    appt = clear_stale_pointer(appt)

    if is_integer(appt.practice_amount_cents) and appt.practice_amount_cents > 0 and
         appt.practice_payment_method != "free" and is_integer(appt.client_id) and
         not same_service_package_open?(appt) do
      open_for_appointment(appt.id)
    end

    Repo.get(Appointment, appt.id) || appt
  rescue
    error ->
      Logger.error(
        "ClientPackages: package step failed after a practice payment on appointment " <>
          "#{inspect(appt.id)}: " <> Exception.message(error)
      )

      appt
  end

  defp clear_stale_pointer(%Appointment{client_package_id: nil} = appt), do: appt

  defp clear_stale_pointer(%Appointment{} = appt) do
    package = Repo.get(ClientPackage, appt.client_package_id)

    cond do
      package && package.appointment_id == appt.id -> appt
      covers?(appt) -> appt
      true -> set_package(appt, nil)
    end
  end

  defp same_service_package_open?(%Appointment{professional_service_id: nil}), do: false

  defp same_service_package_open?(%Appointment{} = appt) do
    appt.professional_id
    |> balances(appt.client_id)
    |> Enum.any?(&(&1.professional_service_id == appt.professional_service_id and &1.left > 0))
  end

  # ── By hand ────────────────────────────────────────────────────────────────

  @doc """
  Adds a package by hand (one sold outside the app, or before balances
  existed). `attrs`: `"professional_service_id"` — one of the nutritionist's own
  package services — and `"sessions_total"` (defaults to the service's count,
  1..#{ClientPackage.max_sessions()}). The client must be the nutritionist's
  client. `{:ok, package}`, `{:error, :not_found}` or `{:error, changeset}`.
  """
  def add(professional_id, client_id, attrs) do
    with {:ok, service_id} <- integer_id(attrs["professional_service_id"]),
         {:ok, client_id} <- integer_id(client_id),
         %ProfessionalService{kind: "package"} = service <-
           Repo.get_by(ProfessionalService, id: service_id, professional_id: professional_id),
         %TutorClientAssignment{} <-
           Repo.get_by(TutorClientAssignment,
             professional_id: professional_id,
             client_id: client_id
           ) do
      total =
        case attrs["sessions_total"] do
          blank when blank in [nil, ""] -> service.session_count
          value -> value
        end

      %ClientPackage{}
      |> ClientPackage.changeset(%{
        professional_id: professional_id,
        client_id: client_id,
        professional_service_id: service.id,
        name: service.name,
        sessions_total: total
      })
      |> Repo.insert()
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Removes one of the nutritionist's packages. Sessions counted against it are
  released (and read as unpaid again). `{:ok, package}` or `{:error, :not_found}`.
  """
  def remove(professional_id, package_id) do
    with {:ok, id} <- integer_id(package_id),
         %ClientPackage{} = package <-
           Repo.get_by(ClientPackage, id: id, professional_id: professional_id) do
      Repo.delete(package)
    else
      _ -> {:error, :not_found}
    end
  end

  # ── Counting a session ─────────────────────────────────────────────────────

  @doc """
  Counts one of the nutritionist's confirmed sessions against the client's
  oldest live package with a session left. The session must carry no payment.
  `{:ok, appointment}`, `{:error, :not_found}` (also someone else's session, or
  one that is not confirmed), `{:error, :already_paid}`, `{:error, :paid_online}`,
  `{:error, :already_drawn}` or `{:error, :no_sessions_left}`.
  """
  def draw(professional_id, appointment_id) do
    Repo.transaction(fn ->
      with {:ok, appt} <- fetch(professional_id, appointment_id),
           :ok <- drawable(appt),
           # Two draws for the same client wait on these rows, so the last
           # session of a package can't be given twice. The session is read
           # again under the lock: a second click on the same session must see
           # the first one's result.
           _locked <- lock_packages(appt),
           {:ok, appt} <- fetch(professional_id, appointment_id),
           :ok <- drawable(appt),
           false <- covers?(appt),
           %{id: package_id} <-
             appt.professional_id |> balances(appt.client_id) |> Enum.find(&(&1.left > 0)) do
        set_package(appt, package_id)
      else
        true -> Repo.rollback(:already_drawn)
        nil -> Repo.rollback(:no_sessions_left)
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc """
  Takes a session off its package. `{:ok, appointment}`, `{:error, :not_found}`
  or `{:error, :purchase}` — the session that paid for the package stays its
  first session.
  """
  def undraw(professional_id, appointment_id) do
    with {:ok, appt} <- fetch(professional_id, appointment_id) do
      package = appt.client_package_id && Repo.get(ClientPackage, appt.client_package_id)

      cond do
        is_nil(package) -> {:ok, appt}
        package.appointment_id == appt.id -> {:error, :purchase}
        true -> {:ok, set_package(appt, nil)}
      end
    end
  end

  @doc """
  Whether the session is counted against a live package of its own client and
  nutritionist — the one definition `draw/2`, `PracticePayments.record/3` and
  the unpaid list share.
  """
  def covers?(%Appointment{client_package_id: nil}), do: false

  def covers?(%Appointment{} = appt) do
    live_query()
    |> where(
      [p],
      p.id == ^appt.client_package_id and p.client_id == ^appt.client_id and
        p.professional_id == ^appt.professional_id
    )
    |> Repo.exists?()
  end

  @doc "`covers?/1`, and the session is not the one that paid for that package."
  def covered_by_other?(%Appointment{client_package_id: nil}), do: false

  def covered_by_other?(%Appointment{id: id} = appt) do
    live_query()
    |> where(
      [p],
      p.id == ^appt.client_package_id and p.client_id == ^appt.client_id and
        p.professional_id == ^appt.professional_id and
        (is_nil(p.appointment_id) or p.appointment_id != ^id)
    )
    |> Repo.exists?()
  end

  defp drawable(%Appointment{client_id: nil}), do: {:error, :no_sessions_left}

  defp drawable(%Appointment{status: status}) when status != "accepted",
    do: {:error, :not_found}

  defp drawable(%Appointment{practice_paid_at: paid_at}) when not is_nil(paid_at),
    do: {:error, :already_paid}

  defp drawable(%Appointment{} = appt),
    do: if(PracticePayments.paid_online?(appt), do: {:error, :paid_online}, else: :ok)

  defp lock_packages(%Appointment{} = appt) do
    Repo.all(
      from(p in ClientPackage,
        where: p.professional_id == ^appt.professional_id and p.client_id == ^appt.client_id,
        order_by: p.id,
        lock: "FOR UPDATE",
        select: p.id
      )
    )
  end

  defp set_package(%Appointment{} = appt, package_id) do
    appt |> Ecto.Changeset.change(client_package_id: package_id) |> Repo.update!()
  end

  defp fetch(professional_id, appointment_id) do
    with {:ok, id} <- integer_id(appointment_id),
         %Appointment{} = appt <-
           Repo.get_by(Appointment, id: id, professional_id: professional_id) do
      {:ok, appt}
    else
      _ -> {:error, :not_found}
    end
  end

  defp integer_id(id) when is_integer(id), do: {:ok, id}

  defp integer_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {int, ""} -> {:ok, int}
      _ -> :error
    end
  end

  defp integer_id(_), do: :error
end
