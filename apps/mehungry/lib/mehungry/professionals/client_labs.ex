defmodule Mehungry.Professionals.ClientLabs do
  @moduledoc """
  Structured lab values on a client file (outside review D-2): fasting and
  1-hour glucose, HbA1c, lipids, kidney markers and a few more
  (`Mehungry.Professionals.LabMarkers`), each recorded by date in one fixed
  unit and optionally tied to a visit, so they can be trended like weight.

    * Every read is scoped by the nutritionist; another nutritionist's id is
      answered exactly like a missing one.
    * Adding and deleting need a current client; a past client's values can
      still be read.
    * The marker and the unit come from the server's list, never from the
      request; a visit id is checked against the file.
    * Adding and deleting are written to the file's access log with the date
      only — never the marker or the value.

  They are the nutritionist's own record: never on a client surface, a
  printout or the AI planner's context. The person the file is about gets
  them in their own "Download a copy" of the file (GDPR Art. 15).
  Deleting the file or an account removes them (FK cascade).
  """

  import Ecto.Query

  alias Ecto.Multi
  alias Mehungry.{Professionals, Repo}

  alias Mehungry.Professionals.{
    AccessLog,
    ClientLabValue,
    ConsultationNote,
    LabMarkers,
    Paediatrics,
    Pregnancy,
    ProfessionalClient
  }

  @doc "The markers, in display order."
  def markers, do: LabMarkers.all()

  # ── Reading ───────────────────────────────────────────────────────────────────

  @doc """
  The values of one of the nutritionist's files, newest first, each a map
  with its visit's number and date when it is tied to one:

      %{id, marker, value, unit, measured_on, consultation_note_id,
        visit_number, visit_date, inserted_at}
  """
  def list(professional_id, record_id)
      when is_integer(professional_id) and is_integer(record_id) do
    from(lv in ClientLabValue,
      left_join: n in ConsultationNote,
      on: n.id == lv.consultation_note_id,
      where: lv.professional_id == ^professional_id and lv.professional_client_id == ^record_id,
      order_by: [desc: lv.measured_on, desc: lv.inserted_at, desc: lv.id],
      select: %{
        id: lv.id,
        marker: lv.marker,
        value: lv.value,
        unit: lv.unit,
        measured_on: lv.measured_on,
        consultation_note_id: lv.consultation_note_id,
        visit_number: n.visit_number,
        visit_date: n.visit_date,
        inserted_at: lv.inserted_at
      }
    )
    |> Repo.all()
  end

  def list(_professional_id, _record_id), do: []

  @doc """
  Whether the usual adult ranges apply to the file: true only for an adult
  (by the latest assessment's age) who is not pregnant. False with no
  assessment or no age.
  """
  def adult_ranges?(record_id) when is_integer(record_id) do
    intake =
      record_id
      |> Professionals.get_latest_intake()
      |> Professionals.with_pregnancy_signal(record_id)

    not is_nil(intake) and Paediatrics.stage(intake.age) == :adult and
      not Pregnancy.pregnant?(intake)
  end

  def adult_ranges?(_record_id), do: false

  # ── Writing ───────────────────────────────────────────────────────────────────

  @doc """
  Adds the values typed for one date to `record`, a file `professional_id`
  keeps about a current client. `params`:

      %{"measured_on" => "2026-03-02" | "", "consultation_note_id" => "12" | "",
        "values" => %{"hba1c" => "6,1", "ldl" => "", ...}}

  Blank values are skipped; keys that are not markers are ignored. A blank
  date takes the visit's date. Everything is written or nothing is.

  `{:ok, [lab_value]}`, `{:error, :not_found}` (not this nutritionist's file),
  `{:error, :not_current}` (no longer their client), `{:error, :no_values}`,
  or `{:error, %{(marker | :measured_on | :consultation_note_id) => reason}}`
  with `reason` one of `{:out_of_range, min, max}`, `:not_a_number`,
  `:future_date`, `:required`, `:foreign_visit`.
  """
  def create_many(professional_id, %ProfessionalClient{} = record, params) when is_map(params) do
    cond do
      record.professional_id != professional_id ->
        {:error, :not_found}

      is_nil(Professionals.get_assignment(professional_id, record.user_id)) ->
        {:error, :not_current}

      true ->
        with {:ok, values} <- typed_values(params),
             {:ok, visit} <- visit(record, params["consultation_note_id"]) do
          measured_on = date_or_visit(params["measured_on"], visit)
          insert(professional_id, record, values, visit, measured_on)
        end
    end
  end

  def create_many(_professional_id, _record, _params), do: {:error, :not_found}

  defp typed_values(params) do
    values =
      case params["values"] do
        %{} = values ->
          LabMarkers.keys()
          |> Enum.map(&{&1, values[&1]})
          |> Enum.filter(fn {_key, value} -> is_binary(value) and String.trim(value) != "" end)
          |> Enum.map(fn {key, value} -> {key, String.trim(value)} end)

        _ ->
          []
      end

    if values == [], do: {:error, :no_values}, else: {:ok, values}
  end

  defp visit(_record, id) when id in [nil, ""], do: {:ok, nil}

  defp visit(record, id) do
    with {id, ""} <- Integer.parse(to_string(id)),
         %ConsultationNote{} = note <-
           Repo.one(
             from(n in ConsultationNote,
               where: n.id == ^id and n.professional_client_id == ^record.id
             )
           ) do
      {:ok, note}
    else
      _ -> {:error, %{consultation_note_id: :foreign_visit}}
    end
  end

  defp date_or_visit(date, visit) when date in [nil, ""], do: visit && visit.visit_date
  defp date_or_visit(date, _visit), do: date

  defp insert(professional_id, record, values, visit, measured_on) do
    changesets =
      Enum.map(values, fn {key, value} ->
        changeset =
          %ClientLabValue{
            professional_client_id: record.id,
            professional_id: professional_id,
            consultation_note_id: visit && visit.id,
            marker: key,
            unit: LabMarkers.get(key).unit
          }
          |> ClientLabValue.changeset(%{"value" => value, "measured_on" => measured_on})

        {key, changeset}
      end)

    errors =
      changesets
      |> Enum.reject(fn {_key, changeset} -> changeset.valid? end)
      |> Enum.reduce(%{}, fn {key, changeset}, acc -> Map.merge(acc, reasons(key, changeset)) end)

    if errors != %{} do
      {:error, errors}
    else
      changesets
      |> Enum.reduce(Multi.new(), fn {key, changeset}, multi ->
        Multi.insert(multi, key, changeset)
      end)
      |> Repo.transaction()
      |> case do
        {:ok, inserted} ->
          saved = Enum.map(values, fn {key, _value} -> Map.fetch!(inserted, key) end)
          [%{measured_on: on} | _] = saved
          AccessLog.log_record(record, "lab_values_added", details: %{"on" => on})
          {:ok, saved}

        {:error, key, changeset, _done} ->
          {:error, reasons(key, changeset)}
      end
    end
  end

  # A value's errors under its marker; a date or visit error under that field.
  defp reasons(key, %Ecto.Changeset{errors: errors}) do
    Enum.reduce(errors, %{}, fn
      # A date that does not parse asks for the date, never for "a number".
      {:measured_on, {_message, opts} = error}, acc ->
        reason = if opts[:validation] == :cast, do: :required, else: reason(error)
        Map.put_new(acc, :measured_on, reason)

      {:consultation_note_id, _error}, acc ->
        Map.put_new(acc, :consultation_note_id, :foreign_visit)

      {_field, error}, acc ->
        Map.put_new(acc, key, reason(error))
    end)
  end

  defp reason({_message, opts}) do
    cond do
      Keyword.has_key?(opts, :reason) -> Keyword.fetch!(opts, :reason)
      opts[:validation] == :required -> :required
      opts[:validation] == :cast -> :not_a_number
      true -> :not_a_number
    end
  end

  @doc """
  Deletes one of the nutritionist's values, of a current client.
  `{:ok, lab_value}`, `{:error, :not_found}` or `{:error, :not_current}`.
  """
  def delete(professional_id, id) when is_integer(professional_id) and is_integer(id) do
    found =
      Repo.one(
        from(lv in ClientLabValue,
          join: pc in ProfessionalClient,
          on: pc.id == lv.professional_client_id,
          where:
            lv.id == ^id and lv.professional_id == ^professional_id and
              pc.professional_id == ^professional_id,
          select: {lv, pc}
        )
      )

    with {%ClientLabValue{} = value, record} <- found || {:error, :not_found},
         true <-
           not is_nil(Professionals.get_assignment(professional_id, record.user_id)) ||
             {:error, :not_current},
         {:ok, deleted} <- Repo.delete(value) do
      AccessLog.log_record(record, "lab_value_deleted", details: %{"on" => deleted.measured_on})

      {:ok, deleted}
    end
  end

  def delete(_professional_id, _id), do: {:error, :not_found}
end
