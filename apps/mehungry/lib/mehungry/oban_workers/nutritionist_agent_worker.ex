defmodule Mehungry.ObanWorkers.NutritionistAgentWorker do
  @moduledoc """
  Oban worker that runs `NutritionistMealPlanAgent` for a professional + client
  pair — the one path behind both nutritionist surfaces (the client file's
  "AI Assist" and the client calendar's draft). Because the run lives in Oban,
  leaving the page never cancels it.

  `start/1` is the single front door: it checks the nutritionist's
  `"nutritionist_meal_plan"` quota, refuses a second concurrent draft for the same
  client, and enqueues. The worker then generates the plan and stores it as the
  client's **pending draft** (`Mehungry.Professionals.PlanDrafts`) — it does
  **not** touch the client's calendar. The nutritionist reviews the draft and
  approves it onto the calendar (in the existing-meals mode chosen here) or
  discards it. Usage is recorded when a draft with meals is stored.

  Each tool call is broadcast over PubSub so a LiveView can show real-time
  progress without polling.

  PubSub topic: "nutritionist_agent:{professional_id}"
  Events (wrapped in `{:nutritionist_agent, client_id, event}` so a page showing
  one client ignores another client's run):
    {:started, client_name}
    {:step, human_readable_label}
    {:done, summary_text}         — the draft is stored and awaits review
    {:error, message}

  (The module keeps its original name: Oban stores the worker name on every job
  row, so renaming it would orphan in-flight jobs.)
  """

  use Oban.Worker,
    queue: :ai_agents,
    max_attempts: 1,
    unique: [
      period: :infinity,
      keys: [:professional_id, :client_id],
      states: [:available, :scheduled, :executing, :retryable]
    ]

  import Ecto.Query
  require Logger

  alias Mehungry.AI.Agents.{MealPlanCore, NutritionistMealPlanAgent}
  alias Mehungry.AI.MealPlanGenerator
  alias Mehungry.Professionals.PlanDrafts
  alias Mehungry.Repo
  alias Mehungry.Subscriptions

  @feature "nutritionist_meal_plan"

  @tool_labels %{
    "get_client_record" => "Reading client file…",
    "get_assigned_plan" => "Checking the assigned plan…",
    "get_client_summary" => "Reading client profile…",
    "get_recent_meals" => "Checking recent meal history…",
    "get_ratings" => "Reviewing meal ratings…",
    "search_recipes" => "Searching recipe catalog…",
    "search_ingredients" => "Finding whole-food snacks…",
    "list_snack_options" => "Picking seasonal fruit and nuts…",
    "submit_plan" => "Validating the meal plan…"
  }

  @doc "The quota feature key a nutritionist's client drafts are metered under."
  def feature, do: @feature

  @doc """
  Starts a client draft. `params`:

    * `:professional_id`, `:client_id` — required (the client's name is looked
      up when the job runs, so no patient name is stored in the job's args)
    * `:preferences` — the nutritionist's free-text guidance (default `""`)
    * `:start_date` — first day of the plan week (default: this week's Monday)
    * `:mode` — `:fill_gaps` (default) or `:replace_week`
    * `:language` — the nutritionist's workspace language (`"en"` default,
      `"el"`): the draft's summary is written in it (6-K)

  Returns `{:ok, job}`, `{:error, :quota_exceeded}`, `{:error, :already_running}`,
  `{:error, :week_in_past}`, `{:error, :child_needs_target}` (a client under 18
  with no kcal target typed, 8-F), or `{:error, reason}`.
  """
  def start(%{professional_id: professional_id, client_id: client_id} = params) do
    start_date = Map.get(params, :start_date) || NutritionistMealPlanAgent.default_start_date()
    mode = MealPlanGenerator.parse_mode(Map.get(params, :mode))

    with true <- plannable?(start_date) || {:error, :week_in_past},
         # A child is planned only to a target the nutritionist typed (8-F).
         false <-
           Mehungry.Professionals.ClientMealContext.child_without_target?(
             professional_id,
             client_id
           ) && {:error, :child_needs_target},
         # Usage is recorded only when a draft succeeds, so drafts still in
         # flight count against the limit here — otherwise drafts queued for
         # several clients could all pass the check and overshoot it.
         :ok <-
           Subscriptions.check_quota(professional_id, @feature, in_flight_count(professional_id)) do
      %{
        professional_id: professional_id,
        client_id: client_id,
        preferences: Map.get(params, :preferences) || "",
        start_date: Date.to_iso8601(start_date),
        mode: to_string(mode),
        language: language(Map.get(params, :language))
      }
      |> new()
      |> Oban.insert()
      |> case do
        {:ok, %Oban.Job{conflict?: true}} -> {:error, :already_running}
        other -> other
      end
    end
  end

  @impl Oban.Worker
  def timeout(_job), do: :timer.minutes(8)

  @impl Oban.Worker
  def perform(%Oban.Job{
        args:
          %{
            "professional_id" => professional_id,
            "client_id" => client_id,
            "preferences" => preferences
          } = args
      }) do
    # Jobs queued before the name left the args still carry it.
    client_name = args["client_name"] || client_name(professional_id, client_id)

    start_date = parse_start_date(args["start_date"])
    mode = MealPlanGenerator.parse_mode(args["mode"])
    # Jobs queued before 6-K carry no language: English, as they were.
    lang = language(args["language"])
    notify = fn event -> broadcast(professional_id, client_id, event) end

    notify.({:started, client_name})

    on_event = fn
      {:tool_call, name} -> notify.({:step, Map.get(@tool_labels, name, "Working…")})
      {:tool_result, _name, _result} -> :ok
    end

    Logger.info(
      "NutritionistAgentWorker: starting for professional=#{professional_id} client=#{client_id}"
    )

    result =
      try do
        draft(professional_id, client_id, preferences, start_date, mode, on_event, lang)
      rescue
        exception ->
          Logger.error(
            "NutritionistAgentWorker crashed: " <>
              Exception.format(:error, exception, __STACKTRACE__)
          )

          {:error, :crashed}
      catch
        kind, reason ->
          Logger.error(
            "NutritionistAgentWorker crashed: " <>
              Exception.format(kind, reason, __STACKTRACE__)
          )

          {:error, :crashed}
      end

    case result do
      {:ok, summary} ->
        notify.({:done, summary})
        :ok

      {:error, reason} ->
        Logger.warning("NutritionistAgentWorker: draft failed: #{inspect(reason)}")
        notify.({:error, failure_text(reason, professional_id, client_id)})
        {:error, reason}
    end
  end

  # Generate, store as the client's pending draft (the calendar is untouched
  # until the nutritionist approves), then meter the nutritionist — only when
  # the draft has meals.
  defp draft(professional_id, client_id, preferences, start_date, mode, on_event, lang) do
    opts = [on_event: on_event, start_date: start_date, mode: mode, language: lang]
    # A client's past days are never planned — see `plannable?/1`.
    from = NutritionistMealPlanAgent.first_day(start_date)

    with true <- plannable?(start_date) || {:error, :week_in_past},
         {:ok, plan} <-
           NutritionistMealPlanAgent.run(professional_id, client_id, preferences, opts),
         [_ | _] = entries <- upcoming(plan.entries, start_date, from),
         summary = summary_text(plan, length(entries), lang),
         {:ok, _draft} <-
           PlanDrafts.save_pending(%{
             professional_id: professional_id,
             client_id: client_id,
             start_date: start_date,
             mode: mode,
             entries: entries,
             summary: summary
           }) do
      Subscriptions.record_usage(professional_id, @feature)
      {:ok, summary}
    else
      [] -> {:error, :no_meals_created}
      other -> other
    end
  end

  # Entries on days the draft may still fill (from `from` on).
  defp upcoming(entries, start_date, from) do
    Enum.reject(entries, &(Date.compare(Date.add(start_date, &1.day_index - 1), from) == :lt))
  end

  @doc """
  Can a draft still be written for the week starting `start_date`? False once the
  whole week is in the past.
  """
  def plannable?(%Date{} = start_date) do
    Date.compare(Date.add(start_date, 6), Date.utc_today()) != :lt
  end

  @doc """
  Meals already on the client's calendar in the part of the week a draft may
  touch (today onward) — what the page checks before asking fill-gaps vs replace.
  `opts[:planned_by]` counts only that person's untouched meals (a client
  without health-data consent, `Professionals.client_calendar_scope/2`).
  """
  def existing_meal_count(client_id, %Date{} = start_date, opts \\ []) do
    MealPlanGenerator.existing_meal_count(
      client_id,
      start_date,
      NutritionistMealPlanAgent.first_day(start_date),
      opts
    )
  end

  defp summary_text(plan, count, lang) do
    note = if String.trim(plan.rationale) != "", do: plan.rationale, else: plan.summary

    drafted =
      tr(
        lang,
        "#{count} meals drafted — review them, then approve to add them to the client's calendar.",
        "#{count} γεύματα στο προσχέδιο — ελέγξτε τα και εγκρίνετε για να μπουν στο ημερολόγιο του πελάτη."
      )

    String.trim(
      "#{note}\n\n#{drafted}#{calorie_note(plan, lang)}#{excluded_note(plan.avoided, lang)}"
    )
  end

  # The workspace languages a summary is written in (core has no Gettext; the
  # appointment emails use the same two-language approach).
  defp language(lang) when lang in ["el", :el], do: "el"
  defp language(_lang), do: "en"

  defp tr("el", _en, el), do: el
  defp tr(_lang, en, _el), do: en

  # The band the draft was held to, and — honestly — any day it could not bring
  # inside it (a thin catalogue), so the nutritionist knows where to adjust.
  defp calorie_note(%{calorie_band: %{min: min, max: max}} = plan, lang) do
    range =
      tr(
        lang,
        "\nCalorie range per day: #{min}–#{max} kcal.",
        "\nΕύρος θερμίδων ανά ημέρα: #{min}–#{max} kcal."
      )

    case Map.get(plan, :calorie_warnings, []) do
      [] ->
        range

      warnings ->
        days = Enum.map_join(warnings, ", ", &"#{&1.date} (#{&1.total} kcal)")

        range <>
          tr(
            lang,
            " ⚠ Outside the range, adjust by hand: #{days}.",
            " ⚠ Εκτός εύρους, διορθώστε με το χέρι: #{days}."
          )
    end
  end

  defp calorie_note(_plan, _lang), do: ""

  # A draft that could not be built from what the avoid list left over should
  # say so: the nutritionist can then fix a loose intake entry.
  defp failure_text(reason, professional_id, client_id)
       when reason in [:no_plan_submitted, :max_iterations_reached] do
    terms =
      try do
        NutritionistMealPlanAgent.enforced_avoid_terms(professional_id, client_id)
      rescue
        _ -> []
      end

    MealPlanCore.error_message(reason) <> excluded_note(terms)
  end

  defp failure_text(reason, _professional_id, _client_id), do: MealPlanCore.error_message(reason)

  defp excluded_note(terms, lang \\ "en")
  defp excluded_note([], _lang), do: ""

  defp excluded_note(terms, lang) do
    shown = terms |> Enum.take(15) |> Enum.join(", ")
    extra = length(terms) - 15

    more =
      if extra > 0, do: tr(lang, " (+#{extra} more)", " (+#{extra} ακόμη)"), else: ""

    tr(
      lang,
      "\nFoods excluded for this client: #{shown}#{more}.",
      "\nΤρόφιμα που αποκλείονται για τον πελάτη: #{shown}#{more}."
    )
  end

  defp parse_start_date(iso) when is_binary(iso) do
    case Date.from_iso8601(iso) do
      {:ok, date} -> date
      _ -> NutritionistMealPlanAgent.default_start_date()
    end
  end

  defp parse_start_date(_), do: NutritionistMealPlanAgent.default_start_date()

  @doc "PubSub topic for a given professional."
  def topic(professional_id), do: "nutritionist_agent:#{professional_id}"

  @active_states ~w(available scheduled executing retryable)

  @known_failures ~w(no_plan_submitted max_iterations_reached max_tokens_reached
                     no_meals_created replace_failed week_in_past crashed)a

  @doc """
  Is a draft still in flight for this professional+client? Lets a LiveView that
  re-mounts mid-run restore its "running" state instead of flashing the idle
  form (PubSub steps resume once the next tool fires).
  """
  def running?(professional_id, client_id) do
    Repo.exists?(
      from j in Oban.Job,
        where: j.worker == "Mehungry.ObanWorkers.NutritionistAgentWorker",
        where: j.state in @active_states,
        where: fragment("?->>'professional_id' = ?", j.args, ^to_string(professional_id)),
        where: fragment("?->>'client_id' = ?", j.args, ^to_string(client_id))
    )
  end

  @doc """
  The failure message (English) of this client's latest draft run, when it
  failed within the last `within_minutes` and no draft has been stored since —
  else nil. The pages show `status/3` instead, worded in the workspace
  language (7-D); this stays for callers that want the plain text.
  """
  def last_failure(professional_id, client_id, within_minutes \\ 60) do
    case status(professional_id, client_id, within_minutes) do
      {:failed, reason, _ended_at} -> failure_text(reason, professional_id, client_id)
      _ -> nil
    end
  end

  @doc """
  Where this client's latest draft run stands (7-D): `:running`,
  `{:failed, reason, ended_at}` — it failed within `within_minutes` (default a
  day) and no draft has been stored since — or nil.

  Read from the job table, not from the one-off PubSub events, so a page that
  was closed, reloaded or showing another client still knows: the Plan, the
  client file's Planning tab and Today all show it.
  """
  def status(professional_id, client_id, within_minutes \\ 24 * 60) do
    from(j in agent_jobs(professional_id),
      where: fragment("?->>'client_id' = ?", j.args, ^to_string(client_id)),
      order_by: [desc: j.id],
      limit: 1
    )
    |> Repo.one()
    |> classify(professional_id, since(within_minutes))
  end

  @doc """
  The plan week (its Monday) of this client's latest draft run, or nil (10-D:
  a failed draft is shown on its own week only).
  """
  def latest_week(professional_id, client_id) do
    from(j in agent_jobs(professional_id),
      where: fragment("?->>'client_id' = ?", j.args, ^to_string(client_id)),
      order_by: [desc: j.id],
      limit: 1,
      select: fragment("?->>'start_date'", j.args)
    )
    |> Repo.one()
    |> case do
      iso when is_binary(iso) ->
        case Date.from_iso8601(iso) do
          {:ok, d} -> Date.beginning_of_week(d)
          _ -> nil
        end

      _ ->
        nil
    end
  end

  @doc """
  `status/3` for every client of this professional with a run to show:
  `%{client_id => :running | {:failed, reason, ended_at}}` (7-D, Today).
  """
  def run_statuses(professional_id, within_minutes \\ 24 * 60) do
    since = since(within_minutes)

    from(j in agent_jobs(professional_id),
      where: j.state in @active_states or j.inserted_at > ^since,
      order_by: [desc: j.id],
      limit: 200
    )
    |> Repo.all()
    |> Enum.uniq_by(& &1.args["client_id"])
    |> Enum.reduce(%{}, fn job, acc ->
      case {client_id_of(job), classify(job, professional_id, since)} do
        {nil, _} -> acc
        {_, nil} -> acc
        {client_id, status} -> Map.put(acc, client_id, status)
      end
    end)
  end

  defp agent_jobs(professional_id) do
    from j in Oban.Job,
      where: j.worker == "Mehungry.ObanWorkers.NutritionistAgentWorker",
      where: fragment("?->>'professional_id' = ?", j.args, ^to_string(professional_id))
  end

  defp since(minutes), do: DateTime.add(DateTime.utc_now(), -minutes * 60, :second)

  defp classify(nil, _professional_id, _since), do: nil

  defp classify(%Oban.Job{state: state}, _professional_id, _since) when state in @active_states,
    do: :running

  defp classify(%Oban.Job{state: state} = job, professional_id, since)
       when state in ~w(discarded cancelled) do
    with %DateTime{} = ended_at <- job.discarded_at || job.cancelled_at,
         true <- DateTime.compare(ended_at, since) == :gt,
         client_id when is_integer(client_id) <- client_id_of(job),
         false <- PlanDrafts.stored_since?(professional_id, client_id, ended_at) do
      {:failed, failure_reason(job), ended_at}
    else
      _ -> nil
    end
  end

  defp classify(_job, _professional_id, _since), do: nil

  defp client_id_of(%Oban.Job{args: %{"client_id" => id}}) when is_integer(id), do: id

  defp client_id_of(%Oban.Job{args: %{"client_id" => id}}) when is_binary(id) do
    case Integer.parse(id) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp client_id_of(_job), do: nil

  # The reason recorded on the job's last error ("… {:error, :no_plan_submitted}").
  defp failure_reason(%Oban.Job{errors: errors}) do
    text = errors |> List.wrap() |> List.last() |> then(&((&1 && &1["error"]) || ""))
    Enum.find(@known_failures, :unknown, &String.contains?(text, Atom.to_string(&1)))
  end

  @doc "How many of this professional's drafts are queued or running, across clients."
  def in_flight_count(professional_id) do
    Repo.aggregate(
      from(j in Oban.Job,
        where: j.worker == "Mehungry.ObanWorkers.NutritionistAgentWorker",
        where: j.state in @active_states,
        where: fragment("?->>'professional_id' = ?", j.args, ^to_string(professional_id))
      ),
      :count
    )
  end

  defp broadcast(professional_id, client_id, event) do
    Phoenix.PubSub.broadcast(
      Mehungry.PubSub,
      topic(professional_id),
      {:nutritionist_agent, client_id, event}
    )
  end

  @doc "The name on the nutritionist's client file, else the account's, else \"\"."
  def client_name(professional_id, client_id) do
    record = Mehungry.Professionals.get_client_record_by_user(professional_id, client_id)

    case {record && record.full_name, Mehungry.Repo.get(Mehungry.Accounts.User, client_id)} do
      {name, _} when is_binary(name) and name != "" -> name
      {_, %{name: name}} when is_binary(name) and name != "" -> name
      _ -> ""
    end
  end
end
