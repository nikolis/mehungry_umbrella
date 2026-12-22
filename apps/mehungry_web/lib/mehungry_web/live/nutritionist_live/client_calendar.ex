defmodule MehungryWeb.NutritionistLive.ClientCalendar do
  use MehungryWeb, :live_view
  use ViewportHelpers

  alias Mehungry.Professionals
  alias Mehungry.Accounts
  alias Mehungry.History
  alias Mehungry.History.UserMeal
  alias Mehungry.History.MealGroups
  alias Mehungry.NutrientUtils
  alias Mehungry.Professionals.DayMicronutrients
  alias Mehungry.Food
  alias Mehungry.Food.MacroAdapter
  alias Mehungry.AI.MealPlanGenerator
  alias Mehungry.AI.Agents.MealPlanCore
  alias Mehungry.ObanWorkers.NutritionistAgentWorker
  alias MehungryWeb.NutritionistLive.{AiDraftStatus, PlanDraftReview}
  alias Mehungry.Professionals.PlanDrafts

  # A `:meals_changed` this soon after a week load is the echo of this page's
  # own save (it reloads, then broadcasts), not news.
  @echo_window_ms 1_000

  @impl true
  def mount(%{"id" => client_id_str} = _params, _session, socket) do
    professional_id = socket.assigns.current_user.id
    client_id = String.to_integer(client_id_str)

    case Professionals.get_assignment(professional_id, client_id) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, gettext("Client not found."))
         |> redirect(to: "/nutritionist/clients")}

      _assignment ->
        # The file's access log (D-8); once per clock hour.
        Professionals.log_client_access(professional_id, client_id, "opened")

        client = Accounts.get_user!(client_id)

        # The calorie target driving the editor's totals-vs-target colouring:
        # the nutritionist's prescribed target, else the intake TDEE, else the
        # client's own profile target — the same precedence the AI draft plans to.
        calorie_target = Professionals.client_calorie_target(professional_id, client_id)
        record = Professionals.get_client_record_by_user(professional_id, client_id)

        socket = assign_device_kind(socket)

        # The draft runs as an Oban job (it outlives this page) and reports on the
        # professional's topic; a run already in flight is picked up again here.
        if connected?(socket) do
          Phoenix.PubSub.subscribe(
            Mehungry.PubSub,
            NutritionistAgentWorker.topic(professional_id)
          )

          # A meal the client (or anyone) changes elsewhere reloads the week:
          # the week stays loaded across dialogs and patches (`ensure_week/1`).
          Phoenix.PubSub.subscribe(Mehungry.PubSub, History.meals_topic(client_id))

          Process.send_after(self(), :ai_liveness, 15_000)
        end

        # Where this client's latest AI draft run stands — drafting, or failed
        # and why — read from the job table, so a run that ended while the page
        # was closed is still reported (7-D).
        ai_status = AiDraftStatus.load(professional_id, client_id)
        ai_running? = match?(%{state: :running}, ai_status)

        {:ok,
         socket
         |> assign(:client, client)
         # How a plan reaches this client: app (+ email), or PDF only (8-E).
         |> assign(:reach, PlanDrafts.client_reach(client))
         |> assign(:send_preview, nil)
         |> assign(:client_name, MehungryWeb.ClientNames.name(client, record))
         |> assign(:client_id, client_id)
         # The client file, and the weight its protein limit counts on; both
         # re-read with each week load, so limits or food notes changed on the
         # file in another tab apply on the next week (`load_week/2`).
         |> assign(:client_record, record)
         |> assign(:limit_weight, limit_weight(record))
         # The viewed week is loaded by handle_params (`ensure_week/1`), once
         # per week: `loaded_week` is the Monday whose meals are in `user_meals`.
         |> assign(:user_meals, [])
         |> assign(:loaded_week, nil)
         |> assign(:allergen_hits, [])
         |> assign(:soft_avoid_hits, [])
         # The templates "Apply template" offers (5-J).
         |> assign(
           :plan_options,
           MehungryWeb.NutritionistLive.PlanTemplates.options(professional_id)
         )
         |> assign(:particular_date, nil)
         # The daily reference the Plan's vitamins & minerals are compared with
         # (EFSA by sex/age/pregnancy; NRV; none for a child), and the day whose
         # list is open (nil: closed).
         |> assign(:micro_ref, DayMicronutrients.reference_for_client(professional_id, client_id))
         |> assign(:micros_date, nil)
         |> assign(:delivery, nil)
         |> assign(:calendar_view, "week_view")
         |> assign(:calorie_target, calorie_target)
         # What the grid shows (8-H): the range, as on the client file and the
         # draft review — never the single aim.
         |> assign(:calorie_band, Professionals.client_calorie_band(professional_id, client_id))
         # The nutritionist's macro targets for this client (C-8), or nil.
         |> assign(:macro_targets, Professionals.client_macro_targets(professional_id, client_id))
         # The client's daily exchanges, edited here (8-H: their one home).
         |> assign(:exchange_plan, (record && record.exchange_plan) || %{})
         |> assign(:exchange_meals, (record && record.exchange_meals) || %{})
         |> assign(:exchange_saved?, false)
         |> assign(:exchanges_open?, false)
         |> assign(:pending_meal_type, nil)
         |> assign(:ai_plan_generating, ai_running?)
         |> assign(:ai_status, ai_status)
         |> assign(:ai_panel_open, false)
         |> assign(:week_open?, true)
         |> assign(:ai_plan_pending, nil)
         |> assign(:ai_plan_result, nil)
         |> assign(:ai_brief, nil)
         # AI drafts follow the client's dietary phase (P2-05); shown in the AI panel.
         |> assign(
           :dietary_phase,
           case record do
             %{dietary_phase: phase} -> phase
             _ -> nil
           end
         )
         |> assign(:ai_quota_exceeded, false)
         |> assign(:child_ids, [])
         # The recipe being adapted to the client's macros (Food.MacroAdapter):
         # %{recipe, context} with context {:draft, draft_id, index, recipe_id}
         # or {:meal, user_meal_id, recipe_id}; nil when the panel is closed.
         |> assign(:adapting, nil)
         # Copy day / copy last week: %{from, to, days, step} where step is
         # :pick (choose the target day) or :mode (fill gaps or replace); nil
         # when no copy is under way.
         |> assign(:copying, nil)
         |> assign(:template_preview, nil)
         # Without the client's health-data consent only the meals this
         # nutritionist planned and the client never changed are shown or
         # touched; re-read with every week load (`load_week/2`).
         |> assign(
           :calendar_scope,
           Professionals.client_calendar_scope(professional_id, client_id)
         )
         |> assign(:consent_requested?, false)
         |> assign(:add_days, nil)
         |> assign(:read_only, false)
         |> PlanDraftReview.assign_draft()
         |> then(&assign(&1, :page_title, calendar_title(&1.assigns.client_name)))}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket
     |> assign_brief(params["brief"])
     # `?exchanges=1` opens the exchange editor (links from the client file).
     |> then(&if(params["exchanges"], do: assign(&1, :exchanges_open?, true), else: &1))
     |> apply_action(socket.assigns.live_action, params)}
  end

  # A research note sent here with "Use in the plan" (P2-10, 5-J): it opens the
  # AI panel with the note as the brief, to be put in the nutritionist's words.
  defp assign_brief(socket, brief) when is_binary(brief) and brief != "",
    do: assign(socket, :ai_brief, String.slice(brief, 0, 1000))

  defp assign_brief(socket, _brief), do: socket

  # With an AI draft waiting for review, open on the draft's week so the
  # calendar below the review shows the days it would fill (P1-09).
  defp apply_action(socket, :index, _params) do
    socket = assign(socket, :page_title, calendar_title(socket.assigns.client_name))

    case socket.assigns[:plan_draft] do
      %{start_date: %Date{} = start} ->
        if Date.beginning_of_week(start) == Date.beginning_of_week(Date.utc_today()),
          do: ensure_week(socket),
          else:
            push_patch(socket,
              to:
                "/nutritionist/clients/#{socket.assigns.client_id}/plan/#{Date.to_iso8601(start)}"
            )

      _ ->
        ensure_week(socket)
    end
  end

  defp apply_action(socket, :particular, %{"date" => date}) do
    # Week navigation patches here: load the week if it is not the one shown
    # (a save reloads it itself before patching back, so that is not redone).
    socket
    |> assign(:particular_date, date)
    |> assign(:page_title, calendar_title(socket.assigns.client_name))
    |> ensure_week()
  end

  defp apply_action(socket, :new, %{"date" => start_date, "title" => title}) do
    if past_date?(start_date) do
      deny_past_date(socket)
    else
      socket
      |> ensure_week()
      |> assign(:page_title, gettext("Create Meal"))
      |> assign(:read_only, false)
      |> assign(:user_meal, struct(UserMeal))
      |> assign(:title, title)
      |> assign(:dates, %{start: start_date})
    end
  end

  # "Add to Lunch on several days": the meal dialog with a fixed slot and a
  # day picker. The slot is in the URL so a reload keeps it.
  defp apply_action(socket, :add_days, %{"date" => date, "meal_type" => meal_type}) do
    with {:ok, day} <- Date.from_iso8601(date),
         true <- meal_type != "" and History.MealType.valid?(meal_type) do
      week = Date.beginning_of_week(day)
      days = Enum.map(0..6, &Date.add(week, &1))
      open = Enum.reject(days, &(Date.compare(&1, Date.utc_today()) == :lt))

      if open == [] do
        deny_past_date(socket)
      else
        # The week first: the day picker and the per-week checks read it.
        socket =
          socket
          |> assign(:particular_date, Date.to_iso8601(week))
          |> ensure_week()

        socket
        |> assign(:page_title, gettext("Add to several days"))
        |> assign(:read_only, false)
        |> assign(:user_meal, struct(UserMeal))
        |> assign(:title, History.MealType.label(meal_type))
        |> assign(:pending_meal_type, meal_type)
        |> assign(:dates, %{start: Date.to_iso8601(hd(open))})
        |> assign(:add_days, %{
          meal_type: meal_type,
          days: days,
          open: open,
          taken: taken_days(socket.assigns.user_meals, meal_type)
        })
      end
    else
      _ ->
        socket
        |> put_flash(:error, gettext("Meal not found."))
        |> push_patch(to: "/nutritionist/clients/#{socket.assigns.client_id}/plan")
    end
  end

  # A group ("Chicken Salad, Lunch, Mon Wed Fri"): the days mode of the meal
  # dialog, filled with the group's meal and days. The only way to change it.
  defp apply_action(socket, :edit_group, %{"group_id" => group_id}) do
    client_id = socket.assigns.client_id

    group = MealGroups.get(client_id, group_id)

    case group && Professionals.client_meal_visible?(fresh_scope(socket), group.template) do
      falsy when falsy in [nil, false] ->
        socket
        |> put_flash(:error, gettext("Meal not found."))
        |> push_patch(to: "/nutritionist/clients/#{client_id}/plan")

      true ->
        week = Date.beginning_of_week(hd(group.dates))
        days = Enum.map(0..6, &Date.add(week, &1))

        open =
          Enum.reject(
            days,
            &(Date.compare(&1, Date.utc_today()) == :lt or MapSet.member?(group.locked, &1))
          )

        socket =
          socket
          |> assign(:particular_date, Date.to_iso8601(week))
          |> ensure_week()

        socket
        |> assign(:page_title, gettext("Edit group"))
        |> assign(:read_only, false)
        |> assign(:user_meal, group.template)
        |> assign(:title, group.template.title)
        |> assign(:pending_meal_type, group.meal_type)
        |> assign(:dates, %{start: group.template.start_dt, end: group.template.end_dt})
        |> assign(:add_days, %{
          meal_type: group.meal_type,
          days: days,
          open: open,
          taken:
            socket.assigns.user_meals
            |> taken_days(group.meal_type)
            |> MapSet.difference(MapSet.new(group.dates)),
          group: %{id: group.id, locked: group.locked},
          selected: Enum.reject(group.dates, &MapSet.member?(group.locked, &1))
        })
    end
  end

  defp apply_action(socket, :edit, %{"meal_id" => meal_id}) do
    # Scoped to the assigned client, and a missing meal (deleted, or a stale
    # link) is a flash, not a crash.
    user_meal = find_client_meal(socket, meal_id)

    cond do
      is_nil(user_meal) ->
        socket
        |> put_flash(:error, gettext("Meal not found."))
        |> push_patch(to: "/nutritionist/clients/#{socket.assigns.client_id}/plan")

      user_meal.meal_group_id && not past_date?(user_meal.start_dt) ->
        # A day of a group is changed only through its group.
        push_patch(socket,
          to:
            "/nutritionist/clients/#{socket.assigns.client_id}/plan/group/#{user_meal.meal_group_id}"
        )

      true ->
        # A past day's meal opens read-only: the nutritionist can see what
        # was planned, but past days are never rewritten.
        socket
        |> ensure_week()
        |> assign(:page_title, gettext("Edit Meal"))
        |> assign(:read_only, past_date?(user_meal.start_dt))
        |> assign(:user_meal, user_meal)
        |> assign(:title, user_meal.title)
        |> assign(:dates, %{start: user_meal.start_dt, end: user_meal.end_dt})
    end
  end

  # Meals can only be assigned or edited from today forward; past dates are
  # read-only. Both the widget's add/edit affordances route through the `:new`
  # and `:edit` actions, so guarding here covers every entry point (including
  # direct URL navigation).
  # The meal dialog's component id: one per open meal / new meal / group, so
  # each opens fresh.
  defp form_id(:edit_group, _meal, %{group: %{id: id}}), do: "group-" <> id
  defp form_id(:add_days, _meal, _add_days), do: :add_days
  defp form_id(_action, %{id: id}, _add_days) when not is_nil(id), do: id
  defp form_id(_action, _meal, _add_days), do: :new

  # Days of the loaded week that already have a meal in `meal_type` (marked in
  # the day picker: the new item goes alongside, nothing is replaced).
  defp taken_days(user_meals, meal_type) do
    user_meals
    |> Enum.filter(&(&1.meal_type == meal_type))
    |> MapSet.new(&NaiveDateTime.to_date(&1.start_dt))
  end

  defp past_date?(%NaiveDateTime{} = dt),
    do: Date.compare(NaiveDateTime.to_date(dt), Date.utc_today()) == :lt

  defp past_date?(date) when is_binary(date) do
    case Date.from_iso8601(date) do
      {:ok, d} -> Date.compare(d, Date.utc_today()) == :lt
      _ -> false
    end
  end

  defp deny_past_date(socket) do
    socket
    |> put_flash(
      :error,
      gettext("You can't assign meals on a past date — pick today or a future day.")
    )
    |> push_patch(to: "/nutritionist/clients/#{socket.assigns.client_id}/plan")
  end

  @impl true
  def handle_info({:initial_modal, %{"date" => start_date, "title" => title}}, socket) do
    client_id = socket.assigns.client_id

    {:noreply,
     push_patch(socket, to: "/nutritionist/clients/#{client_id}/plan/#{start_date}/#{title}")}
  end

  # The meal dialog (`CalendarLive.MealFormComponent`) saved a new or edited
  # meal: reload the week, tell the client's open apps, close the dialog on the
  # viewed week.
  @impl true
  # Added to several days: say where.
  def handle_info({:meal_saved, %{added: message}}, socket) do
    {:noreply,
     socket
     |> reload_meals()
     |> put_flash(:info, message)
     |> push_patch(to: week_path(socket), replace: true)}
  end

  def handle_info({:meal_saved, _info}, socket) do
    client_id = socket.assigns.client_id
    History.broadcast_meals_changed(client_id)

    {:noreply,
     socket
     |> reload_meals()
     |> put_flash(:info, gettext("Meal saved."))
     |> push_patch(to: week_path(socket), replace: true)}
  end

  # "Adapt to macros" in the meal dialog: the meal is saved, now adapt the
  # chosen recipe (finishing or closing the adapter returns to the meal).
  def handle_info({:meal_saved_then_adapt, %{meal_id: meal_id, recipe_id: recipe_id}}, socket) do
    History.broadcast_meals_changed(socket.assigns.client_id)

    {:noreply,
     socket
     |> reload_meals()
     |> open_adapter(meal_id, recipe_id)}
  end

  @impl true
  def handle_info({:particular_date, %{"date" => date}}, socket) do
    client_id = socket.assigns.client_id
    {:noreply, push_patch(socket, to: "/nutritionist/clients/#{client_id}/plan/#{date}")}
  end

  # The client's meals changed somewhere (their app, another tab, a draft
  # approved). This page's own saves reload the week and then broadcast, so a
  # message arriving right after a load is that echo and is skipped.
  @impl true
  def handle_info({:meals_changed, client_id}, %{assigns: %{client_id: client_id}} = socket) do
    loaded_at = socket.assigns[:week_loaded_at]

    if loaded_at && System.monotonic_time(:millisecond) - loaded_at < @echo_window_ms,
      do: {:noreply, socket},
      else: {:noreply, reload_meals(socket)}
  end

  def handle_info({:meals_changed, _other_client}, socket), do: {:noreply, socket}

  # ── AI draft progress (NutritionistAgentWorker → PubSub) ─────────────────────
  # The topic is per professional, so only this client's run is acted on.
  @impl true
  def handle_info({:nutritionist_agent, client_id, event}, socket) do
    if client_id == socket.assigns.client_id do
      {:noreply, handle_ai_event(socket, event)}
    else
      {:noreply, socket}
    end
  end

  # A draft that is hard-killed (the worker's timeout, a deploy) broadcasts
  # nothing, so while one is shown as running the Oban job is re-checked. A dead
  # job is confirmed once more a moment later — its own {:done, _}/{:error, _}
  # may still be in flight — before the page gives up on it.
  # The adapted copy is saved (owned by the client): point the drafted item or
  # the calendar meal at it.
  def handle_info({MehungryWeb.MacroAdapterComponent, :saved, copy, context}, socket) do
    pro_id = socket.assigns.current_user.id
    client_id = socket.assigns.client_id
    socket = assign(socket, :adapting, nil)

    result =
      case context do
        {:draft, draft_id, index, old_recipe_id} ->
          case PlanDrafts.get_pending_for(pro_id, draft_id) do
            %{client_id: ^client_id} = draft ->
              PlanDrafts.replace_recipe(draft, index, old_recipe_id, copy.id)

            _ ->
              {:error, :not_found}
          end

        {:meal, meal_id, old_recipe_id} ->
          with %UserMeal{} <- find_client_meal(socket, meal_id) || {:error, :not_found},
               {:ok, _} = ok <-
                 History.replace_meal_recipe(client_id, meal_id, old_recipe_id, copy.id) do
            # Re-adapting an adapted meal: the copy it replaced is unused now.
            Food.delete_unused_meal_copies([old_recipe_id], client_id)
            ok
          end
      end

    case result do
      {:ok, _} ->
        # A drafted item changes only the draft (and its vitamins & minerals);
        # a calendar meal changes the week.
        socket =
          case context do
            {:draft, _, _, _} -> socket |> PlanDraftReview.assign_draft() |> assign_micro_days()
            _ -> reload_meals(socket)
          end

        {:noreply,
         socket
         |> put_flash(:info, gettext("“%{title}” is now used for this meal.", title: copy.title))
         |> back_to_meal(context)}

      _ ->
        # The meal or draft is gone (or no longer pending): the copy exists for
        # it alone (`meal_only`), so it is removed rather than left unseen.
        Food.delete_recipe(copy.id)

        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("The meal changed in the meantime, so the adapted recipe was not used.")
         )}
    end
  end

  def handle_info(:ai_status_refresh, socket) do
    status = AiDraftStatus.load(socket.assigns.current_user.id, socket.assigns.client_id)
    # Until the job row says why, keep the generic failure.
    {:noreply, if(status, do: assign(socket, :ai_status, status), else: socket)}
  end

  def handle_info(:ai_liveness, socket) do
    Process.send_after(self(), :ai_liveness, 15_000)
    if ai_draft_dead?(socket), do: Process.send_after(self(), :ai_liveness_confirm, 3_000)
    {:noreply, socket}
  end

  def handle_info(:ai_liveness_confirm, socket) do
    if ai_draft_dead?(socket) do
      {:noreply, handle_ai_event(socket, {:error, MealPlanCore.error_message(:crashed)})}
    else
      {:noreply, socket}
    end
  end

  defp ai_draft_dead?(socket) do
    socket.assigns.ai_plan_generating and
      not NutritionistAgentWorker.running?(
        socket.assigns.current_user.id,
        socket.assigns.client_id
      )
  end

  defp handle_ai_event(socket, {:started, _client_name}),
    do:
      assign(socket, ai_plan_generating: true, ai_plan_result: nil, ai_status: %{state: :running})

  defp handle_ai_event(socket, {:step, _label}), do: socket

  # The draft is stored for review (not on the calendar yet): show it.
  defp handle_ai_event(socket, {:done, _summary}) do
    socket
    |> assign(:ai_plan_generating, false)
    |> assign(:ai_plan_result, nil)
    |> assign(:ai_status, nil)
    |> PlanDraftReview.assign_draft()
  end

  # The event's text is the worker's English one; the banner says it in the
  # workspace language, from why the job failed — read a moment later, once
  # the job row records it (7-D).
  defp handle_ai_event(socket, {:error, _message}) do
    Process.send_after(self(), :ai_status_refresh, 1_500)

    socket
    |> assign(:ai_plan_generating, false)
    |> assign(:ai_status, AiDraftStatus.failed_now())
  end

  @impl true
  def handle_event("delete_user_meal", %{"id" => id}, socket) do
    client_id = socket.assigns.client_id

    try do
      # A plain row: the guard reads its owner, day and group, nothing else.
      meal = Mehungry.Repo.get!(UserMeal, String.to_integer(id))

      cond do
        meal.user_id != client_id ->
          {:noreply, put_flash(socket, :error, gettext("Not authorized."))}

        not Professionals.client_meal_visible?(fresh_scope(socket), meal) ->
          {:noreply, put_flash(socket, :error, gettext("Meal not found."))}

        past_date?(meal.start_dt) ->
          {:noreply, deny_past_date(socket)}

        meal.meal_group_id ->
          {:noreply,
           put_flash(
             socket,
             :error,
             gettext("This meal is part of a group — change it through the group.")
           )}

        true ->
          History.delete_user_meal(meal)
          History.broadcast_meals_changed(client_id)

          # Close the dialog too: it would otherwise keep showing the deleted
          # meal, and saving it then crashes on the missing row.
          {:noreply,
           socket
           |> reload_meals()
           |> put_flash(:info, gettext("Meal deleted."))
           |> push_patch(to: week_path(socket), replace: true)}
      end
    rescue
      Ecto.NoResultsError -> {:noreply, put_flash(socket, :error, gettext("Meal not found."))}
    end
  end

  # Review of the stored AI draft: remove a meal, approve onto the calendar, or
  # discard. Approving changes the calendar, so the viewed week is reloaded.
  @impl true
  def handle_event(event, params, socket)
      when event in ["draft_remove_entry", "draft_undo_remove", "draft_approve", "draft_discard"] do
    case PlanDraftReview.handle_event(event, params, socket) do
      {socket, :approved} ->
        {:noreply, reload_meals(socket)}

      {socket, _} ->
        {:noreply, socket}
    end
  end

  # Adapt a drafted recipe to the client's macros (a button on the draft review).
  @impl true
  def handle_event(
        "draft_adapt_item",
        %{"id" => id, "index" => index, "recipe" => recipe},
        socket
      ) do
    with {draft_id, ""} <- Integer.parse(id),
         {index, ""} <- Integer.parse(index),
         {recipe_id, ""} <- Integer.parse(recipe),
         %{} = draft <- PlanDrafts.get_pending_for(socket.assigns.current_user.id, draft_id),
         true <- draft.client_id == socket.assigns.client_id,
         %{} = entry <- draft |> PlanDrafts.entries() |> Enum.at(index),
         # Only a recipe that is in this drafted meal (the id comes from the client).
         %{} = item <-
           Enum.find(Map.get(entry, :items, []), &(Map.get(&1, :recipe_id) == recipe_id)),
         %{} = recipe <- Mehungry.Repo.get(Mehungry.Food.Recipe, recipe_id),
         true <- may_adapt?(recipe, socket) do
      portions = Map.get(item, :servings)

      {:noreply,
       assign(
         socket,
         :adapting,
         adapting(
           recipe,
           {:draft, draft_id, index, recipe_id},
           socket,
           entry[:meal_type],
           portions
         )
       )}
    else
      _ ->
        {:noreply, put_flash(socket, :error, gettext("This draft is no longer awaiting review."))}
    end
  end

  # "Copy last week": the previous week onto this one. Past days are
  # read-only, so only the days from today on are filled.
  @impl true
  # "Apply template": the chosen template's days and what it would replace,
  # before Apply (6-C).
  def handle_event("preview_template", %{"assign" => params}, socket) do
    {:noreply, assign(socket, :template_preview, template_preview(socket, params))}
  end

  # Daily exchanges (worklist Phase 4, here since 8-H): totals follow the
  # inputs as typed; saving stores them on the client file (made if needed).
  def handle_event("toggle_exchanges", _params, socket),
    do: {:noreply, update(socket, :exchanges_open?, &(not &1))}

  def handle_event("preview_exchange_plan", %{"exchange" => params}, socket) do
    {plan, meals} = Mehungry.Food.Exchanges.normalize_split(params)

    {:noreply,
     socket
     |> assign(:exchange_plan, plan)
     |> assign(:exchange_meals, meals)
     |> assign(:exchange_saved?, false)}
  end

  def handle_event("save_exchange_plan", %{"exchange" => params}, socket) do
    professional_id = socket.assigns.current_user.id

    with {:ok, record} <-
           Professionals.ensure_client_record(professional_id, socket.assigns.client),
         {:ok, record} <- Professionals.set_exchange_plan(record, params) do
      {:noreply,
       socket
       |> assign(:client_record, record)
       |> assign(:exchange_plan, record.exchange_plan)
       |> assign(:exchange_meals, record.exchange_meals)
       |> assign(:exchange_saved?, true)}
    else
      _ -> {:noreply, put_flash(socket, :error, gettext("Could not save the exchanges."))}
    end
  end

  # "Send to client" opens a preview first (9-D): what goes, what's empty,
  # the target, and the client's card. A week holding a food the client must
  # avoid or is allergic to can't be sent until it is removed.
  def handle_event("preview_send", _params, socket) do
    {:noreply, assign(socket, :send_preview, send_preview(socket))}
  end

  def handle_event("close_send_preview", _params, socket) do
    {:noreply, assign(socket, :send_preview, nil)}
  end

  # "Remove them and send": the blocked items go, then the week is sent.
  def handle_event("remove_blocked_and_send", _params, socket) do
    blocked = Mehungry.Professionals.CalendarAllergens.blocking(socket.assigns.allergen_hits)
    Mehungry.Professionals.CalendarAllergens.remove_items(socket.assigns.client_id, blocked)

    socket = reload_meals(socket)
    handle_event("send_week", %{}, socket)
  end

  def handle_event("send_week", _params, socket) do
    monday = Date.beginning_of_week(current_calendar_date(socket))
    socket = assign(socket, :send_preview, nil)

    blocked = Mehungry.Professionals.CalendarAllergens.blocking(socket.assigns.allergen_hits)

    if blocked != [] do
      {:noreply, assign(socket, :send_preview, send_preview(socket))}
    else
      send_week(socket, monday)
    end
  end

  def handle_event("save_week_template", %{"name" => name}, socket) do
    name = String.trim(name || "")
    week = viewed_week(socket.assigns)

    case name != "" &&
           Mehungry.MealBlueprints.save_week_as_template(
             socket.assigns.current_user.id,
             socket.assigns.client_id,
             week,
             name,
             scope_opts(socket)
           ) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(
           :plan_options,
           MehungryWeb.NutritionistLive.PlanTemplates.options(socket.assigns.current_user.id)
         )
         |> put_flash(:info, gettext("Saved as the template “%{name}”.", name: name))}

      {:error, :empty_week} ->
        {:noreply, put_flash(socket, :error, gettext("This week has no meals to save."))}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Could not save the template."))}
    end
  end

  def handle_event("assign_plan", %{"assign" => params}, socket) do
    case MehungryWeb.NutritionistLive.PlanTemplates.apply(
           socket.assigns.current_user.id,
           socket.assigns.client,
           params["plan_id"],
           params["start_date"],
           scope_opts(socket)
         ) do
      {:ok, message} ->
        History.broadcast_meals_changed(socket.assigns.client_id)
        {:noreply, socket |> reload_meals() |> put_flash(:info, message)}

      {:error, message} ->
        {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("copy_week_open", _params, socket) do
    week = Date.beginning_of_week(current_calendar_date(socket))
    skip = week |> Date.diff(Date.utc_today()) |> Kernel.*(-1) |> max(0)

    if skip >= 7 do
      {:noreply, deny_past_date(socket)}
    else
      from = Date.add(week, skip - 7)
      to = Date.add(week, skip)
      {:noreply, start_copy(socket, %{from: from, to: to, days: 7 - skip, span: :week})}
    end
  end

  # "Copy day": pick the day to copy onto (tomorrow by default, never a past day).
  def handle_event("copy_day_open", %{"date" => date}, socket) do
    case Date.from_iso8601(date) do
      {:ok, from} ->
        to = Enum.max([Date.add(from, 1), Date.utc_today()], Date)

        {:noreply,
         assign(socket, :copying, %{from: from, to: to, days: 1, span: :day, step: :pick})}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("copy_day_submit", %{"to" => to}, socket) do
    with %{span: :day} = copying <- socket.assigns.copying,
         {:ok, to} <- Date.from_iso8601(to),
         false <- Date.compare(to, Date.utc_today()) == :lt,
         true <- to != copying.from || :same_day do
      {:noreply, start_copy(socket, %{copying | to: to})}
    else
      true ->
        {:noreply, deny_past_date(socket)}

      :same_day ->
        {:noreply, put_flash(socket, :error, gettext("Choose another day to copy onto."))}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("copy_mode", %{"mode" => mode}, socket) do
    case socket.assigns.copying do
      %{} = copying -> {:noreply, run_copy(socket, copying, MealPlanGenerator.parse_mode(mode))}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("copy_cancel", _params, socket),
    do: {:noreply, assign(socket, :copying, nil)}

  @impl true
  def handle_event("close_adapter", _params, socket) do
    context = socket.assigns.adapting && socket.assigns.adapting.context
    {:noreply, socket |> assign(:adapting, nil) |> back_to_meal(context)}
  end

  @impl true
  def handle_event("go_to_date", %{"date" => date}, socket) do
    client_id = socket.assigns.client_id
    {:noreply, push_patch(socket, to: "/nutritionist/clients/#{client_id}/plan/#{date}")}
  end

  @impl true
  def handle_event("edit_group", %{"group" => group_id}, socket) do
    {:noreply,
     push_patch(socket,
       to: "/nutritionist/clients/#{socket.assigns.client_id}/plan/group/#{group_id}"
     )}
  end

  # Vitamins & minerals of a day (the grid's row, the ‹ › in the modal).
  def handle_event("micros_open", %{"date" => date}, socket) do
    case Date.from_iso8601(to_string(date)) do
      {:ok, d} -> {:noreply, assign(socket, :micros_date, d)}
      _ -> {:noreply, socket}
    end
  end

  def handle_event("micros_open", _params, socket), do: {:noreply, socket}

  def handle_event("micros_close", _params, socket),
    do: {:noreply, assign(socket, :micros_date, nil)}

  # Star / unstar a nutrient: only the starred ones are reported as low.
  def handle_event("micros_focus", %{"key" => key}, socket) do
    focus = Enum.map(socket.assigns.micro_ref.focus, &Atom.to_string/1)
    focus = if key in focus, do: List.delete(focus, key), else: focus ++ [key]
    {:noreply, save_micro_focus(socket, focus)}
  end

  def handle_event("micros_focus_reset", _params, socket),
    do: {:noreply, save_micro_focus(socket, nil)}

  def handle_event("edit_modal", %{"id" => id}, socket) do
    client_id = socket.assigns.client_id
    socket = assign(socket, :micros_date, nil)

    {:noreply, push_patch(socket, to: "/nutritionist/clients/#{client_id}/plan/edit/#{id}")}
  end

  # In-cell add from the editor grid: open the add-meal modal pre-set to that day
  # and meal type. Past dates are read-only (the grid hides the affordance, but
  # guard here too for direct events).
  @impl true
  # A meal-row label on the grid: add one meal to that slot on several days of
  # the week being viewed.
  def handle_event("add_days_open", %{"type" => meal_type}, socket) do
    week = socket |> current_calendar_date() |> Date.beginning_of_week()

    {:noreply,
     push_patch(socket,
       to:
         "/nutritionist/clients/#{socket.assigns.client_id}/plan/#{Date.to_iso8601(week)}/add/#{meal_type}"
     )}
  end

  def handle_event("add_cell", %{"date" => date} = params, socket) do
    client_id = socket.assigns.client_id

    meal_type =
      case Map.get(params, "type", "") do
        "" -> nil
        t -> t
      end

    if past_date?(date) do
      {:noreply, deny_past_date(socket)}
    else
      {:noreply,
       socket
       |> assign(:pending_meal_type, meal_type)
       |> push_patch(to: "/nutritionist/clients/#{client_id}/plan/#{date}/Meal")}
    end
  end

  # AI draft: `NutritionistMealPlanAgent` plans the viewed week onto the
  # *client's* calendar (today onward — past days are never rewritten). The agent
  # reads the client's file itself; the typed prompt is optional extra guidance.
  # When the week already has meals the nutritionist first chooses fill-gaps vs
  # replace. Quota is drawn from the nutritionist.
  @impl true
  # "Try again" on a failed draft: reopen the draft form (7-D).
  def handle_event("ai_retry", _params, socket),
    do: {:noreply, assign(socket, ai_status: nil, ai_panel_open: true)}

  def handle_event("ai_status_dismiss", _params, socket),
    do: {:noreply, assign(socket, :ai_status, nil)}

  def handle_event("ai_plan_week", params, socket) do
    start_date = Date.beginning_of_week(current_calendar_date(socket))

    request = %{
      prompt: params |> Map.get("prompt", "") |> String.trim(),
      start_date: start_date,
      existing:
        NutritionistAgentWorker.existing_meal_count(
          socket.assigns.client_id,
          start_date,
          scope_opts(socket)
        )
    }

    if request.existing > 0 do
      {:noreply, assign(socket, ai_plan_pending: request, ai_quota_exceeded: false)}
    else
      {:noreply, start_ai_draft(socket, request, :fill_gaps)}
    end
  end

  # The nutritionist's answer to "this week already has meals".
  @impl true
  def handle_event("ai_plan_mode", %{"mode" => mode}, socket) do
    case socket.assigns.ai_plan_pending do
      nil -> {:noreply, socket}
      request -> {:noreply, start_ai_draft(socket, request, MealPlanGenerator.parse_mode(mode))}
    end
  end

  @impl true
  def handle_event("ai_plan_cancel", _params, socket) do
    {:noreply, assign(socket, :ai_plan_pending, nil)}
  end

  # "Request consent" on the banner (as on the client file's food card).
  @impl true
  def handle_event("request_consent", _params, socket) do
    case Professionals.request_clinical_consent(
           socket.assigns.current_user.id,
           socket.assigns.client_id
         ) do
      {:error, :already_granted} ->
        {:noreply, load_week(socket, viewed_week(socket.assigns))}

      {:error, :recently_requested} ->
        {:noreply, assign(socket, :consent_requested?, true)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not send the request."))}

      _ ->
        {:noreply, assign(socket, :consent_requested?, true)}
    end
  end

  @impl true
  def handle_event("close-modal", _params, socket) do
    client_id = socket.assigns.client_id
    {:noreply, push_patch(socket, to: "/nutritionist/clients/#{client_id}/plan")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="bg-ink min-h-screen">
      <.modal
        :if={@live_action in [:new, :edit, :add_days, :edit_group]}
        on_cancel={JS.patch("/nutritionist/clients/#{@client_id}/plan")}
        id="client_calendar_modal"
        show
      >
        <div class="w-full h-full">
          <.live_component
            module={MehungryWeb.CalendarLive.MealFormComponent}
            id={form_id(@live_action, @user_meal, @add_days)}
            base_meal={@live_action == :edit_group && @user_meal}
            title={@user_meal.title || @title}
            meal_type={@user_meal.meal_type || @pending_meal_type}
            live_action={@live_action}
            dates={@dates}
            current_user={@client}
            actor_id={@current_user.id}
            current_language={@current_language}
            return_to={"/nutritionist/clients/#{@client_id}/plan"}
            adapt_meal_id={@live_action == :edit && !@read_only && @user_meal.id}
            add_days={@live_action in [:add_days, :edit_group] && @add_days}
            read_only={@read_only}
            allergies={@client_allergies}
            calorie_target={@calorie_band}
            bedtime_slot={@dietary_phase == "gestational_diabetes"}
            day_kcal_others={day_kcal_others(@user_meals, @live_action, @dates, @user_meal)}
            title_id="client_calendar_modal-title"
          />
        </div>
      </.modal>
      <.modal
        :if={@send_preview}
        id="send_preview_modal"
        show
        on_cancel={JS.push("close_send_preview")}
      >
        <.send_preview_body preview={@send_preview} client_name={@client_name} delivery={@delivery} />
      </.modal>
      <.modal
        :if={@micros_date}
        id="day_micros_modal"
        show
        on_cancel={JS.push("micros_close")}
      >
        <.micros_modal_body
          date={@micros_date}
          micro_days={@micro_days}
          draft_micros={@plan_draft_micros}
          draft_nutrition={@plan_draft_nutrition}
          draft_meals={@plan_draft_meals}
          user_meals={@user_meals}
          draft_reopened={@plan_draft != nil and @plan_draft.reopened_from_id != nil}
          reference={@micro_ref}
          client_id={@client_id}
        />
      </.modal>
      <.modal :if={@copying} id="client_copy_modal" show on_cancel={JS.push("copy_cancel")}>
        <h2 id="client_copy_modal-title" class="text-parchment text-lg font-semibold">
          <%= if @copying.span == :day do %>
            {gettext("Copy %{day}", day: MehungryWeb.DateFmt.strftime(@copying.from, "%A, %B %-d"))}
          <% else %>
            {gettext("Copy last week")}
          <% end %>
        </h2>
        <p id="client_copy_modal-description" class="text-parchment-dim text-xs mt-1">
          {gettext("Each meal keeps its recipes, portions and meal slot.")}
        </p>
        <p
          :if={@copying.span == :week and @copying.step in [:confirm, :mode]}
          id="copy-week-count"
          class="mt-3 text-sm text-parchment"
        >
          <%= if Map.get(@copying, :source, 0) > 0 do %>
            {ngettext(
              "Copies 1 meal from %{from} onto %{to}.",
              "Copies %{count} meals from %{from} onto %{to}.",
              @copying.source,
              from: copy_range(@copying.from, @copying.days),
              to: copy_range(@copying.to, @copying.days)
            )}
          <% else %>
            {gettext("%{from} has no meals to copy.", from: copy_range(@copying.from, @copying.days))}
          <% end %>
        </p>
        <div :if={@copying.step == :confirm} class="mt-4 flex justify-end gap-2">
          <.action variant={:secondary} size={:sm} phx-click="copy_cancel">
            {gettext("Cancel")}
          </.action>
          <.action
            :if={Map.get(@copying, :source, 0) > 0}
            id="copy-week-confirm"
            size={:sm}
            phx-click="copy_mode"
            phx-value-mode="fill_gaps"
          >
            {gettext("Copy")}
          </.action>
        </div>
        <form
          :if={@copying.step == :pick}
          id="copy-day-form"
          phx-submit="copy_day_submit"
          class="mt-4 flex flex-wrap items-end gap-3"
        >
          <label class="block">
            <span class="block text-xs text-parchment-dim mb-1">{gettext("Copy onto")}</span>
            <input
              type="date"
              name="to"
              value={Date.to_iso8601(@copying.to)}
              min={Date.to_iso8601(Date.utc_today())}
              class="rounded-lg border border-ink-panel2 bg-ink px-3 py-2 text-parchment text-sm"
            />
          </label>
          <button
            type="submit"
            class="px-4 py-2 rounded-lg bg-basil text-ink text-sm font-semibold hover:bg-basil-soft transition"
          >
            {gettext("Copy")}
          </button>
        </form>
        <MehungryWeb.MealPlanModePrompt.mode_prompt
          :if={@copying.step == :mode}
          existing={@copying.existing}
          whose={:client}
          span={@copying.span}
          mode_event="copy_mode"
          cancel_event="copy_cancel"
        />
      </.modal>
      <.modal
        :if={@adapting}
        id="client_recipe_adapter_modal"
        show
        on_cancel={JS.push("close_adapter")}
      >
        <h2 id="client_recipe_adapter_modal-title" class="text-parchment text-lg font-semibold">
          {@adapting.recipe.title}
        </h2>
        <p id="client_recipe_adapter_modal-description" class="text-parchment-dim text-xs mt-1">
          {gettext(
            "The adapted recipe is saved as a private copy in %{name}'s recipes and used for this meal. The original is not changed.",
            name: @client_name
          )}
        </p>
        <.live_component
          module={MehungryWeb.MacroAdapterComponent}
          id="client-macro-adapter"
          recipe={@adapting.recipe}
          current_user={@current_user}
          start_open={true}
          save_for={{:notify, @client_id, @adapting.context}}
          title={gettext("Adapt to the client's macros")}
          closable={false}
          portions={@adapting.portions}
          my_target={@adapting.serving_kcal && %{kcal: @adapting.meal_kcal}}
          my_target_label={target_label(@adapting)}
        />
      </.modal>
      <%!-- A standard page header (7-E): breadcrumb, "Plan — name" and the week
           navigation, instead of the green strip and a floating « » pill. --%>
      <div class="px-3 sm:px-4 pt-4">
        <MehungryWeb.NutritionistNav.breadcrumbs
          class="mb-1"
          items={[
            {gettext("Clients"), ~p"/nutritionist/clients"},
            {@client_name, ~p"/nutritionist/clients/#{@client_id}"},
            {gettext("Plan"), nil}
          ]}
        />
        <.page_header title={gettext("Plan — %{name}", name: @client_name)} class="mb-3">
          <:actions>
            <nav id="plan-week-nav" aria-label={gettext("Week")} class="flex items-center gap-1">
              <.link
                id="plan-prev-week"
                patch={
                  ~p"/nutritionist/clients/#{@client_id}/plan/#{Date.to_iso8601(Date.add(viewed_week(assigns), -7))}"
                }
                class="inline-flex h-11 w-11 items-center justify-center rounded-lg text-parchment-dim hover:bg-ink-panel2 hover:text-parchment"
                aria-label={gettext("Previous week")}
              >
                <.icon name="hero-chevron-left" class="w-5 h-5" />
              </.link>
              <span
                id="plan-week-label"
                class="min-w-[9rem] text-center text-sm font-medium text-parchment tabular-nums"
              >
                {MehungryWeb.DateFmt.strftime(viewed_week(assigns), "%-d %b")} – {MehungryWeb.DateFmt.strftime(
                  Date.add(viewed_week(assigns), 6),
                  "%-d %b %Y"
                )}
              </span>
              <.link
                id="plan-next-week"
                patch={
                  ~p"/nutritionist/clients/#{@client_id}/plan/#{Date.to_iso8601(Date.add(viewed_week(assigns), 7))}"
                }
                class="inline-flex h-11 w-11 items-center justify-center rounded-lg text-parchment-dim hover:bg-ink-panel2 hover:text-parchment"
                aria-label={gettext("Next week")}
              >
                <.icon name="hero-chevron-right" class="w-5 h-5" />
              </.link>
              <.link
                :if={viewed_week(assigns) != Date.beginning_of_week(Date.utc_today())}
                id="plan-this-week"
                patch={
                  ~p"/nutritionist/clients/#{@client_id}/plan/#{Date.to_iso8601(Date.beginning_of_week(Date.utc_today()))}"
                }
                class="ml-1 text-sm font-medium text-paprika hover:text-paprika-soft"
              >
                {gettext("This week")}
              </.link>
            </nav>
          </:actions>
        </.page_header>
        <%!-- Without health-data consent only the nutritionist's own,
             unchanged meals are shown (D-3/D-7 follow-up). A client with no
             login can't consent, and logs nothing themselves. --%>
        <MehungryWeb.NutritionistLive.ConsentNeeded.consent_needed
          :if={not @calendar_scope.consent? and not Accounts.managed_unclaimed?(@client)}
          id="plan-consent"
          class="mb-3 rounded-lg border border-line bg-ink-panel px-3 py-2"
          message={
            gettext(
              "Only the meals you planned are shown. Meals the client logs themselves and changes they make to your meals show once they give consent to share health information."
            )
          }
          requested?={@consent_requested?}
        />
      </div>

      <!-- Week-grid plan editor -->
      <div class="bg-ink">
        <%!-- One toolbar (7-E): the AI draft is the primary action; the week's
             other tools sit under "Week ▾"; its exchanges and printout at the
             right. On a phone it folds behind one button (6-C). --%>
        <div class="px-3 sm:px-4">
          <button
            type="button"
            id="plan-tools-toggle"
            aria-controls="plan-toolbar"
            aria-expanded="false"
            phx-click={
              Phoenix.LiveView.JS.toggle_class("max-md:hidden", to: "#plan-toolbar")
              |> Phoenix.LiveView.JS.toggle_attribute({"aria-expanded", "true", "false"})
            }
            class="md:hidden flex items-center gap-1.5 px-3 py-1.5 rounded-full border border-parchment-dim/70 text-parchment text-sm font-medium"
          >
            <.icon name="hero-wrench-screwdriver" class="w-4 h-4" /> {gettext("Plan tools")}
            <.icon name="hero-chevron-down" class="w-3.5 h-3.5" />
          </button>
          <div
            id="plan-toolbar"
            class="max-md:hidden max-md:mt-2 flex flex-wrap items-center justify-between gap-2"
          >
            <div class="flex flex-wrap items-center gap-2">
              <%!-- One filled button (9-D): the AI draft while the week is
                   empty, Send once it holds meals. --%>
              <.action
                :if={@week_open?}
                id="nutri-ai-toggle"
                size={:sm}
                variant={if(@user_meals == [], do: :primary, else: :secondary)}
                aria-controls="nutri-ai-panel"
                aria-expanded="false"
                phx-click={
                  Phoenix.LiveView.JS.toggle(to: "#nutri-ai-panel")
                  |> Phoenix.LiveView.JS.toggle_attribute({"aria-expanded", "true", "false"})
                }
              >
                <.icon name="hero-sparkles" class="w-4 h-4" /> {gettext("AI draft week")}
              </.action>
              <div :if={@week_open?} class="relative">
                <.action
                  id="week-menu-toggle"
                  variant={:secondary}
                  size={:sm}
                  aria-controls="week-menu"
                  aria-haspopup="true"
                  phx-click={Phoenix.LiveView.JS.toggle(to: "#week-menu")}
                >
                  {gettext("Week")} <.icon name="hero-chevron-down" class="w-3.5 h-3.5" />
                </.action>
                <div
                  id="week-menu"
                  phx-click-away={Phoenix.LiveView.JS.hide(to: "#week-menu")}
                  class="hidden absolute left-0 z-30 mt-1 w-56 rounded-lg border border-line bg-ink-panel p-1 shadow-lg"
                >
                  <button
                    type="button"
                    id="apply-template-toggle"
                    aria-controls="apply-template-panel"
                    phx-click={
                      Phoenix.LiveView.JS.toggle(to: "#apply-template-panel")
                      |> Phoenix.LiveView.JS.hide(to: "#week-menu")
                    }
                    class="flex w-full items-center gap-2 rounded px-3 py-2 text-left text-sm text-parchment hover:bg-ink-panel2"
                  >
                    <.icon name="hero-clipboard-document-list" class="w-4 h-4 shrink-0" />
                    {gettext("Apply template")}
                  </button>
                  <button
                    type="button"
                    id="copy-last-week"
                    phx-click={
                      Phoenix.LiveView.JS.push("copy_week_open")
                      |> Phoenix.LiveView.JS.hide(to: "#week-menu")
                    }
                    class="flex w-full items-center gap-2 rounded px-3 py-2 text-left text-sm text-parchment hover:bg-ink-panel2"
                  >
                    <.icon name="hero-document-duplicate" class="w-4 h-4 shrink-0" />
                    {gettext("Copy last week")}
                  </button>
                  <button
                    type="button"
                    id="save-template-toggle"
                    aria-controls="save-template-panel"
                    phx-click={
                      Phoenix.LiveView.JS.toggle(to: "#save-template-panel")
                      |> Phoenix.LiveView.JS.hide(to: "#week-menu")
                    }
                    class="flex w-full items-center gap-2 rounded px-3 py-2 text-left text-sm text-parchment hover:bg-ink-panel2"
                  >
                    <.icon name="hero-bookmark" class="w-4 h-4 shrink-0" />
                    {gettext("Save as template")}
                  </button>
                  <%!-- The weeks already sent to this client (plan history, D-5). --%>
                  <.link
                    id="sent-weeks-link"
                    navigate={~p"/nutritionist/clients/#{@client_id}?tab=planning#plan-history"}
                    class="flex w-full items-center gap-2 rounded px-3 py-2 text-left text-sm text-parchment hover:bg-ink-panel2"
                  >
                    <.icon name="hero-clock" class="w-4 h-4 shrink-0" />
                    {gettext("Sent weeks")}
                  </.link>
                </div>
              </div>
            </div>
            <div class="flex flex-wrap items-center gap-2">
              <.action
                id="plan-exchanges-link"
                variant={:secondary}
                size={:sm}
                phx-click="toggle_exchanges"
                aria-controls="exchange-plan"
                aria-expanded={to_string(@exchanges_open?)}
              >
                <.icon name="hero-scale" class="w-4 h-4" /> {gettext("Exchanges")}
              </.action>
              <.action
                id="plan-print-link"
                variant={:secondary}
                size={:sm}
                navigate={
                  ~p"/nutritionist/clients/#{@client_id}/plan/print?#{[week: Date.to_iso8601(viewed_week(assigns))]}"
                }
              >
                <.icon name="hero-printer" class="w-4 h-4" /> {gettext("Print")}
              </.action>
              <%!-- Send the week as it stands (8-E): the client is told in the
                   app and by email. A client with no login gets the PDF. --%>
              <.action
                :if={@week_open? and @user_meals != [] and @reach != :no_login}
                id="plan-send"
                variant={if(@delivery, do: :secondary, else: :primary)}
                size={:sm}
                phx-click="preview_send"
              >
                <.icon name="hero-paper-airplane" class="w-4 h-4" />
                {if @delivery, do: gettext("Send again"), else: gettext("Send to client")}
              </.action>
            </div>
          </div>
        </div>
        <div :if={@week_open?} class="px-3 sm:px-4 pt-2">
          <%!-- This week as a new template, to apply to other clients (6-C). --%>
          <form
            id="save-template-panel"
            phx-submit="save_week_template"
            class="hidden mt-2 bg-ink-panel border border-ink-panel2 rounded-xl p-4 flex flex-wrap items-end gap-3"
          >
            <label class="block min-w-0 flex-1">
              <span class="block text-xs text-parchment-dim mb-1">{gettext("Template name")}</span>
              <input
                type="text"
                name="name"
                required
                maxlength="120"
                value={
                  gettext("Week of %{date}",
                    date: MehungryWeb.DateFmt.strftime(viewed_week(assigns), "%-d %b")
                  )
                }
                class="w-full rounded-lg border border-ink-panel2 bg-ink px-3 py-2 text-parchment text-sm"
              />
            </label>
            <.action type="submit" size={:sm}>{gettext("Save template")}</.action>
            <p class="basis-full text-xs text-parchment-dim">
              {gettext(
                "Saves this week's meals as a template you can apply to any client. The client's name is not part of it."
              )}
            </p>
          </form>
          <div
            id="apply-template-panel"
            class="hidden mt-2 bg-ink-panel border border-ink-panel2 rounded-xl p-4"
          >
            <h3 class="font-medium text-parchment text-sm mb-1">{gettext("Apply template")}</h3>
            <%= if @plan_options == [] do %>
              <p class="text-parchment-dim text-sm">
                {gettext("No templates yet.")}
                <.link navigate={~p"/nutritionist/blueprints"} class="text-paprika hover:underline">
                  {gettext("Make one in Templates →")}
                </.link>
              </p>
            <% else %>
              <p class="text-parchment-dim/70 text-xs mb-3 max-w-prose">
                {gettext(
                  "Puts a template's week on %{name}'s plan from the day you pick. Meals already on those days are replaced.",
                  name: @client_name
                )}
              </p>
              <form
                id="apply-template-form"
                phx-change="preview_template"
                phx-submit="assign_plan"
                class="flex flex-col sm:flex-row sm:items-end gap-3"
              >
                <label class="flex-1 text-xs text-parchment-dim">
                  {gettext("Template")}
                  <select
                    name="assign[plan_id]"
                    class="mt-1 block w-full rounded-lg border px-2 py-1.5 text-sm"
                  >
                    <option :for={{label, id} <- @plan_options} value={id}>{label}</option>
                  </select>
                </label>
                <label class="text-xs text-parchment-dim">
                  {gettext("From")}
                  <input
                    type="date"
                    name="assign[start_date]"
                    value={Date.to_iso8601(Enum.max([viewed_week(assigns), Date.utc_today()], Date))}
                    min={Date.to_iso8601(Date.utc_today())}
                    class="mt-1 block rounded-lg border px-2 py-1.5 text-sm"
                  />
                </label>
                <button
                  type="submit"
                  class="px-4 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-ink font-semibold text-sm"
                >
                  {gettext("Apply")}
                </button>
              </form>
              <%!-- The template's seven days, and what applying it replaces (6-C). --%>
              <div :if={@template_preview} id="template-preview" class="mt-3">
                <p :if={@template_preview.replaces > 0} class="mb-2 text-sm text-status-warn">
                  {ngettext(
                    "Applying replaces 1 meal already on these days.",
                    "Applying replaces %{count} meals already on these days.",
                    @template_preview.replaces
                  )}
                </p>
                <div
                  :if={@template_preview.allergy_hits != []}
                  id="template-allergy-hits"
                  class="mb-2 rounded-lg border border-status-crit/40 bg-status-crit/10 p-2 text-sm"
                >
                  <p class="font-semibold text-status-crit">
                    {gettext("This template has dishes the client must avoid:")}
                  </p>
                  <ul class="mt-1 text-xs text-parchment space-y-0.5">
                    <li :for={hit <- @template_preview.allergy_hits}>{hit}</li>
                  </ul>
                </div>
                <ol class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-7 gap-2">
                  <li
                    :for={day <- @template_preview.days}
                    class="rounded-lg bg-ink-panel2/60 p-2 min-w-0"
                  >
                    <p class="text-xs font-semibold text-parchment mb-1">
                      {MehungryWeb.DateFmt.strftime(day.date, "%a %-d")}
                    </p>
                    <p :if={day.meals == []} class="text-xs text-parchment-dim">—</p>
                    <ul class="space-y-0.5">
                      <li :for={{type, labels} <- day.meals} class="text-xs min-w-0">
                        <span class="text-parchment-dim">{MehungryWeb.MealTypeLabels.label(type)}</span>
                        <span class="block text-parchment truncate" title={Enum.join(labels, ", ")}>
                          {Enum.join(labels, ", ")}
                        </span>
                      </li>
                    </ul>
                  </li>
                </ol>
              </div>
            <% end %>
          </div>
          <div
            id="nutri-ai-panel"
            class={[
              "mt-2 bg-ink-panel border border-ink-panel2 rounded-xl p-4",
              (is_nil(@ai_brief) and not @ai_panel_open) && "hidden"
            ]}
          >
            <div
              :if={@ai_brief}
              id="note-hint-plan"
              class="mb-3 flex items-start justify-between gap-3 rounded-lg border border-basil/40 bg-basil/10 px-3 py-2 text-sm text-parchment"
            >
              <p>
                {gettext(
                  "Added from your research notes. Put it in your own words before you send it — nothing has been sent."
                )}
              </p>
            </div>
            <h3 class="font-medium text-parchment text-sm mb-1">
              {gettext("Draft %{name}'s week with AI", name: @client_name)}
            </h3>
            <p class="text-parchment-dim/70 text-xs mb-3 max-w-prose">
              {gettext(
                "The draft is tailored to this client's recorded profile — goal, health conditions, calorie target, diet, and foods to avoid. You can leave this page while it runs. Nothing reaches the client until you review and approve the draft."
              )}
            </p>
            <%!-- The week the draft covers is the one open below (7-D). --%>
            <p id="ai-draft-covers" class="text-xs text-parchment mb-3">
              {ai_covers(viewed_week(assigns))}
            </p>
            <p id="ai-dietary-phase" class="text-xs text-parchment-dim mb-3">
              {gettext("Dietary phase")}: {MehungryWeb.NutritionistLive.ClientDetailComponents.dietary_phase_label(
                @dietary_phase
              ) || pgettext("dietary phase", "None")}
            </p>
            <%!-- The range each day must land in (10-D). --%>
            <p id="ai-kcal-range" class="text-xs text-parchment-dim mb-3">
              <%= case @calorie_band do %>
                <% %{min: min, max: max} -> %>
                  {gettext("Each day aims for %{min}–%{max} kcal.", min: min, max: max)}
                <% _ -> %>
                  {gettext("No calorie range: set a target on the client file first.")}
              <% end %>
            </p>
            <%!-- The brief (7-D): what this week should be, in the
                 nutritionist's words — the agent follows it. --%>
            <label for="ai-brief" class="block text-sm font-medium text-parchment">
              {gettext("Brief for this week")}
            </label>
            <p id="ai-brief-help" class="text-xs text-parchment-dim mb-1.5">
              {gettext(
                "Calories, carbohydrate quality, foods to include or repeat, fasting days — anything beyond the client file."
              )}
            </p>
            <form id="ai-plan-form" phx-submit="ai_plan_week" class="flex flex-col sm:flex-row gap-3">
              <textarea
                name="prompt"
                id="ai-brief"
                rows="3"
                aria-describedby="ai-brief-help"
                placeholder={
                  gettext("e.g. low GI, 1700 kcal, legumes twice a week, fasting Wed and Fri")
                }
                class="flex-1 bg-ink text-parchment rounded-lg p-3 text-sm resize-none border border-ink-panel2 focus:border-basil focus:outline-none"
              >{@ai_brief}</textarea>
              <button
                type="submit"
                disabled={@ai_plan_generating or not is_nil(@ai_plan_pending)}
                class="px-5 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-ink font-semibold text-sm self-end disabled:opacity-50 disabled:cursor-not-allowed transition"
              >
                <%= if @ai_plan_generating do %>
                  {gettext("Planning…")}
                <% else %>
                  {gettext("Generate")}
                <% end %>
              </button>
            </form>
            <MehungryWeb.MealPlanModePrompt.mode_prompt
              :if={@ai_plan_pending}
              existing={@ai_plan_pending.existing}
              whose={:client}
              mode_event="ai_plan_mode"
              cancel_event="ai_plan_cancel"
            />
            <p :if={@ai_plan_result} class="text-basil text-xs mt-3 whitespace-pre-line">
              {@ai_plan_result}
            </p>
            <div
              :if={@ai_quota_exceeded}
              class="mt-3 rounded-lg bg-amber-500/10 border border-amber-500/30 p-3 flex items-center justify-between gap-3"
            >
              <p class="text-amber-300 text-xs">
                {gettext("You've reached your AI meal plan limit for this month.")}
              </p>
              <.link
                navigate={~p"/upgrade"}
                class="flex-shrink-0 px-3 py-1.5 rounded-lg border border-amber-500/40 text-amber-300 hover:bg-amber-500/10 text-xs font-semibold transition"
              >
                {gettext("Upgrade")}
              </.link>
            </div>
          </div>
        </div>

        <%!-- The AI draft run: drafting, or failed and why (7-D). --%>
        <%!-- The client's daily exchanges: set here, printed with the plan (8-H). --%>
        <div :if={@exchanges_open?} class="px-3 sm:px-4 pt-3">
          <MehungryWeb.NutritionistLive.ClientDetailComponents.exchange_plan_panel
            plan={@exchange_plan}
            meals={@exchange_meals}
            band={@calorie_band}
            need={pregnancy_need(@client_id, @current_user.id)}
            saved?={@exchange_saved?}
          />
        </div>

        <%!-- One status strip above the grid (10-D): the AI run, what was
             sent, a client with no login and the dishes they must avoid, one
             line each, details folded — they used to stack and fill a phone's
             first screen. --%>
        <% show_ai? = AiDraftStatus.for_week?(@ai_status, viewed_week(assigns)) %>
        <% no_login? = @reach == :no_login and @user_meals != [] %>
        <% sent? = @delivery != nil and @reach != :no_login %>
        <section
          :if={show_ai? or no_login? or sent? or @allergen_hits != []}
          id="plan-status-strip"
          class="mx-3 sm:mx-4 mt-3 rounded-xl border border-ink-panel2 bg-ink-panel divide-y divide-ink-panel2 text-sm"
        >
          <%= if show_ai? and @ai_status.state == :running do %>
            <AiDraftStatus.banner status={@ai_status} class="!border-0 !rounded-none !bg-transparent" />
          <% end %>
          <details
            :if={show_ai? and @ai_status.state == :failed}
            id="plan-status-ai"
            class="px-3 py-2"
          >
            <summary class="cursor-pointer list-none [&::-webkit-details-marker]:hidden font-semibold text-status-crit inline-flex items-center gap-1.5">
              <.icon name="hero-exclamation-triangle" class="w-4 h-4" />
              {gettext("The AI draft didn't finish")}
              <.icon name="hero-chevron-down" class="w-3.5 h-3.5" />
            </summary>
            <AiDraftStatus.banner
              status={@ai_status}
              retry_event="ai_retry"
              dismiss_event="ai_status_dismiss"
              class="mt-2"
            />
          </details>
          <details :if={@allergen_hits != []} id="plan-status-allergens" class="px-3 py-2">
            <summary class="cursor-pointer list-none [&::-webkit-details-marker]:hidden font-semibold text-status-crit inline-flex items-center gap-1.5">
              <.icon name="hero-exclamation-triangle" class="w-4 h-4" />
              {ngettext(
                "1 dish the client must avoid",
                "%{count} dishes the client must avoid",
                length(@allergen_hits)
              )}
              <.icon name="hero-chevron-down" class="w-3.5 h-3.5" />
            </summary>
            <div class="mt-2">
              <.calendar_allergen_hits hits={@allergen_hits} />
            </div>
          </details>
          <%!-- An approved week: sent, and whether the client has opened it (5-J). --%>
          <p :if={sent?} id="plan-delivery" class="px-3 py-2 text-parchment-dim">
            <.icon name="hero-paper-airplane" class="w-4 h-4 inline" />
            {gettext("Sent to %{name} on %{date}",
              name: @client_name,
              date: MehungryWeb.LocalTime.strftime(@delivery.sent_at, @tz, "%a %-d %b")
            )}
            <%= cond do %>
              <% @delivery.client_seen_at -> %>
                ·
                <span class="text-status-ok">{gettext("Seen %{when}",
                  when:
                    MehungryWeb.LocalTime.strftime(@delivery.client_seen_at, @tz, "%a %-d %b, %H:%M")
                )}</span>
              <% @delivery.seen_known? -> %>
                · {gettext("Not opened yet")}
              <% true -> %>
            <% end %>
          </p>
          <%!-- No login yet: nothing on this calendar reaches them (8-E). --%>
          <p :if={no_login?} id="plan-no-login" class="px-3 py-2 text-parchment">
            <.icon name="hero-eye-slash" class="w-4 h-4 inline text-status-warn" />
            {gettext("No login yet — the plan reaches them as a PDF.")}
            <.link
              navigate={
                ~p"/nutritionist/clients/#{@client_id}/plan/print?#{[week: Date.to_iso8601(viewed_week(assigns))]}"
              }
              class="ml-1 text-paprika underline whitespace-nowrap"
            >
              {gettext("Print / PDF")}
            </.link>
          </p>
        </section>

        <div :if={@plan_draft} class="px-3 sm:px-4 pt-3">
          <PlanDraftReview.review
            draft={@plan_draft}
            preview={@plan_draft_preview}
            nutrition={@plan_draft_nutrition}
            band={@plan_draft_band}
            check={@plan_draft_check}
            allergies={@plan_draft_allergies}
            allergen_hits={@plan_draft_allergen_hits}
            marks={@plan_draft_marks}
            undo={@plan_draft_undo}
            client_name={@client_name}
            adapt_event="draft_adapt_item"
          />
        </div>

        <.live_component
          module={MehungryWeb.CalendarLive.Calendar.Editor}
          id={:new}
          user_meals={@user_meals}
          draft_items={draft_items(@plan_draft_preview)}
          draft_reopened={@plan_draft != nil and @plan_draft.reopened_from_id != nil}
          draft_macros={@plan_draft_nutrition}
          allergen_meals={@allergen_meals}
          soft_avoid={Enum.group_by(@soft_avoid_hits || [], & &1.meal_id, & &1.item)}
          limit_days={@limit_days}
          micro_days={@micro_days}
          draft_micro_days={@plan_draft_micros}
          draft_marks={@plan_draft_marks}
          particular_date={@particular_date}
          calendar_view={@calendar_view}
          user={@client}
          calorie_band={@calorie_band}
          macro_targets={@macro_targets}
          bedtime_slot={@dietary_phase == "gestational_diabetes"}
          target_href={~p"/nutritionist/clients/#{@client_id}?tab=overview"}
          device_width={@device_width}
          current_language={@current_language}
        />
      </div>
    </div>
    """
  end

  # The open day's vitamins & minerals: the calendar's numbers, else the pending
  # draft's; ‹ › step through the viewed week's days.
  defp micros_modal_body(assigns) do
    date = assigns.date
    calendar_day = assigns.micro_days[date]
    draft? = is_nil(calendar_day) and Map.has_key?(assigns.draft_micros, date)
    week = Date.beginning_of_week(date)
    day_meals = Enum.filter(assigns.user_meals, &(NaiveDateTime.to_date(&1.start_dt) == date))

    meals =
      if draft? do
        for meal <- Map.get(assigns.draft_meals, date, []),
            item <-
              Map.get(meal, :recipe_user_meals, []) ++ Map.get(meal, :ingredient_user_meals, []),
            do: %{id: nil, label: item.title}
      else
        for m <- day_meals do
          %{
            id: m.id,
            label:
              "#{MehungryWeb.MealTypeLabels.label(m.meal_type, Gettext.get_locale(MehungryWeb.Gettext))} · #{meal_title(m)}"
          }
        end
      end

    macro =
      cond do
        draft? ->
          assigns.draft_nutrition[date]

        day_meals == [] ->
          nil

        true ->
          day_meals |> NutrientUtils.summarize_meals_nutrients() |> NutrientUtils.macro_summary()
      end

    assigns =
      assign(assigns,
        day: if(draft?, do: assigns.draft_micros[date], else: calendar_day),
        draft?: draft?,
        meals: meals,
        macro: macro,
        prev: if(Date.compare(date, week) == :gt, do: Date.add(date, -1)),
        next: if(Date.compare(date, Date.add(week, 6)) == :lt, do: Date.add(date, 1))
      )

    ~H"""
    <MehungryWeb.NutritionistLive.VitaminsMinerals.modal_body
      id="day_micros_modal"
      date={@date}
      day={@day}
      draft?={@draft?}
      draft_reopened={@draft_reopened}
      reference={@reference}
      macro={@macro}
      meals={@meals}
      client_href={~p"/nutritionist/clients/#{@client_id}?tab=overview"}
      prev={@prev}
      next={@next}
    />
    """
  end

  defp meal_title(meal) do
    (Enum.map(meal.recipe_user_meals, & &1.title) ++
       Enum.map(meal.ingredient_user_meals, & &1.title) ++
       Enum.map(Map.get(meal, :free_food_user_meals, []), & &1.title))
    |> Enum.join(" + ")
  end

  defp start_ai_draft(socket, request, mode) do
    socket = assign(socket, :ai_plan_pending, nil)

    case NutritionistAgentWorker.start(%{
           professional_id: socket.assigns.current_user.id,
           client_id: socket.assigns.client_id,
           preferences: request.prompt,
           start_date: request.start_date,
           mode: mode,
           # The summary in the workspace language (6-K).
           language: Gettext.get_locale(MehungryWeb.Gettext)
         }) do
      {:ok, _job} ->
        assign(socket,
          ai_plan_generating: true,
          ai_plan_result: nil,
          ai_quota_exceeded: false,
          ai_status: %{state: :running}
        )

      {:error, :quota_exceeded} ->
        assign(socket, :ai_quota_exceeded, true)

      {:error, :already_running} ->
        socket
        |> assign(:ai_plan_generating, true)
        |> assign(:ai_status, %{state: :running})
        |> put_flash(:info, gettext("A draft for this client is already in progress."))

      {:error, :week_in_past} ->
        put_flash(
          socket,
          :error,
          gettext("That week is already over — pick the current or a future week.")
        )

      {:error, :child_needs_target} ->
        put_flash(
          socket,
          :error,
          gettext(
            "This client is under 18. Set their daily kcal target on the client file first: a child's plan is never drafted from a computed range."
          )
        )

      {:error, _reason} ->
        put_flash(socket, :error, gettext("Could not start the AI draft. Please try again."))
    end
  end

  # A plain row (owner, day, group, title): the meal dialog loads the items
  # itself.
  # Nil for a meal outside what the nutritionist may see (`fresh_scope/1`).
  defp find_client_meal(socket, meal_id) do
    with {id, ""} <- Integer.parse(to_string(meal_id)),
         %UserMeal{} = meal <- History.get_user_meal(socket.assigns.client_id, id),
         true <- Professionals.client_meal_visible?(fresh_scope(socket), meal) do
      meal
    else
      _ -> nil
    end
  end

  # What the nutritionist may see of this client's calendar, read again now: a
  # guard on a single meal must follow a consent withdrawn since the week loaded.
  defp fresh_scope(socket),
    do:
      Professionals.client_calendar_scope(
        socket.assigns.current_user.id,
        socket.assigns.client_id
      )

  # The `History` option of the scope (`[]` or `[planned_by: id]`), read again
  # now: a copy, template or draft started after a withdrawal must not copy or
  # clear the client's own meals on the strength of the week loaded earlier.
  defp scope_opts(socket), do: fresh_scope(socket).opts

  # After a change to the client's meals: the viewed week again, and a warning
  # when the change brought in an allergy or a food to avoid. The patch back to
  # the week that usually follows finds it loaded and does not reload it.
  defp reload_meals(socket) do
    before = socket.assigns[:allergen_hits] || []
    soft_before = socket.assigns[:soft_avoid_hits] || []

    socket
    |> load_week(socket |> current_calendar_date() |> Date.beginning_of_week())
    |> warn_new_allergen_hits(before)
    |> warn_new_soft_avoid_hits(soft_before)
  end

  # Back to the calendar on the week being viewed.
  defp week_path(socket) do
    base = "/nutritionist/clients/#{socket.assigns.client_id}/plan"

    case socket.assigns[:particular_date] do
      date when is_binary(date) -> "#{base}/#{date}"
      _ -> base
    end
  end

  # The viewed week, unless it is the one already loaded.
  defp ensure_week(socket) do
    week = socket |> current_calendar_date() |> Date.beginning_of_week()
    if socket.assigns[:loaded_week] == week, do: socket, else: load_week(socket, week)
  end

  # One fetch of the week's meals feeds everything shown about it: the grid
  # (named in the workspace language, foods still waiting for a verified
  # translation under their AI draft, 7-C), the allergy and avoid marks, the
  # nutrient limits and the vitamins & minerals. Opening a week in Greek also
  # sends its untranslated foods for translation (5-C). The AI draft only
  # fills today onward, so a week that is over gets no "AI draft week" button.
  defp load_week(socket, %Date{} = week) do
    locale = Gettext.get_locale(MehungryWeb.Gettext)

    # Without the client's health-data consent, only the meals this
    # nutritionist planned and the client never changed (and no ticks).
    %{meals: meals} =
      access =
      Professionals.client_calendar_meals(
        socket.assigns.current_user.id,
        socket.assigns.client_id,
        week,
        Date.add(week, 6),
        :calendar
      )

    if connected?(socket), do: History.request_translations_for_meals(meals, locale)

    record =
      Professionals.get_client_record_by_user(
        socket.assigns.current_user.id,
        socket.assigns.client_id
      )

    socket
    |> assign(:calendar_scope, Map.take(access, [:consent?, :opts]))
    |> assign(:client_record, record)
    |> assign(:limit_weight, limit_weight(record))
    |> assign(:user_meals, History.format_user_meals(meals, locale, workspace: true))
    |> assign(:loaded_week, week)
    |> assign(:week_loaded_at, System.monotonic_time(:millisecond))
    |> assign(:week_open?, PlanDrafts.week_open?(week))
    |> assign_week_checks(meals, week, locale)
    |> assign_delivery(week)
  end

  # Meals on the viewed week holding one of the client's allergies, however
  # they got there (by hand, a copy, an adapted recipe, a swap after approving).
  # A save that adds one says so at once. `meals` are the week's raw rows,
  # `user_meals` (already assigned) the same week formatted.
  defp assign_week_checks(socket, meals, week, locale) do
    alias Mehungry.Professionals.CalendarAllergens

    allergies =
      Mehungry.Professionals.ClientMealContext.enforced_allergies(
        socket.assigns.current_user.id,
        socket.assigns.client_id
      )

    marks = CalendarAllergens.marks_for_meals(allergies, meals, locale: locale)
    record = socket.assigns.client_record

    # Soft "avoid" foods (8-G): not marked, but a hand edit adding one warns.
    soft_hits =
      case Mehungry.Professionals.ClientFoodNotes.soft_avoid_check(record && record.id) do
        nil -> []
        check -> CalendarAllergens.hits_for_meals(check, meals, locale: locale)
      end

    # Each day against the file's nutrient limits (8-G, renal); %{} without.
    limit_days =
      if record,
        do:
          MehungryWeb.NutrientLimitLines.week_for_meals(
            socket.assigns.user_meals,
            week,
            record.nutrient_limits,
            socket.assigns.limit_weight
          ),
        else: %{}

    socket
    |> assign_micro_days()
    |> assign(:client_allergies, allergies)
    |> assign(:allergen_hits, Enum.filter(marks, &(&1.codes != [])))
    |> assign(:soft_avoid_hits, soft_hits)
    |> assign(:limit_days, limit_days)
    |> assign(:allergen_meals, CalendarAllergens.marks_by_meal(marks))
  end

  # The weight protein per kg is counted on (8-G), read only for a file with
  # nutrient limits.
  defp limit_weight(%{id: id, nutrient_limits: limits}) do
    if Mehungry.Professionals.NutrientLimits.active?(limits),
      do: MehungryWeb.NutrientLimitLines.weight(Professionals.get_current_intake(id))
  end

  defp limit_weight(_record), do: nil

  # Each day's vitamins & minerals for the viewed week, and the pending draft's.
  defp assign_micro_days(socket) do
    ref = socket.assigns.micro_ref

    socket
    |> assign(
      :micro_days,
      socket.assigns.user_meals |> DayMicronutrients.by_date() |> DayMicronutrients.days(ref)
    )
    |> then(fn s ->
      case s.assigns[:plan_draft_meals] do
        meals when is_map(meals) and map_size(meals) > 0 ->
          assign(s, :plan_draft_micros, DayMicronutrients.days(meals, ref))

        _ ->
          s
      end
    end)
  end

  # The focus is kept on the client file (created on first use); nil = defaults.
  defp save_micro_focus(socket, keys) do
    pro_id = socket.assigns.current_user.id
    client_id = socket.assigns.client_id

    with {:ok, record} <- Professionals.ensure_client_record(pro_id, socket.assigns.client),
         {:ok, record} <- Professionals.set_focus_micronutrients(record, keys) do
      socket
      |> assign(:client_record, record)
      |> assign(:micro_ref, DayMicronutrients.reference_for_client(pro_id, client_id))
      |> assign_micro_days()
    else
      _ -> put_flash(socket, :error, gettext("Could not save the focus. Please try again."))
    end
  end

  # Whether the week the nutritionist sent has reached the client (5-J).
  defp assign_delivery(socket, week_start) do
    assign(
      socket,
      :delivery,
      PlanDrafts.delivery(socket.assigns.current_user.id, socket.assigns.client_id, week_start)
    )
  end

  defp warn_new_allergen_hits(socket, before) do
    seen = MapSet.new(before, &{&1.meal_id, &1.item})
    new = Enum.reject(socket.assigns.allergen_hits, &MapSet.member?(seen, {&1.meal_id, &1.item}))

    case new do
      [] ->
        socket

      [hit | _] ->
        avoid = Map.get(socket.assigns.client_allergies || %{}, :avoid_foods, [])

        message =
          if Enum.all?(hit.codes, &(&1 in avoid)),
            do:
              gettext("%{item} is a food this client must always avoid (%{foods}).",
                item: hit.item,
                foods: Enum.join(hit.codes, ", ")
              ),
            else:
              gettext("%{item} contains %{allergens}, one of the client's allergies.",
                item: hit.item,
                allergens: allergen_labels(hit.codes)
              )

        put_flash(socket, :error, message)
    end
  end

  # A hand edit put a soft-avoid food on the week (8-G): warn, never block.
  defp warn_new_soft_avoid_hits(socket, before) do
    seen = MapSet.new(before, &{&1.meal_id, &1.item})

    case Enum.reject(socket.assigns.soft_avoid_hits, &MapSet.member?(seen, {&1.meal_id, &1.item})) do
      [] ->
        socket

      [hit | _] ->
        put_flash(
          socket,
          :error,
          gettext("%{item} is on this client's list of foods to avoid (%{foods}).",
            item: hit.item,
            foods: Enum.join(hit.codes, ", ")
          )
        )
    end
  end

  defp allergen_labels(codes) do
    locale = Gettext.get_locale(MehungryWeb.Gettext)
    Enum.map_join(codes, ", ", &Mehungry.Food.Allergens.label(&1, locale))
  end

  attr(:hits, :list, required: true)

  defp calendar_allergen_hits(assigns) do
    ~H"""
    <div
      id="calendar-allergen-hits"
      role="alert"
      class="rounded-xl border border-status-crit/40 bg-status-crit/10 p-3 text-sm"
    >
      <p class="font-semibold text-status-crit inline-flex items-center gap-1.5">
        <.icon name="hero-exclamation-triangle" class="w-4 h-4" />
        {gettext("This week has dishes the client must avoid")}
      </p>
      <ul class="mt-1 space-y-0.5">
        <li :for={hit <- @hits} class="text-parchment">
          {MehungryWeb.DateFmt.strftime(hit.date, "%a %-d %b")} · {MehungryWeb.MealTypeLabels.label(
            hit.meal_type
          )} · <b>{hit.item}</b>
          <span class="text-status-crit">— {allergen_labels(hit.codes)}</span>
        </li>
      </ul>
      <p class="mt-1 text-xs text-parchment-dim">
        {gettext(
          "Swap or remove these meals. Dishes are checked by name and by every ingredient of a recipe."
        )}
      </p>
    </div>
    """
  end

  defp calendar_title(client_name),
    do: gettext("Plan · %{name}", name: client_name)

  # A pending draft's meals by cell, for the grid to show as "draft" (5-J).
  defp draft_items(preview) when is_list(preview) do
    for %{date: date, meals: meals} <- preview,
        %{meal_type: type, items: items} <- meals,
        reduce: %{} do
      acc -> Map.update(acc, {date, type}, items, &(&1 ++ items))
    end
  end

  defp draft_items(_preview), do: %{}

  # Which days an AI draft of the week on screen fills: the days left of it
  # when it is this week, else the whole week (7-D — it said "today onward"
  # whatever week was open).
  defp ai_covers(%Date{} = monday) do
    today = Date.utc_today()
    sunday = Date.add(monday, 6)
    from = if Date.compare(monday, today) == :lt, do: today, else: monday

    cond do
      Date.compare(sunday, today) == :lt ->
        gettext("This week is over — open the current or a later week to draft it.")

      from == monday ->
        gettext("Covers the week %{from} – %{to}.",
          from: MehungryWeb.DateFmt.strftime(monday, "%a %-d %b"),
          to: MehungryWeb.DateFmt.strftime(sunday, "%a %-d %b")
        )

      true ->
        gettext("Covers the rest of this week: %{from} – %{to}.",
          from: MehungryWeb.DateFmt.strftime(from, "%a %-d %b"),
          to: MehungryWeb.DateFmt.strftime(sunday, "%a %-d %b")
        )
    end
  end

  # The Monday of the week on screen, from the template's assigns.
  defp viewed_week(assigns),
    do: %{assigns: assigns} |> current_calendar_date() |> Date.beginning_of_week()

  defp current_calendar_date(socket) do
    case socket.assigns[:particular_date] do
      date when is_binary(date) ->
        case Date.from_iso8601(date) do
          {:ok, d} -> d
          _ -> Date.utc_today()
        end

      %Date{} = d ->
        d

      _ ->
        Date.utc_today()
    end
  end

  # Adapting a calendar meal's recipe is opened from that meal's dialog, so
  # finishing or closing it returns there (showing the adapted recipe) instead
  # of dropping the nutritionist back on the bare week.
  defp back_to_meal(socket, {:meal, meal_id, _old_recipe_id}),
    do:
      push_patch(socket,
        to: "/nutritionist/clients/#{socket.assigns.client_id}/plan/edit/#{meal_id}"
      )

  defp back_to_meal(socket, _context), do: socket

  # Adapt a recipe on one of the client's calendar meals. Reached from the
  # meal dialog's "Adapt to macros", which saves the meal first (see
  # `{:meal_saved_then_adapt, _}`), so nothing typed in the dialog is lost.
  defp open_adapter(socket, meal_id, recipe_id) do
    client_id = socket.assigns.client_id

    with %{} = user_meal <- find_client_meal(socket, meal_id),
         true <- user_meal.user_id == client_id,
         false <- past_date?(user_meal.start_dt),
         # A day of a group changes only through its group.
         nil <- user_meal.meal_group_id,
         %{} = recipe <- Mehungry.Repo.get(Mehungry.Food.Recipe, recipe_id),
         # Never open someone else's private recipe (the id comes from the
         # page, and a stranger's recipe can sit on the client's calendar).
         true <- may_adapt?(recipe, socket) do
      socket
      |> assign(
        :adapting,
        adapting(
          recipe,
          {:meal, meal_id, recipe_id},
          socket,
          user_meal.meal_type,
          History.portions_eaten(meal_id, recipe_id)
        )
      )
      |> push_patch(to: "/nutritionist/clients/#{client_id}/plan")
    else
      # The meal was saved already: close the dialog rather than leave it on a
      # stale form (saving that again would duplicate the new rows).
      _ ->
        socket
        |> put_flash(:error, gettext("This recipe can't be adapted here."))
        |> push_patch(to: week_path(socket), replace: true)
    end
  end

  # Copies straight away onto empty days; onto days with meals only after the
  # nutritionist picks fill gaps or replace (the same choice as the AI draft).
  defp start_copy(socket, copying) do
    count = fn from ->
      History.count_user_meals_in_date_range(
        socket.assigns.client_id,
        from,
        Date.add(from, copying.days - 1),
        scope_opts(socket)
      )
    end

    existing = count.(copying.to)
    # How many meals the copy brings (6-C: "Copy last week" said nothing).
    copying = Map.put(copying, :source, count.(copying.from))

    cond do
      # Nothing to bring: say so and stop. Offering "Replace the whole week"
      # here would empty the week and copy nothing.
      copying.span == :week and copying.source == 0 ->
        assign(socket, :copying, Map.put(copying, :step, :confirm))

      existing > 0 ->
        assign(socket, :copying, Map.merge(copying, %{step: :mode, existing: existing}))

      # A week is copied after saying how many meals it brings.
      copying.span == :week ->
        assign(socket, :copying, Map.put(copying, :step, :confirm))

      true ->
        run_copy(socket, copying, :fill_gaps)
    end
  end

  defp run_copy(socket, %{from: from, to: to, days: days} = copying, mode) do
    # A copied week keeps its groups (as new groups), like the client file's
    # copy; a single copied day is an ordinary meal.
    case History.copy_days(
           socket.assigns.client_id,
           from,
           to,
           days,
           mode,
           [added_by: socket.assigns.current_user.id, keep_groups: copying.span == :week] ++
             scope_opts(socket)
         ) do
      {:ok, %{copied: copied}} ->
        copied_flash(socket, copying, to, copied)

      {:error, reason} ->
        socket
        |> assign(:copying, nil)
        |> put_flash(:error, copy_error(reason))
    end
  end

  defp template_preview(socket, %{"plan_id" => plan_id, "start_date" => start}) do
    pro = socket.assigns.current_user.id
    order = Mehungry.History.MealType.all()

    with {id, ""} <- Integer.parse(to_string(plan_id)),
         {:ok, start} <- Date.from_iso8601(to_string(start)),
         {:ok, plan} <- owned_plan(pro, id) do
      meals = Mehungry.MealBlueprints.list_plan_meals(plan.id)

      days =
        for i <- 1..7 do
          %{
            date: Date.add(start, i - 1),
            meals:
              meals
              |> Enum.filter(&(&1.day_index == i))
              |> Enum.group_by(& &1.meal_type, &plan_meal_labels/1)
              |> Enum.sort_by(fn {type, _} -> Enum.find_index(order, &(&1 == type)) || 99 end)
              |> Enum.map(fn {type, labels} ->
                {type, labels |> List.flatten() |> Enum.reject(&is_nil/1)}
              end)
          }
        end

      %{
        days: days,
        allergy_hits: template_allergy_hits(meals, start, socket.assigns.client_allergies),
        replaces:
          History.count_user_meals_in_date_range(
            socket.assigns.client_id,
            start,
            Date.add(start, 6),
            scope_opts(socket)
          )
      }
    else
      _ -> nil
    end
  end

  defp template_preview(_socket, _params), do: nil

  # "Sat 12 · Apple Banana Salad with Peanuts — Peanuts" for each template dish
  # holding one of the client's allergies, so it shows before applying.
  defp template_allergy_hits(meals, start, allergies) do
    recipes = meals |> Enum.map(& &1.recipe) |> Enum.reject(&is_nil/1) |> Enum.uniq_by(& &1.id)
    hits = Mehungry.Professionals.CalendarAllergens.recipe_hits(recipes, allergies)

    for m <- Enum.sort_by(meals, & &1.day_index),
        m.recipe,
        codes = Map.get(hits, m.recipe.id),
        codes do
      names = allergen_labels(codes)
      day = start |> Date.add(m.day_index - 1) |> MehungryWeb.DateFmt.strftime("%a %-d")
      "#{day} · #{m.recipe.title} — #{names}"
    end
    |> Enum.uniq()
  end

  defp owned_plan(pro, id) do
    {:ok, Mehungry.MealBlueprints.get_plan!(pro, id)}
  rescue
    Ecto.NoResultsError -> :error
  end

  defp plan_meal_labels(m) do
    recipe = if m.recipe, do: [m.recipe.title], else: []
    recipe ++ Enum.map(m.ingredients, &(&1.ingredient && &1.ingredient.name))
  end

  # "Wed 2 – Sun 6 Dec" for the days a copy reads or writes. The weekdays show
  # that a week copied mid-week starts today (past days are skipped).
  defp copy_range(from, days) do
    to = Date.add(from, days - 1)

    if from == to,
      do: MehungryWeb.DateFmt.strftime(from, "%a %-d %b"),
      else:
        "#{MehungryWeb.DateFmt.strftime(from, "%a %-d")} – #{MehungryWeb.DateFmt.strftime(to, "%a %-d %b")}"
  end

  defp copy_error(:overlap), do: gettext("Choose another day to copy onto.")
  defp copy_error(:past_day), do: gettext("Past days can't be changed.")
  defp copy_error(_), do: gettext("The meals could not be copied. Nothing was changed.")

  defp copied_flash(socket, copying, to, copied) do
    message =
      case copying.span do
        :day ->
          ngettext(
            "Copied %{count} meal onto %{day}.",
            "Copied %{count} meals onto %{day}.",
            copied,
            count: copied,
            day: MehungryWeb.DateFmt.strftime(to, "%A, %B %-d")
          )

        :week ->
          ngettext(
            "Copied %{count} meal from last week.",
            "Copied %{count} meals from last week.",
            copied,
            count: copied
          )
      end

    socket
    |> assign(:copying, nil)
    |> reload_meals()
    |> put_flash(if(copied > 0, do: :info, else: :error), copied_message(copied, message))
  end

  defp copied_message(0, _message), do: gettext("Nothing to copy: those days have no meals.")
  defp copied_message(_copied, message), do: message

  # The adapter shows a recipe's ingredients and copies it into the client's
  # account, so it opens only on a recipe the nutritionist may see or one the
  # client owns (their own recipes, and copies adapted for their meals). The
  # recipe id comes from the browser, so a forged id must not reveal someone
  # else's private recipe.
  defp may_adapt?(recipe, socket) do
    recipe.user_id == socket.assigns.client_id or
      Food.can_view_recipe?(recipe, socket.assigns.current_user)
  end

  # The nutritionist judges a meal by what the client eats — the recipe's
  # serving × the meal's Eat portions — so the adapter works in eaten amounts
  # (`portions`) and the client's meal target is offered as it is. The core
  # still works per serving; `serving_kcal` is only the guard that the target
  # stays within what it accepts (nil: no shortcut).
  defp adapting(recipe, context, socket, meal_type, portions) do
    meal_kcal = MacroAdapter.meal_kcal(socket.assigns.calorie_target, meal_type)
    portions = if is_number(portions) and portions > 0, do: portions, else: 1

    %{
      recipe: recipe,
      context: context,
      meal_kcal: meal_kcal,
      portions: portions,
      serving_kcal: MacroAdapter.per_serving_kcal(meal_kcal, portions)
    }
  end

  defp target_label(%{serving_kcal: nil}), do: nil

  defp target_label(%{meal_kcal: meal}),
    do: gettext("Use the client's target for this meal (%{kcal} kcal)", kcal: meal)

  # The kcal the day already holds besides the meal being edited, so the meal
  # dialog can ask before a day past 150% of target (9-C). nil for "add to
  # several days" (no one day).
  defp day_kcal_others(user_meals, action, dates, user_meal) when action in [:new, :edit] do
    with %{start: start} <- dates || %{},
         %Date{} = day <- to_day(start) do
      others =
        Enum.filter(user_meals || [], fn m ->
          NaiveDateTime.to_date(m.start_dt) == day and m.id != Map.get(user_meal || %{}, :id)
        end)

      case others do
        [] ->
          0

        ms ->
          Mehungry.NutrientUtils.macro_summary(
            Mehungry.NutrientUtils.summarize_meals_nutrients(ms)
          ).energy_kcal
      end
    else
      _ -> nil
    end
  end

  defp day_kcal_others(_user_meals, _action, _dates, _user_meal), do: nil

  defp to_day(%NaiveDateTime{} = dt), do: NaiveDateTime.to_date(dt)
  defp to_day(%Date{} = d), do: d

  defp to_day(s) when is_binary(s) do
    case Date.from_iso8601(String.slice(s, 0, 10)) do
      {:ok, d} -> d
      _ -> nil
    end
  end

  defp to_day(_), do: nil

  defp send_week(socket, monday) do
    case PlanDrafts.send_week(socket.assigns.current_user.id, socket.assigns.client_id, monday) do
      {:ok, reach} ->
        {:noreply,
         socket
         |> assign_delivery(monday)
         |> put_flash(:info, MehungryWeb.NutritionistLive.PlanDraftReview.sent_message(reach))}

      {:error, :no_login} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("This client has no login yet. Print the plan as a PDF instead.")
         )}

      {:error, :empty_week} ->
        {:noreply, put_flash(socket, :error, gettext("Nothing is planned for this week yet."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("This person is no longer your client."))}
    end
  end

  # What "Send to client" is about to send (9-D): days with meals, empty
  # days, the calorie aim, the client's card for the week, and the items that
  # block it (a must-avoid food or an allergy).
  defp send_preview(socket) do
    monday = Date.beginning_of_week(current_calendar_date(socket))
    meals = socket.assigns.user_meals || []

    days =
      meals
      |> Enum.map(&NaiveDateTime.to_date(&1.start_dt))
      |> Enum.filter(&(Date.diff(&1, monday) in 0..6))
      |> Enum.uniq()
      |> length()

    %{
      monday: monday,
      days: days,
      empty: 7 - days,
      band: socket.assigns[:calorie_band],
      plan:
        MehungryWeb.ClientPlanWeek.load(
          socket.assigns.current_user.id,
          socket.assigns.client_id,
          monday,
          Gettext.get_locale(MehungryWeb.Gettext)
        ),
      blocked:
        Mehungry.Professionals.CalendarAllergens.blocking(socket.assigns[:allergen_hits] || []),
      # Foods the client should avoid (not allergies, 10-C): listed, not blocking.
      soft: socket.assigns[:soft_avoid_hits] || []
    }
  end

  attr :preview, :map, required: true
  attr :client_name, :string, required: true
  attr :delivery, :any, default: nil

  defp send_preview_body(assigns) do
    ~H"""
    <h2 id="send_preview_modal-title" class="text-parchment text-lg font-semibold">
      {gettext("Send this week to %{name}?", name: @client_name)}
    </h2>
    <p id="send-preview-summary" class="text-parchment-dim text-sm mt-1">
      {send_summary(@preview)}
    </p>
    <p :if={@delivery} class="text-parchment-dim text-sm mt-1">
      {gettext("This week was already sent. The client is told again.")}
    </p>

    <div
      :if={@preview.blocked != []}
      id="send-preview-blocked"
      role="alert"
      class="mt-3 rounded-lg border border-status-crit/40 bg-status-crit/10 px-3 py-2 text-sm text-parchment"
    >
      <p class="font-semibold">
        {gettext("This week holds foods the client must avoid or is allergic to:")}
      </p>
      <ul class="mt-1 list-disc pl-5">
        <li :for={b <- @preview.blocked}>
          {MehungryWeb.DateFmt.strftime(b.date, "%a %-d %b")} · {b.item}
        </li>
      </ul>
      <p class="mt-1 text-parchment-dim">
        {gettext("It can't be sent with them. Remove them here, or change the meals first.")}
      </p>
    </div>

    <p
      :if={@preview.soft != []}
      id="send-preview-soft"
      class="mt-3 rounded-lg border border-status-warn/40 bg-status-warn/10 px-3 py-2 text-sm text-parchment"
    >
      {gettext("On the client's list of foods to avoid:")}
      {Enum.map_join(@preview.soft, ", ", fn h ->
        MehungryWeb.DateFmt.strftime(h.date, "%a %-d %b") <> " · " <> h.item
      end)}
    </p>

    <div :if={@preview.plan} class="mt-4 max-h-[50vh] overflow-y-auto rounded-xl">
      <p class="text-[11px] font-semibold uppercase tracking-wide text-parchment-dim mb-1">
        {gettext("What the client will see")}
      </p>
      <MehungryWeb.ClientPlanWeek.card plan={@preview.plan} today={Date.utc_today()} />
    </div>

    <div class="mt-4 flex flex-wrap justify-end gap-2">
      <.action variant={:secondary} size={:sm} phx-click="close_send_preview">
        {gettext("Cancel")}
      </.action>
      <%= if @preview.blocked != [] do %>
        <.action
          id="send-preview-remove"
          size={:sm}
          phx-click="remove_blocked_and_send"
          data-confirm={gettext("Remove these items from the client's meals and send the week?")}
        >
          {gettext("Remove them and send")}
        </.action>
      <% else %>
        <.action id="send-preview-confirm" size={:sm} phx-click="send_week">
          <.icon name="hero-paper-airplane" class="w-4 h-4" /> {gettext("Send")}
        </.action>
      <% end %>
    </div>
    """
  end

  # "Will send: 1 day with meals · 6 empty · no calorie target".
  defp send_summary(%{days: days, empty: empty, band: band}) do
    target =
      case band do
        %{min: min, max: max} -> gettext("aim %{min}–%{max} kcal a day", min: min, max: max)
        n when is_number(n) and n > 0 -> gettext("aim %{kcal} kcal a day", kcal: n)
        _ -> gettext("no calorie target")
      end

    gettext("Will send: %{days} · %{empty} · %{target}",
      days: ngettext("1 day with meals", "%{count} days with meals", days),
      empty: ngettext("1 empty", "%{count} empty", empty),
      target: target
    )
  end

  # The energy need in pregnancy (TDEE + the trimester's extra), or nil (10-B).
  defp pregnancy_need(client_id, professional_id) do
    with %{id: id} <- Professionals.get_client_record_by_user(professional_id, client_id),
         %{tdee_kcal: tdee} = intake when is_integer(tdee) <- Professionals.get_current_intake(id),
         true <- Mehungry.Professionals.Pregnancy.pregnant?(intake) do
      tdee + Mehungry.Professionals.Pregnancy.extra_kcal(intake, Date.utc_today())
    else
      _ -> nil
    end
  end
end
