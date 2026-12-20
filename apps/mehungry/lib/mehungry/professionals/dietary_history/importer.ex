defmodule Mehungry.Professionals.DietaryHistory.Importer do
  @moduledoc """
  Imports a parsed dietary-history CSV into the client's `ProfessionalClient`
  file with its `ClientIntake` and `ConsultationNote`s, all owned by a
  professional. When the nutritionist already keeps a file for the client, the
  sheet is added to it — its empty fields filled, nothing overwritten — instead
  of a second file (worklist 6-N: one file per client).

  Parsing is delegated to `DietaryHistory.CsvParser`; this module owns the IO
  (file read) and the DB write (a single `Ecto.Multi`).
  """

  alias Mehungry.Repo
  alias Mehungry.Professionals.{ProfessionalClient, ClientIntake, ConsultationNote}
  alias Mehungry.Professionals.DietaryHistory.CsvParser

  # Exported sheets sometimes have the identity rows blank; the client record
  # still needs a name.
  @default_name "Νέος πελάτης"

  @doc """
  Imports CSV content under `professional_id`.

  Options:
    * `:user_id` — **required**. The platform `User` this record belongs to; a
      client record is never headless. A blank/nil value returns
      `{:error, :user_required}` before any write.
    * `:full_name` — overrides/falls back for the client name when the sheet's
      ΟΝΟΜΑΤΕΠΩΝΥΜΟ row is blank.

  Returns `{:ok, %{client: client, notes_count: n}}` or
  `{:error, step, changeset_or_reason, changes_so_far}` / `{:error, reason}`.
  """
  def import_csv(professional_id, content, opts \\ []) when is_binary(content) do
    with :ok <- require_user(opts),
         {:ok, parsed} <- CsvParser.parse(content) do
      insert_all(professional_id, parsed, opts)
    end
  end

  defp require_user(opts) do
    case opts[:user_id] do
      nil -> {:error, :user_required}
      "" -> {:error, :user_required}
      _ -> :ok
    end
  end

  @doc "Reads a CSV file and imports it. See `import_csv/3`."
  def import_file(professional_id, path, opts \\ []) do
    case File.read(path) do
      {:ok, content} -> import_csv(professional_id, content, opts)
      {:error, reason} -> {:error, {:file_read, reason}}
    end
  end

  defp insert_all(professional_id, parsed, opts) do
    client_attrs =
      parsed.client
      |> Map.put(:professional_id, professional_id)
      |> Map.put(:user_id, opts[:user_id])
      |> Map.put_new(:full_name, nil)
      |> ensure_name(opts)

    intake_attrs = parsed.intake
    note_attrs_list = parsed.consultation_notes

    multi =
      Ecto.Multi.new()
      |> Ecto.Multi.run(:client, fn repo, _changes ->
        case repo.get_by(ProfessionalClient,
               professional_id: professional_id,
               user_id: client_attrs.user_id
             ) do
          nil ->
            repo.insert(ProfessionalClient.create_changeset(%ProfessionalClient{}, client_attrs))

          existing ->
            repo.update(
              ProfessionalClient.changeset(existing, only_empty(existing, client_attrs))
            )
        end
      end)
      |> Ecto.Multi.insert(:intake, fn %{client: client} ->
        ClientIntake.changeset(
          %ClientIntake{},
          Map.put(intake_attrs, :professional_client_id, client.id)
        )
      end)
      |> Ecto.Multi.run(:notes, fn repo, %{client: client} ->
        notes =
          Enum.map(note_attrs_list, fn attrs ->
            repo.insert!(
              ConsultationNote.create_changeset(
                %ConsultationNote{},
                Map.put(attrs, :professional_client_id, client.id)
              )
            )
          end)

        {:ok, notes}
      end)

    case Repo.transaction(multi) do
      {:ok, %{client: client, notes: notes}} ->
        # One line in the file's access log (D-8) for the whole import.
        Mehungry.Professionals.AccessLog.log_record(client, "csv_imported")
        {:ok, %{client: client, notes_count: length(notes)}}

      {:error, step, reason, changes} ->
        {:error, step, reason, changes}
    end
  end

  # The sheet's values for the fields the existing file leaves empty.
  defp only_empty(existing, attrs) do
    for {key, value} <- attrs,
        key not in [:professional_id, :user_id],
        Map.has_key?(existing, key),
        Map.get(existing, key) in [nil, ""],
        into: %{},
        do: {key, value}
  end

  defp ensure_name(%{full_name: name} = attrs, opts) do
    resolved =
      cond do
        is_binary(name) and String.trim(name) != "" -> name
        is_binary(opts[:full_name]) and String.trim(opts[:full_name]) != "" -> opts[:full_name]
        true -> @default_name
      end

    Map.put(attrs, :full_name, resolved)
  end
end
