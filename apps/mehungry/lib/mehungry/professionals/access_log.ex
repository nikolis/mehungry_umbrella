defmodule Mehungry.Professionals.AccessLog do
  @moduledoc """
  The access log of a client file (outside review D-8): which account opened,
  changed or exported the file a nutritionist keeps about a client, and when.

    * `log/4`, `log_record/3`, `log_many/3` — the writes. They **never fail the
      caller**: they always return `:ok`, and a row that cannot be written is
      dropped with a warning that names the action only.
    * `list/3` — a page of one file's log for its nutritionist, newest first.
    * `purge_expired/1` — the retention sweep (24 months), run daily by
      `Mehungry.ObanWorkers.ClientAccessLogPurgeWorker`.

  What a row holds is in `Mehungry.Professionals.ClientAccessEvent`: never a
  health value, a condition, a field name or an answer.

  Opening a page (`ClientAccessEvent.open_actions/0`) is recorded **once per
  actor, file, kind of page and clock hour** — a unique index on the hour and
  `ON CONFLICT DO NOTHING`, so a second mount or a reload adds nothing.

  The actor defaults to the file's nutritionist: every nutritionist-side write
  is made by the owner today. A client-side caller passes `actor_id:`.

  Every read is scoped by nutritionist **and** client.
  """

  import Ecto.Query

  require Logger

  alias Mehungry.Professionals.{ClientAccessEvent, ProfessionalClient}
  alias Mehungry.Repo

  @default_limit 30
  @max_limit 100
  @retention_months 24

  @doc "How many months a row is kept."
  def retention_months, do: @retention_months

  # ── writing ────────────────────────────────────────────────────────────────────

  @doc """
  Records `action` on the file `professional_id` keeps about `client_id`.
  Options: `:actor_id` (default: the nutritionist), `:record_id` (the file,
  when there is one), `:details` (`%{"on" => date}` or `%{"week" => date}`).
  Always `:ok`.
  """
  def log(professional_id, client_id, action, opts \\ []) do
    actor_id = Keyword.get(opts, :actor_id) || professional_id
    action = to_string(action)

    attrs = %{
      professional_id: professional_id,
      client_id: client_id,
      professional_client_id: Keyword.get(opts, :record_id),
      actor_id: actor_id,
      actor_role: actor_role(actor_id, professional_id, client_id),
      action: action,
      details: Keyword.get(opts, :details) || %{},
      bucket: bucket(action)
    }

    safely(action, fn ->
      changeset = ClientAccessEvent.changeset(%ClientAccessEvent{}, attrs)

      if changeset.valid? do
        # Inside a caller's transaction a failed insert must not abort it
        # (a savepoint exists only inside a transaction).
        mode = if Repo.in_transaction?(), do: [mode: :savepoint], else: []

        case Repo.insert(changeset, [on_conflict: :nothing] ++ mode) do
          {:ok, _event} -> :ok
          {:error, _changeset} -> Logger.warning("client access log: #{action} not written")
        end
      else
        Logger.warning("client access log: #{action} not written (invalid)")
      end
    end)
  end

  @doc """
  `log/4` for a file: a `%ProfessionalClient{}` or its id. A file with no
  client account, or an id that is no file, is skipped. Always `:ok`.
  """
  def log_record(record_or_id, action, opts \\ [])

  def log_record(
        %ProfessionalClient{id: id, professional_id: professional_id, user_id: user_id},
        action,
        opts
      ) do
    log_file({professional_id, user_id}, id, action, opts)
  end

  def log_record(record_id, action, opts) when is_integer(record_id) do
    safely(action, fn ->
      from(c in ProfessionalClient,
        where: c.id == ^record_id,
        select: {c.professional_id, c.user_id}
      )
      |> Repo.one()
      |> log_file(record_id, action, opts)
    end)
  end

  def log_record(_record, _action, _opts), do: :ok

  defp log_file({professional_id, user_id}, record_id, action, opts)
       when is_integer(professional_id) and is_integer(user_id) do
    log(professional_id, user_id, action, Keyword.put_new(opts, :record_id, record_id))
  end

  defp log_file(_owner, _record_id, _action, _opts), do: :ok

  @doc """
  One row of `action` for each `{client_id, record_id | nil}` of
  `professional_id`, in one insert (the client-list export). Always `:ok`.
  """
  def log_many(professional_id, clients, action) when is_list(clients) do
    action = to_string(action)

    safely(action, fn ->
      if action in ClientAccessEvent.actions() and clients != [] do
        now = DateTime.utc_now() |> DateTime.truncate(:second)

        rows =
          for {client_id, record_id} <- clients, is_integer(client_id) do
            %{
              professional_id: professional_id,
              client_id: client_id,
              professional_client_id: record_id,
              actor_id: professional_id,
              actor_role: "professional",
              action: action,
              details: %{},
              bucket: bucket(action, now),
              inserted_at: now
            }
          end

        Repo.insert_all(ClientAccessEvent, rows, on_conflict: :nothing)
      end
    end)
  end

  # The log never fails the caller: whatever goes wrong is dropped here.
  defp safely(action, fun) do
    fun.()
    :ok
  rescue
    error ->
      Logger.warning("client access log: #{action} not written (#{inspect(error.__struct__)})")
      :ok
  catch
    kind, _reason ->
      Logger.warning("client access log: #{action} not written (#{kind})")
      :ok
  end

  defp actor_role(actor_id, professional_id, _client_id) when actor_id == professional_id,
    do: "professional"

  defp actor_role(actor_id, _professional_id, client_id) when actor_id == client_id, do: "client"
  defp actor_role(_actor_id, _professional_id, _client_id), do: "other"

  defp bucket(action, now \\ DateTime.utc_now()) do
    if action in ClientAccessEvent.open_actions(),
      do: %{now | minute: 0, second: 0, microsecond: {0, 0}}
  end

  # ── reading ────────────────────────────────────────────────────────────────────

  @doc """
  A page of the log of the file `professional_id` keeps about `client_id`,
  newest first: `%{entries: [%ClientAccessEvent{}], more?: boolean,
  next_cursor: id | nil}`. Options: `:cursor` (the `next_cursor` of the page
  before) and `:limit` (default 30, 1..100).
  """
  def list(professional_id, client_id, opts \\ [])

  def list(professional_id, client_id, opts)
      when is_integer(professional_id) and is_integer(client_id) do
    limit = opts |> Keyword.get(:limit, @default_limit) |> clamp_limit()

    query =
      from(e in ClientAccessEvent,
        where: e.professional_id == ^professional_id and e.client_id == ^client_id,
        order_by: [desc: e.id],
        limit: ^(limit + 1)
      )

    query =
      case Keyword.get(opts, :cursor) do
        cursor when is_integer(cursor) -> where(query, [e], e.id < ^cursor)
        _ -> query
      end

    {entries, rest} = query |> Repo.all() |> Enum.split(limit)

    %{
      entries: entries,
      more?: rest != [],
      next_cursor: entries |> List.last() |> then(&(&1 && &1.id))
    }
  end

  def list(_professional_id, _client_id, _opts),
    do: %{entries: [], more?: false, next_cursor: nil}

  defp clamp_limit(limit) when is_integer(limit), do: limit |> max(1) |> min(@max_limit)
  defp clamp_limit(_limit), do: @default_limit

  # ── retention ──────────────────────────────────────────────────────────────────

  @doc "Deletes rows older than 24 months; returns how many."
  def purge_expired(now \\ DateTime.utc_now()) do
    {count, _} =
      Repo.delete_all(
        from(e in ClientAccessEvent,
          where: e.inserted_at < datetime_add(^now, ^(-@retention_months), "month")
        )
      )

    count
  end
end
