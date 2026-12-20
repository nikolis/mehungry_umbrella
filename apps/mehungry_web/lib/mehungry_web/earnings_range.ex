defmodule MehungryWeb.EarningsRange do
  @moduledoc """
  The period the Earnings page and its CSV export cover (outside review C-2,
  C-3), resolved in one place so the page and the file can never disagree.

  A period is a preset (`range=week | month | all`) or two dates
  (`from=2026-11-01&to=2026-11-30`). Days are the practice's days: a period
  runs from local `00:00:00` of its first day to local `23:59:59` of its last,
  in the practice timezone, converted to the UTC the payments are stored in.
  With no timezone set the practice is taken to be on UTC. Anything missing or
  unreadable falls back to this month.
  """

  alias Mehungry.Time, as: T

  @type t :: %{
          key: String.t(),
          range: :all | {NaiveDateTime.t(), NaiveDateTime.t()},
          from: Date.t() | nil,
          to: Date.t() | nil
        }

  @doc "Resolve request / event params into a period."
  @spec resolve(map(), String.t() | nil) :: t()
  def resolve(params, tz) when is_map(params) do
    today = T.local_today(tz)

    case params do
      %{"range" => "all"} ->
        %{key: "all", range: :all, from: nil, to: nil}

      %{"range" => "week"} ->
        build("week", Date.beginning_of_week(today, :monday), today, tz)

      %{"range" => "month"} ->
        build("month", Date.beginning_of_month(today), today, tz)

      %{"from" => from, "to" => to} ->
        with {:ok, from} <- parse(from), {:ok, to} <- parse(to) do
          custom(from, to, tz)
        else
          _ -> resolve(%{"range" => "month"}, tz)
        end

      _ ->
        resolve(%{"range" => "month"}, tz)
    end
  end

  @doc "A period between two dates (swapped when given the wrong way round)."
  @spec custom(Date.t(), Date.t(), String.t() | nil) :: t()
  def custom(%Date{} = from, %Date{} = to, tz) do
    {from, to} = if Date.compare(from, to) == :gt, do: {to, from}, else: {from, to}
    build("custom", from, to, tz)
  end

  @doc "Daily bars for a period of up to 62 days, monthly bars beyond (and for all time)."
  def granularity(%{range: :all}), do: :month

  def granularity(%{from: %Date{} = from, to: %Date{} = to}),
    do: if(Date.diff(to, from) <= 62, do: :day, else: :month)

  @doc "The query params that reproduce a resolved period (the CSV link is built from this)."
  def query(%{key: key}) when key in ~w(all week month), do: %{"range" => key}

  def query(%{from: %Date{} = from, to: %Date{} = to}),
    do: %{"from" => Date.to_iso8601(from), "to" => Date.to_iso8601(to)}

  defp build(key, from, to, tz) do
    %{
      key: key,
      range:
        {T.to_utc(NaiveDateTime.new!(from, ~T[00:00:00]), tz),
         T.to_utc(NaiveDateTime.new!(to, ~T[23:59:59]), tz)},
      from: from,
      to: to
    }
  end

  # A typed year such as 0202 is a slip, not a period.
  defp parse(text) when is_binary(text) do
    case Date.from_iso8601(String.trim(text)) do
      {:ok, %Date{year: year} = date} when year in 2000..2100 -> {:ok, date}
      _ -> :error
    end
  end

  defp parse(_), do: :error
end
