defmodule Mehungry.Professionals.ClientExport do
  @moduledoc """
  The data behind the nutritionist's own CSV downloads (outside review C-7):
  the client list, one client's visits, and one client's lab values (D-2). Plain maps, no labels — the web
  layer (`MehungryWeb.ClientFilesCsv`) turns them into the file.

  Both read only what `professional_id` owns. `roster/2` takes no id from the
  caller; `visits/3` looks the file up by id **and** owner, so another
  nutritionist's file is the same as a missing one.
  """
  import Ecto.Query

  alias Mehungry.Accounts.User
  alias Mehungry.Professionals
  alias Mehungry.Professionals.{AccessLog, ClientIntake, ConsultationNote, ProfessionalClient}
  alias Mehungry.Professionals.{ClientLabs, Paediatrics, Pregnancy}
  alias Mehungry.Repo

  # What "latest measurement" carries: the values of one dated point.
  @latest_metrics [:weight_kg, :body_fat_percentage, :waist_cm, :glutes_cm, :muscle_mass_kg]

  @doc "The metrics the roster's latest measurement carries, in column order."
  def latest_metrics, do: @latest_metrics

  @doc """
  One row per client of `professional_id` — current clients (with or without a
  file) and past clients whose file is kept — in a fixed number of queries:

      %{user, record, status: :current | :past, intake, conditions: [name],
        last_visit: Date | nil, visit_count: integer,
        latest: %{measured_on: Date, weight_kg: …, …} | nil}

  `record` is the newest file for that user (nil for a current client with no
  file yet); `intake` its latest intake. `latest` holds the values of the
  newest dated intake or visit, not in the future, that measured anything —
  never values from different dates. Condition names are in `language`.
  """
  def roster(professional_id, language \\ nil) do
    records = Professionals.records_by_user_id(professional_id)
    assignments = Professionals.list_clients(professional_id)
    current = MapSet.new(assignments, & &1.client_id)
    overview = Professionals.roster_overview(professional_id, language)
    intakes = latest_intakes(Enum.map(Map.values(records), & &1.id))
    {counts, latest} = measurements(professional_id)

    assigned_users = Map.new(assignments, &{&1.client_id, &1.client})
    past_ids = records |> Map.keys() |> Enum.reject(&MapSet.member?(current, &1))
    past_users = users(past_ids)

    past_order =
      records
      |> Map.values()
      |> Enum.reject(&MapSet.member?(current, &1.user_id))
      |> Enum.sort_by(&{&1.inserted_at, &1.id})
      |> Enum.map(& &1.user_id)

    rows =
      for user_id <- Enum.map(assignments, & &1.client_id) ++ past_order do
        record = Map.get(records, user_id)
        seen = Map.get(overview, user_id, %{})

        %{
          user: Map.get(assigned_users, user_id) || Map.get(past_users, user_id),
          record: record,
          status: if(MapSet.member?(current, user_id), do: :current, else: :past),
          intake: record && Map.get(intakes, record.id),
          conditions: Map.get(seen, :conditions, []),
          last_visit: Map.get(seen, :last_visit),
          visit_count: Map.get(counts, user_id, 0),
          latest: Map.get(latest, user_id)
        }
      end

    # The access log (D-8): each client in the download, with or without a file.
    AccessLog.log_many(
      professional_id,
      for(%{user: %{id: id}, record: record} <- rows, do: {id, record && record.id}),
      "exported_client_list"
    )

    rows
  end

  @doc """
  One file's visits for its owner: `{:ok, %{record, notes, child?, pregnant?}}`,
  or `:error` when `professional_id` has no file with that id. `child?` and
  `pregnant?` are read as the printed record reads them (adult BMI / BMR do not
  apply to a child; BMI does not apply in pregnancy).
  """
  def visits(professional_id, record_id, today \\ Date.utc_today()) do
    case Repo.get_by(ProfessionalClient, id: record_id, professional_id: professional_id) do
      nil ->
        :error

      record ->
        intake =
          record.id
          |> Professionals.get_latest_intake()
          |> Professionals.with_pregnancy_signal(record.id)

        AccessLog.log_record(record, "exported_visits")

        {:ok,
         %{
           record: record,
           notes: Professionals.list_consultation_notes(record.id),
           child?: Paediatrics.paediatric?(intake && intake.age),
           pregnant?:
             not is_nil(intake) and Pregnancy.status(intake, intake.weight_kg, today) != nil
         }}
    end
  end

  @doc """
  One file's lab values for its owner (D-2), oldest first:
  `{:ok, %{record, values}}`, or `:error` when `professional_id` has no file
  with that id. Logged as "exported_labs".
  """
  def labs(professional_id, record_id) do
    case Repo.get_by(ProfessionalClient, id: record_id, professional_id: professional_id) do
      nil ->
        :error

      record ->
        AccessLog.log_record(record, "exported_labs")

        {:ok,
         %{
           record: record,
           values: professional_id |> ClientLabs.list(record.id) |> Enum.reverse()
         }}
    end
  end

  defp users([]), do: %{}

  defp users(ids) do
    from(u in User, where: u.id in ^ids)
    |> Repo.all()
    |> Map.new(&{&1.id, &1})
  end

  # The latest intake of each file, ordered as `Professionals.get_latest_intake/1`.
  defp latest_intakes([]), do: %{}

  defp latest_intakes(record_ids) do
    from(i in ClientIntake,
      where: i.professional_client_id in ^record_ids,
      order_by: [desc_nulls_last: i.assessed_on, desc: i.inserted_at]
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn intake, acc ->
      Map.put_new(acc, intake.professional_client_id, intake)
    end)
  end

  # Visit counts and the latest measured point per client user id (the key
  # `roster_overview/2` uses). Dates and numbers only — no note text is read.
  defp measurements(professional_id) do
    today = Date.utc_today()

    visits =
      from(n in ConsultationNote,
        join: pc in ProfessionalClient,
        on: pc.id == n.professional_client_id,
        where: pc.professional_id == ^professional_id,
        select: %{
          user_id: pc.user_id,
          date: n.visit_date,
          weight_kg: n.weight_kg,
          body_fat_percentage: n.body_fat_percentage,
          waist_cm: n.waist_cm,
          glutes_cm: n.glutes_cm,
          muscle_mass_kg: n.muscle_mass_kg
        }
      )
      |> Repo.all()

    intakes =
      from(i in ClientIntake,
        join: pc in ProfessionalClient,
        on: pc.id == i.professional_client_id,
        where: pc.professional_id == ^professional_id and not is_nil(i.weight_kg),
        where: not is_nil(i.assessed_on),
        select: %{user_id: pc.user_id, date: i.assessed_on, weight_kg: i.weight_kg}
      )
      |> Repo.all()

    counts = Enum.frequencies_by(visits, & &1.user_id)

    # A visit and an intake on the same date: the visit wins (it measures more).
    latest =
      (Enum.map(visits, &{&1, 1}) ++ Enum.map(intakes, &{&1, 0}))
      |> Enum.filter(fn {point, _rank} ->
        point.date && Date.compare(point.date, today) != :gt &&
          Enum.any?(@latest_metrics, &Map.get(point, &1))
      end)
      |> Enum.group_by(fn {point, _rank} -> point.user_id end)
      |> Map.new(fn {user_id, points} ->
        {point, _rank} =
          Enum.max_by(points, fn {point, rank} -> {Date.to_gregorian_days(point.date), rank} end)

        {user_id,
         @latest_metrics
         |> Map.new(&{&1, Map.get(point, &1)})
         |> Map.put(:measured_on, point.date)}
      end)

    {counts, latest}
  end
end
