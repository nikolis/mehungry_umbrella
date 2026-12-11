defmodule MehungryWeb.CalendarLive.MealFormComponent do
  use MehungryWeb, :live_component

  import MehungryWeb.CoreComponents
  import Ecto.Query, only: [from: 2]

  alias Mehungry.History.UserMeal
  alias Mehungry.History.IngredientUserMeal

  alias Mehungry.Food
  alias Mehungry.History
  alias Mehungry.History.MealGroups
  alias MehungryWeb.CalendarLive.Components

  # Sent (via `send_update/2` from the ingredient picker's `select_function`)
  # when an ingredient row's ingredient changes: refresh just that row's unit
  # dropdown to the newly chosen ingredient's portions. This also re-renders the
  # row's `inputs_for` form, so we first stamp the picked `ingredient_id` into
  # the parent changeset — otherwise the re-rendered ingredient picker would
  # recompute its selected item from a changeset that hasn't caught up yet and
  # blank the selection.
  @impl true
  def update(%{ingredient_selected: {index, ingredient_id}}, socket) do
    picker = Food.unit_picker(ingredient_id, socket.assigns[:current_language] || "en")
    options = to_select_options(picker.options)

    socket =
      socket
      |> assign(
        :unit_options_by_index,
        Map.put(socket.assigns.unit_options_by_index, index, options)
      )
      |> update(:form, fn %{source: changeset} ->
        existing = Ecto.Changeset.get_assoc(changeset, :ingredient_user_meals)

        updated =
          List.update_at(existing, index, fn row_cs ->
            row_cs
            |> Ecto.Changeset.put_change(:ingredient_id, ingredient_id)
            |> start_on_default_unit(picker, planner?(socket))
          end)

        changeset
        |> Ecto.Changeset.put_assoc(:ingredient_user_meals, updated)
        |> to_form()
      end)

    {:ok, with_ingredient_kcal(socket)}
  end

  # The modal keeps this component mounted for the whole edit session, and the
  # parent LiveView re-renders it on unrelated state changes (navigation bumps
  # `invocations`, recipe reloads, presence/pubsub ticks). Rebuilding the
  # changeset from the base struct on each of those renders would wipe the user's
  # in-progress meal (ingredient, quantity, chosen portion/unit) mid-edit. So
  # initialize the form exactly once per open — keyed on the edited meal `id` —
  # and on later re-renders only refresh display-only assigns, preserving the
  # live form. (Re-opening the modal re-mounts the component, so `:init_id`
  # starts nil again and a fresh meal initializes normally.)
  @impl true
  def update(%{id: id, title: title, dates: dates, current_user: user} = assigns, socket) do
    if Map.has_key?(socket.assigns, :form) and socket.assigns[:init_id] == id do
      # Already initialized for this meal — keep the in-progress form; only
      # refresh display-only assigns (never the component `:id`, which the
      # `<.form>` uses as a stable DOM id).
      # `:recipes` too: the component's own list carries the meal's
      # `meal_only` recipes (see `with_meal_recipes/2`), the parent's does not.
      # `add_days` arrives as `false` outside the several-days mode; the
      # template reads it as a map or nil (`@add_days[:group]`).
      {:ok,
       socket
       |> assign(Map.drop(assigns, [:id, :recipes, :add_days]))
       |> assign(:add_days, Map.get(assigns, :add_days) || nil)}
    else
      init_form(assigns, socket, id, title, dates, user)
    end
  end

  defp init_form(assigns, socket, id, title, dates, user) do
    default_attrs = %{
      start_dt: dates.start,
      title: title,
      meal_type: Map.get(assigns, :meal_type),
      user_id: user.id
    }

    base_user_meal =
      case {id, assigns[:base_meal]} do
        # A group (client calendar): its meal, loaded by the page.
        {_id, %UserMeal{} = meal} ->
          seed_ingredient_unit_selections(meal)

        # `:add_days`: a new meal for several days (client calendar).
        {new, _} when new in [:new, :add_days] ->
          struct(UserMeal)

        {id, _} ->
          user.id
          |> History.get_user_meal_raw!(id)
          |> seed_ingredient_unit_selections()
      end

    recipes =
      assigns.current_user
      |> Food.list_user_recipes_for_selection()
      |> with_meal_recipes(base_user_meal)

    incomplete_user_meals = list_recipe_incomplete_user_meals(assigns.current_user)
    # Ingredient rows now pick an ingredient *portion* ("1 cup", "1 medium")
    # rather than only grams. Each row's dropdown is scoped to its ingredient's
    # portions (built in `unit_options/1`); `gram_options` is the fallback for a
    # row with no ingredient chosen yet, and `unit_options_by_index` caches the
    # per-row option lists so we don't re-query on every render.
    gram_options = gram_options()

    unit_options_by_index =
      build_unit_options_by_index(base_user_meal, assigns[:current_language] || "en")

    recipe_ids = Enum.map(recipes, fn x -> x.id end)

    recipe_user_meal_ids =
      case incomplete_user_meals do
        [] ->
          []

        other ->
          Enum.map(other, fn x -> x.id end)
      end

    socket =
      socket
      |> assign(assigns)
      |> assign(:recipe_user_meal_ids, recipe_user_meal_ids)
      |> assign(:recipe_user_meals, incomplete_user_meals)
      |> assign(:recipes, recipes)
      |> then(fn s ->
        # On a nutritionist's client Plan, recipes holding one of the client's
        # allergies are marked in the picker before one is chosen (6-A).
        warnings =
          case assigns[:allergies] do
            nil -> %{}
            allergies -> Mehungry.Professionals.CalendarAllergens.recipe_hits(recipes, allergies)
          end

        {items, meta} =
          Components.recipe_picker(recipes, warnings, assigns[:current_language] || "en")

        assign(s, recipe_items: items, recipe_meta: meta)
      end)
      |> assign(:gram_options, gram_options)
      |> assign(:unit_options_by_index, unit_options_by_index)
      |> assign(:user_meal, base_user_meal)
      |> assign(:recipe_ids, recipe_ids)
      |> assign(:mode, initial_mode(id, base_user_meal))
      |> assign(:day_label, day_label(dates[:start]))
      # Errors show only once a save was tried (see "validate").
      |> assign(:submitted, false)
      |> assign(:save_error, nil)
      |> assign(:save_error_kind, nil)
      |> assign(:implausible, [])
      |> assign(:read_only, Map.get(assigns, :read_only, false))
      # 9-A: the bedtime snack is offered as a meal type for gestational diabetes.
      |> assign(:bedtime_slot, Map.get(assigns, :bedtime_slot, false) == true)
      # "Add to several days" (client calendar): %{meal_type, days, open, taken}
      # or nil. The chosen days start empty.
      |> assign(:add_days, Map.get(assigns, :add_days) || nil)
      |> assign(:selected_days, MapSet.new((assigns[:add_days] || %{})[:selected] || []))
      # Marks the form as initialized for this meal so subsequent parent
      # re-renders preserve it (see update/2) instead of rebuilding from base.
      |> assign(:init_id, id)

    {:ok,
     socket
     |> assign(:nutrient_ingredients, %{})
     |> init(base_user_meal, default_attrs)
     |> with_ingredient_kcal()}
  end

  @doc """
  The whole meal's kcal as the rows stand (5-H: a live total), from the same
  per-row figures the rows show; nil while no row has one. Removed rows don't
  count.
  """
  def meal_kcal(form, recipes, ingredient_kcal) do
    rows = fn assoc ->
      case form do
        %{source: %Ecto.Changeset{} = cs} -> Ecto.Changeset.get_assoc(cs, assoc)
        _ -> []
      end
      |> Enum.map(fn
        %Ecto.Changeset{} = row -> Ecto.Changeset.apply_changes(row)
        row -> row
      end)
      |> Enum.with_index()
      |> Enum.reject(fn {row, _i} -> Map.get(row, :delete) == true end)
    end

    recipe_kcal =
      for {row, _i} <- rows.(:recipe_user_meals),
          kcal =
            MehungryWeb.CalendarLive.Components.eaten_kcal(
              recipes,
              row.recipe_id,
              row.consume_portions
            ),
          is_number(kcal),
          do: kcal

    ingredient_kcal =
      for {_row, i} <- rows.(:ingredient_user_meals),
          kcal = Map.get(ingredient_kcal || %{}, i),
          is_number(kcal),
          do: kcal

    case recipe_kcal ++ ingredient_kcal do
      [] -> nil
      all -> round(Enum.sum(all))
    end
  end

  # "≈ N kcal" under each ingredient row, like the recipe rows have: the row's
  # quantity × unit through the calendar's own nutrient path. Ingredients are
  # loaded once per open dialog (this runs on every change).
  defp with_ingredient_kcal(socket) do
    rows =
      case socket.assigns[:form] do
        %{source: %Ecto.Changeset{} = cs} -> Ecto.Changeset.get_assoc(cs, :ingredient_user_meals)
        _ -> []
      end
      |> Enum.map(fn
        %Ecto.Changeset{} = row -> Ecto.Changeset.apply_changes(row)
        row -> row
      end)

    cache =
      rows
      |> Enum.map(& &1.ingredient_id)
      |> Enum.reject(&is_nil/1)
      |> Enum.reduce(socket.assigns[:nutrient_ingredients] || %{}, fn id, acc ->
        Map.put_new_lazy(acc, id, fn -> History.load_ingredient_for_nutrients(id) end)
      end)

    kcal =
      rows
      |> Enum.with_index()
      |> Map.new(fn {row, i} ->
        {i, History.ingredient_row_kcal(Map.get(cache, row.ingredient_id), row)}
      end)

    assign(socket, nutrient_ingredients: cache, ingredient_kcal: kcal)
  end

  # Seeds each persisted ingredient row's virtual `unit_selection` from its
  # stored FKs so the unit dropdown shows the right option when editing.
  defp seed_ingredient_unit_selections(%UserMeal{ingredient_user_meals: iums} = meal)
       when is_list(iums) do
    %{
      meal
      | ingredient_user_meals:
          Enum.map(iums, fn ium ->
            %{ium | unit_selection: IngredientUserMeal.unit_selection_value(ium)}
          end)
    }
  end

  defp seed_ingredient_unit_selections(meal), do: meal

  # A meal can use a recipe the picker list leaves out — an adapted copy made
  # for this one meal (`meal_only`). Add those, or the dialog shows the recipe
  # field empty and the meal looks like it has no recipe.
  defp with_meal_recipes(recipes, %UserMeal{recipe_user_meals: rums}) when is_list(rums) do
    listed = MapSet.new(recipes, & &1.id)

    missing =
      rums
      |> Enum.map(& &1.recipe_id)
      |> Enum.reject(&(is_nil(&1) or MapSet.member?(listed, &1)))
      |> Enum.uniq()

    recipes ++ Food.list_recipes_for_selection_by_ids(missing)
  end

  defp with_meal_recipes(recipes, _meal), do: recipes

  # Precomputes the per-row unit dropdown options keyed by the row's `inputs_for`
  # index (its position in the ingredient list). New meals have no persisted rows
  # yet, so the map starts empty and rows fall back to `gram_options`.
  defp build_unit_options_by_index(%UserMeal{ingredient_user_meals: iums}, locale)
       when is_list(iums) do
    iums
    |> Enum.with_index()
    |> Map.new(fn {ium, idx} ->
      {idx, unit_options(ium.ingredient_id, locale, IngredientUserMeal.unit_selection_value(ium))}
    end)
  end

  defp build_unit_options_by_index(_meal, _locale), do: %{}

  # The unit dropdown options for an ingredient. The picker is built in the core
  # `Food` context (`Food.unit_picker/3`; the `/api/v1/ingredients/search?source=
  # local` endpoint uses its batched twin `Food.unit_pickers/2`) so the two stay
  # in lockstep;
  # here we only project each option onto the `{value_string, label}` tuple the
  # `SelectComponent` expects, where the value is the signed `unit_selection`.
  defp unit_options(ingredient_id, locale, keep) do
    ingredient_id
    |> Food.unit_picker(locale, keep)
    |> Map.fetch!(:options)
    |> to_select_options()
  end

  # A newly picked ingredient starts on its natural portion ("1 medium"), or on
  # 100 g when it has none — unless the row already holds a unit this
  # ingredient offers. A nutritionist planning a client's day always starts in
  # grams (9-C): a per-food default ("slice", "medium whole") turned a typed
  # "40" meant as grams into 40 slices of bread.
  defp start_on_default_unit(row_cs, picker, planner?) do
    current = Ecto.Changeset.get_field(row_cs, :unit_selection)

    {default, grams?} =
      if planner? and picker[:grams],
        do: {picker.grams, true},
        else: {picker.default, picker.default_grams?}

    if current && Enum.any?(picker.options, &(&1.unit_selection == current)) do
      row_cs
    else
      # The unit changed, so the old amount means nothing (100 g of rice must
      # not become 100 bananas): start at 100 g, or at one portion.
      row_cs
      |> Ecto.Changeset.put_change(:unit_selection, default)
      # The real unit fields too, so the kcal preview uses the new food's unit.
      |> IngredientUserMeal.put_unit_selection(default)
      |> Ecto.Changeset.put_change(:quantity, if(grams?, do: 100.0, else: 1.0))
    end
  end

  # The dialog is open on someone else's calendar: a nutritionist planning a
  # client's meals (the client calendar passes `actor_id`).
  defp planner?(socket) do
    actor = socket.assigns[:actor_id]
    actor != nil and actor != socket.assigns.current_user.id
  end

  defp gram_options do
    Food.gram_unit_options() |> to_select_options()
  end

  defp to_select_options(options) do
    Enum.map(options, fn %{unit_selection: value, label: label} ->
      {Integer.to_string(value), label}
    end)
  end

  # New meals open on the recipe tab; when editing, open on whichever tab has the
  # meal's content so it's visible without hunting for the right tab.
  defp initial_mode(new, _base) when new in [:new, :add_days], do: "recipe"

  defp initial_mode(_id, base) do
    if Enum.empty?(base.recipe_user_meals) and not Enum.empty?(base.ingredient_user_meals) do
      "ingredient"
    else
      "recipe"
    end
  end

  defp init(socket, base, default_attrs) do
    changeset = UserMeal.changeset(base, default_attrs)
    existing_recipes = Ecto.Changeset.get_assoc(changeset, :recipe_user_meals)
    existing_ingredients = Ecto.Changeset.get_assoc(changeset, :ingredient_user_meals)

    # Only seed empty starter rows for a genuinely new meal (nothing on either
    # side). Keying on recipes alone would wipe an ingredient-only meal's loaded
    # ingredients when editing it.
    changeset =
      if Enum.empty?(existing_recipes) and Enum.empty?(existing_ingredients) do
        Ecto.Changeset.put_assoc(changeset, :ingredient_user_meals, [new_ingredient_row()])
        |> Ecto.Changeset.put_assoc(:recipe_user_meals, [new_recipe_row()])
      else
        changeset
      end

    assign(socket,
      base: base,
      form: to_form(changeset),
      # Reset form for LV
      id: "form-#{System.unique_integer()}"
    )
  end

  # A past day's meal is shown read-only (the page also refuses to save it).
  def handle_event("submit", _params, %{assigns: %{read_only: true}} = socket),
    do: {:noreply, socket}

  def handle_event("submit", %{"user_meal" => user_meal_params} = params, socket) do
    # Both tabs are submitted; the empty starter row each tab carries is not
    # part of the meal.
    user_meal_params =
      user_meal_params
      |> drop_blank_rows()
      # Whose calendar this is comes from the page (the signed-in person, or the
      # client the nutritionist was authorized for), never from the form: the
      # hidden `user_id` field could be edited to write onto anyone's calendar.
      |> Map.put("user_id", socket.assigns.current_user.id)

    socket =
      socket
      |> assign(:submitted, true)
      |> assign(:params, user_meal_params)
      # "Adapt to macros" on a recipe row submits the form with the row index:
      # save first, then the page opens the adapter for that row's recipe.
      |> assign(:then_adapt, adapt_recipe_id(params["then_adapt"], user_meal_params))

    cond do
      not has_item?(user_meal_params) ->
        {:noreply,
         assign(socket,
           save_error: gettext("Pick a recipe or an ingredient first."),
           save_error_kind: :nothing_picked
         )}

      # The recipe id comes from the page: one the calendar's owner can't see
      # (someone's private recipe) is never put on the meal.
      unviewable_recipe?(user_meal_params, socket.assigns.current_user) ->
        {:noreply,
         assign(socket,
           save_error: gettext("That recipe isn't available."),
           save_error_kind: :details
         )}

      true ->
        # A nutritionist planning a client's day is asked before an amount that
        # can't be meant: 40 slices of bread, 150 tomatoes (9-C).
        warnings =
          if params["confirm_implausible"] == "true", do: [], else: implausible_amounts(socket)

        if warnings == [],
          do: save_user_meal(socket, socket.assigns.live_action, user_meal_params),
          else: {:noreply, assign(socket, :implausible, warnings)}
    end
  end

  defp unviewable_recipe?(params, user) do
    params
    |> Map.get("recipe_user_meals", %{})
    |> Map.values()
    |> Enum.any?(fn row ->
      case Integer.parse(to_string(row["recipe_id"])) do
        {id, ""} ->
          not Food.can_view_recipe?(Mehungry.Repo.get(Mehungry.Food.Recipe, id), user)

        _ ->
          false
      end
    end)
  end

  # Day picker ("Add to several days"): toggle one day, or a shortcut.
  def handle_event("toggle_day", %{"date" => date}, socket) do
    with %{open: open} <- socket.assigns.add_days,
         {:ok, day} <- Date.from_iso8601(date),
         true <- day in open do
      selected = socket.assigns.selected_days

      selected =
        if MapSet.member?(selected, day),
          do: MapSet.delete(selected, day),
          else: MapSet.put(selected, day)

      {:noreply, socket |> assign(:selected_days, selected) |> clear_day_error()}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("pick_days", %{"which" => which}, socket) do
    case socket.assigns.add_days do
      %{open: open} ->
        days =
          case which do
            "weekdays" -> Enum.filter(open, &(Date.day_of_week(&1) <= 5))
            "all" -> open
            _ -> []
          end

        {:noreply, socket |> assign(:selected_days, MapSet.new(days)) |> clear_day_error()}

      nil ->
        {:noreply, socket}
    end
  end

  # The group dialog's other two actions.
  def handle_event("ungroup", _params, socket) do
    with %{group: %{id: group_id}, meal_type: meal_type} <- socket.assigns.add_days do
      {:ok, _} = MealGroups.ungroup(socket.assigns.current_user.id, group_id)

      send(
        self(),
        {:meal_saved,
         %{
           added:
             gettext("The %{meal} days are separate meals now.",
               meal: meal_label(meal_type)
             )
         }}
      )
    end

    {:noreply, socket}
  end

  def handle_event("delete_group", _params, socket) do
    with %{group: %{id: group_id}, meal_type: meal_type} <- socket.assigns.add_days do
      {:ok, n} = MealGroups.delete(socket.assigns.current_user.id, group_id)

      send(
        self(),
        {:meal_saved,
         %{
           added:
             ngettext(
               "Removed %{meal} from %{count} day.",
               "Removed %{meal} from %{count} days.",
               n,
               meal: meal_label(meal_type)
             )
         }}
      )
    end

    {:noreply, socket}
  end

  def handle_event("set_mode", %{"mode" => mode}, socket) do
    socket = assign(socket, :mode, mode)
    {:noreply, socket}
  end

  def handle_event("set_meal_type", %{"meal_type" => meal_type}, socket) do
    meal_type = if meal_type == "unsorted", do: nil, else: meal_type

    socket =
      update(socket, :form, fn %{source: changeset} ->
        changeset
        |> Ecto.Changeset.put_change(:meal_type, meal_type)
        |> to_form()
      end)

    {:noreply, socket}
  end

  def handle_event("new_recipe", _params, socket) do
    socket =
      update(socket, :form, fn %{source: changeset} ->
        existing = Ecto.Changeset.get_assoc(changeset, :recipe_user_meals)

        changeset =
          Ecto.Changeset.put_assoc(changeset, :recipe_user_meals, existing ++ [new_recipe_row()])

        to_form(changeset)
      end)

    {:noreply, socket}
  end

  def handle_event("new_ingredient", _params, socket) do
    socket =
      update(socket, :form, fn %{source: changeset} ->
        existing = Ecto.Changeset.get_assoc(changeset, :ingredient_user_meals)

        changeset =
          Ecto.Changeset.put_assoc(
            changeset,
            :ingredient_user_meals,
            existing ++ [new_ingredient_row()]
          )

        to_form(changeset)
      end)

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate", %{"user_meal" => user_meal_params}, socket) do
    changeset =
      Map.get(socket.assigns, :user_meal, %UserMeal{})
      |> History.change_user_meal(user_meal_params)
      |> Map.put(:action, if(socket.assigns[:submitted], do: :validate))
      |> with_starter_rows()

    socket =
      socket
      |> assign(:form, to_form(changeset))
      |> clear_resolved_error(user_meal_params)
      # A changed amount is asked about again on the next save.
      |> assign(:implausible, [])
      |> with_ingredient_kcal()

    {:noreply, assign(socket, :changeset, changeset)}
  end

  @impl true
  def handle_event("delete_ingredient_record", %{"index" => index}, socket) do
    index = String.to_integer(index)

    socket =
      update(socket, :form, fn %{source: changeset} ->
        existing = Ecto.Changeset.get_assoc(changeset, :ingredient_user_meals)
        {to_delete, rest} = List.pop_at(existing, index)

        ingredient_user_meals =
          if Ecto.Changeset.change(to_delete).data.id do
            List.replace_at(existing, index, Ecto.Changeset.change(to_delete, delete: true))
          else
            rest
          end

        changeset
        |> Ecto.Changeset.put_assoc(:ingredient_user_meals, ingredient_user_meals)
        |> to_form()
      end)

    {:noreply, socket}
  end

  @impl true
  def handle_event("delete_recipe_record", %{"index" => index}, socket) do
    index = String.to_integer(index)

    socket =
      update(socket, :form, fn %{source: changeset} ->
        existing = Ecto.Changeset.get_assoc(changeset, :recipe_user_meals)
        {to_delete, rest} = List.pop_at(existing, index)

        recipe_user_meals =
          if Ecto.Changeset.change(to_delete).data.id do
            List.replace_at(existing, index, Ecto.Changeset.change(to_delete, delete: true))
          else
            rest
          end

        changeset
        |> Ecto.Changeset.put_assoc(:recipe_user_meals, recipe_user_meals)
        |> to_form()
      end)

    {:noreply, socket}
  end

  def get_recipe_user_meal_values(form) do
    if is_nil(form.params["recipe_user_meals"]) do
      Enum.map(form.data.recipe_user_meals, fn x -> x.recipe.id end)
    else
      form.params["recipe_user_meals"]
    end
  end

  # A group's days are rewritten from the dialog's rows: rows the person
  # removed go, and no row keeps the id of the meal it was read from.
  defp fresh_rows(params) do
    Enum.reduce(
      ~w(recipe_user_meals ingredient_user_meals free_food_user_meals),
      params,
      fn key, acc ->
        case acc[key] do
          rows when is_map(rows) ->
            kept =
              rows
              |> Enum.reject(fn {_i, row} -> to_string(row["delete"]) == "true" end)
              |> Map.new(fn {i, row} ->
                {i, Map.drop(row, ["id", "user_meal_id", "delete", "consume_recipe_user_meals"])}
              end)

            Map.put(acc, key, kept)

          _ ->
            acc
        end
      end
    )
  end

  defp save_user_meal(socket, :edit, user_meal_params) do
    # Who saved it: the client on their own calendar, or the nutritionist on the
    # client's (`actor_id`). A client's change to a planned meal is stamped (8-D).
    changed_by = socket.assigns[:actor_id] || socket.assigns.current_user.id

    case History.update_user_meal(socket.assigns.user_meal, user_meal_params,
           changed_by: changed_by
         ) do
      {:ok, %{id: meal_id}} when is_integer(socket.assigns.then_adapt) ->
        send(
          self(),
          {:meal_saved_then_adapt, %{meal_id: meal_id, recipe_id: socket.assigns.then_adapt}}
        )

        {:noreply, socket}

      {:ok, _user_meal} ->
        # Notify the parent to reload meals + close the modal via push_patch,
        # instead of push_navigate — a full remount would reset the calendar's
        # client-side accordion (JS-toggled `copen`) state.
        send(
          self(),
          {:meal_saved,
           %{return_to: socket.assigns.return_to, flash: "User Meal updated successfully"}}
        )

        {:noreply, socket}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, show_save_error(socket, changeset)}
    end
  end

  # Several days (client calendar): a new group on two or more days (one day is
  # an ordinary meal), or an edit of an existing group (`History.MealGroups`).
  # The slot is fixed by the page, the days come from the picker.
  defp save_user_meal(socket, action, user_meal_params)
       when action in [:add_days, :edit_group] do
    %{meal_type: meal_type} = add_days = socket.assigns.add_days
    days = socket.assigns.selected_days |> MapSet.to_list() |> Enum.sort(Date)
    user_id = socket.assigns.current_user.id
    added_by = socket.assigns[:actor_id] || user_id

    attrs =
      user_meal_params
      |> Map.drop(["start_dt", "end_dt", "id"])
      |> Map.put("meal_type", meal_type)
      |> fresh_rows()

    result =
      case add_days do
        %{group: %{id: group_id}} ->
          MealGroups.update(user_id, group_id, attrs, days, added_by: added_by)

        _ when length(days) >= 2 ->
          MealGroups.create(attrs, days, added_by: added_by)

        _ ->
          History.create_user_meal_on_days(attrs, days, added_by: added_by)
      end

    case result do
      {:ok, _meals} ->
        message =
          if add_days[:group],
            do: updated_message(meal_type, days),
            else: added_message(meal_type, days)

        send(self(), {:meal_saved, %{added: message}})
        {:noreply, socket}

      {:error, :no_days} ->
        {:noreply,
         assign(socket,
           save_error: gettext("Choose at least one day."),
           save_error_kind: :no_days
         )}

      {:error, :past_day} ->
        {:noreply,
         assign(socket,
           save_error: gettext("Past days can't be changed."),
           save_error_kind: :details
         )}

      {:error, :not_found} ->
        {:noreply,
         assign(socket,
           save_error: gettext("This group no longer exists."),
           save_error_kind: :details
         )}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, show_save_error(socket, changeset)}
    end
  end

  defp save_user_meal(socket, :new, user_meal_params) do
    # Only the day matters (meals start at midnight). After a failed save the
    # form re-renders the field as "2026-12-09T00:00:00", so keep the date part.
    start_dt = user_meal_params["start_dt"] |> to_string() |> String.slice(0, 10)

    case NaiveDateTime.from_iso8601(start_dt <> " 00:00:00") do
      {:ok, dt} ->
        user_meals_params = %{user_meal_params | "start_dt" => dt}

        # Who adds it: the person on their own calendar, the nutritionist on a
        # client's (the client calendar passes `actor_id`).
        case History.create_user_meal(user_meals_params,
               added_by: socket.assigns[:actor_id] || socket.assigns.current_user.id
             ) do
          {:ok, _user_meal} ->
            # See :edit above — patch back rather than remount to preserve accordion state.
            send(self(), {:meal_saved, %{return_to: socket.assigns.return_to, flash: nil}})

            {:noreply,
             MehungryWeb.GoogleAnalytics.track(socket, "add_to_meal_plan", %{
               meal_type: user_meal_params["meal_type"]
             })}

          {:error, %Ecto.Changeset{} = changeset} ->
            {:noreply, show_save_error(socket, changeset)}
        end

      {:error, _reason} ->
        changeset =
          socket.assigns.user_meal
          |> History.change_user_meal(user_meal_params)
          |> Map.put(:action, :insert)
          |> Ecto.Changeset.add_error(:start_dt, "is invalid")

        {:noreply,
         assign(socket,
           changeset: changeset,
           form: to_form(changeset),
           save_error:
             gettext("This meal has no valid date. Close it and add it from the calendar again.")
         )}
    end
  end

  # A failed save used to only stash the changeset, so its errors never
  # rendered and Save looked dead. Show them, plus one line saying what is
  # missing.
  defp show_save_error(socket, changeset) do
    changeset =
      changeset
      |> Map.put(:action, changeset.action || :insert)
      |> with_starter_rows()

    message =
      if has_item?(socket.assigns[:params] || %{}),
        do: gettext("Some details are missing — see the highlighted fields."),
        else: gettext("Pick a recipe or an ingredient first.")

    assign(socket,
      changeset: changeset,
      form: to_form(changeset),
      mode: tab_with_errors(changeset) || socket.assigns.mode,
      save_error: message,
      save_error_kind:
        if(has_item?(socket.assigns[:params] || %{}), do: :details, else: :nothing_picked)
    )
  end

  # The closed tab is only hidden, so a bad field there (a portion on the
  # Recipe tab while the Ingredient tab is open) was invisible after a failed
  # save. Open the tab that holds the error.
  defp tab_with_errors(changeset) do
    cond do
      rows_invalid?(changeset, :recipe_user_meals) -> "recipe"
      rows_invalid?(changeset, :ingredient_user_meals) -> "ingredient"
      true -> nil
    end
  end

  defp rows_invalid?(changeset, assoc) do
    changeset
    |> Ecto.Changeset.get_change(assoc, [])
    |> Enum.any?(&(&1.valid? == false))
  end

  # The recipe on the row whose "Adapt to macros" was pressed, as submitted
  # (the row's recipe may have been swapped before saving).
  defp adapt_recipe_id(index, params) when is_binary(index) do
    with %{} = row <- get_in(params, ["recipe_user_meals", index]),
         {id, ""} <- Integer.parse(to_string(row["recipe_id"])) do
      id
    else
      _ -> nil
    end
  end

  defp adapt_recipe_id(_index, _params), do: nil

  # "Pick a recipe or an ingredient first." stops applying the moment one is
  # picked; leaving it up looked like the pick had failed.
  defp clear_resolved_error(socket, params) do
    if socket.assigns[:save_error_kind] == :nothing_picked and has_item?(params),
      do: assign(socket, save_error: nil, save_error_kind: nil),
      else: socket
  end

  # Unsaved rows with nothing chosen (each tab's starter row) are dropped
  # before saving. Saved rows always stay, so their own errors still show.
  defp drop_blank_rows(params) do
    params
    |> drop_blank("recipe_user_meals", "recipe_id")
    |> drop_blank("ingredient_user_meals", "ingredient_id")
  end

  defp drop_blank(params, assoc, key) do
    case params[assoc] do
      rows when is_map(rows) ->
        kept =
          Map.reject(rows, fn {_i, row} -> row["id"] in [nil, ""] and row[key] in [nil, ""] end)

        Map.put(params, assoc, kept)

      _ ->
        params
    end
  end

  @doc false
  # Rows with something chosen, for the tab labels ("Recipe (1)").
  def picked_count(form, assoc, key) do
    form.source
    |> Ecto.Changeset.get_assoc(assoc)
    |> Enum.count(fn row_cs ->
      row_cs.action not in [:replace, :delete] and
        Ecto.Changeset.get_field(row_cs, :delete) != true and
        not is_nil(Ecto.Changeset.get_field(row_cs, key))
    end)
  end

  defp has_item?(params) do
    picked?(params["recipe_user_meals"], "recipe_id") or
      picked?(params["ingredient_user_meals"], "ingredient_id")
  end

  defp picked?(rows, key) when is_map(rows),
    do: Enum.any?(rows, fn {_i, row} -> row[key] not in [nil, ""] and row["delete"] != "true" end)

  defp picked?(_rows, _key), do: false

  # Only the open tab is submitted, so a changeset rebuilt from the params has
  # no rows for the other tab — switching to it would show nothing to fill in.
  # Give each side a starter row when it has none.
  defp with_starter_rows(changeset) do
    changeset
    |> ensure_row(:recipe_user_meals, new_recipe_row())
    |> ensure_row(:ingredient_user_meals, new_ingredient_row())
  end

  defp ensure_row(changeset, assoc, row) do
    if Ecto.Changeset.get_assoc(changeset, assoc) == [],
      do: Ecto.Changeset.put_assoc(changeset, assoc, [row]),
      else: changeset
  end

  # New rows start at one portion / one unit rather than blank fields.
  defp new_recipe_row, do: %{cooking_portions: 1, consume_portions: 1}
  defp new_ingredient_row, do: %{quantity: 1}

  # "Tuesday, December 8" / "Τρίτη 8 Δεκεμβρίου" — the day this meal is on.
  # The "Add to several days" picker: Mon–Sun toggles (past days disabled, a
  # dot on days that already have this meal) and Weekdays / Every day shortcuts
  # over the days still open.
  attr :add_days, :map, required: true
  attr :selected, :any, required: true
  attr :myself, :any, required: true
  attr :lang, :string, required: true

  def day_picker(assigns) do
    ~H"""
    <fieldset class="mb-3">
      <legend class="text-xs font-semibold text-parchment-dim uppercase tracking-wider mb-2">
        {gettext("Days")}
      </legend>
      <%!-- Seven equal columns: on a phone the week fits one row, Sunday
           included (5-H). --%>
      <div class="grid grid-cols-7 gap-1">
        <%= for day <- @add_days.days do %>
          <% open = day in @add_days.open %>
          <% on = MapSet.member?(@selected, day) %>
          <% taken = MapSet.member?(@add_days.taken, day) %>
          <% locked =
            match?(%{group: %{locked: _}}, @add_days) and
              MapSet.member?(@add_days.group.locked, day) and
              Date.compare(day, Date.utc_today()) != :lt %>
          <button
            type="button"
            phx-click="toggle_day"
            phx-value-date={Date.to_iso8601(day)}
            phx-target={@myself}
            disabled={!open}
            aria-pressed={to_string(on)}
            aria-label={day_aria(day, taken, open, locked)}
            title={taken && gettext("Already has a meal here — this one is added alongside")}
            class={[
              "relative min-w-0 px-0.5 py-1.5 rounded-lg text-xs font-medium transition-all text-center",
              cond do
                not open -> "bg-ink-panel2/40 text-parchment-dim/40 cursor-not-allowed"
                on -> "bg-paprika text-ink shadow"
                true -> "bg-ink-panel2 text-parchment-dim hover:text-parchment"
              end
            ]}
          >
            <span class="block">{short_day(day, @lang)}</span>
            <span class="block text-[0.65rem] opacity-80 tabular-nums">{day.day}</span>
            <span
              :if={taken}
              aria-hidden="true"
              class="absolute right-1 top-1 h-1.5 w-1.5 rounded-full bg-basil"
            ></span>
            <.icon
              :if={locked}
              name="hero-check-circle"
              class="absolute right-0.5 top-0.5 w-3 h-3 text-basil"
            />
          </button>
        <% end %>
      </div>
      <div class="mt-2 flex flex-wrap items-center gap-2 text-xs">
        <button
          :if={Enum.any?(@add_days.open, &(Date.day_of_week(&1) <= 5))}
          type="button"
          phx-click="pick_days"
          phx-value-which="weekdays"
          phx-target={@myself}
          class="rounded-full border border-ink-panel2 px-2.5 py-1 text-parchment-dim hover:text-parchment"
        >
          {gettext("Weekdays")}
        </button>
        <button
          type="button"
          phx-click="pick_days"
          phx-value-which="all"
          phx-target={@myself}
          class="rounded-full border border-ink-panel2 px-2.5 py-1 text-parchment-dim hover:text-parchment"
        >
          {gettext("Every day")}
        </button>
        <button
          :if={MapSet.size(@selected) > 0}
          type="button"
          phx-click="pick_days"
          phx-value-which="none"
          phx-target={@myself}
          class="px-1 text-parchment-dim hover:text-parchment underline underline-offset-2"
        >
          {gettext("Clear")}
        </button>
        <span
          :if={MapSet.size(@add_days.taken) > 0}
          class="inline-flex items-center gap-1 text-parchment-dim"
        >
          <span aria-hidden="true" class="h-1.5 w-1.5 rounded-full bg-basil"></span>
          {gettext("already has a meal — this one is added alongside")}
        </span>
      </div>
    </fieldset>
    """
  end

  defp day_aria(day, taken, open, locked) do
    name = MehungryWeb.DateFmt.strftime(day, "%A, %B %-d")

    cond do
      locked -> gettext("%{day} (already eaten — kept as it is)", day: name)
      not open -> gettext("%{day} (past)", day: name)
      taken -> gettext("%{day} (already has a meal)", day: name)
      true -> name
    end
  end

  # "Added to Lunch on Mon, Wed, Fri."
  defp added_message(meal_type, days) do
    lang = Gettext.get_locale(MehungryWeb.Gettext)

    gettext("Added to %{meal} on %{days}.",
      meal: MehungryWeb.MealTypeLabels.label(meal_type, lang),
      days: Enum.map_join(days, ", ", &short_day(&1, lang))
    )
  end

  # "Updated Lunch on Mon, Wed, Fri."
  defp updated_message(meal_type, days) do
    lang = Gettext.get_locale(MehungryWeb.Gettext)

    gettext("Updated %{meal} on %{days}.",
      meal: meal_label(meal_type),
      days: Enum.map_join(days, ", ", &short_day(&1, lang))
    )
  end

  defp meal_label(meal_type),
    do: MehungryWeb.MealTypeLabels.label(meal_type, Gettext.get_locale(MehungryWeb.Gettext))

  @doc false
  def short_day(%Date{} = day, lang),
    do: day |> MehungryWeb.CalendarLive.Calendar.Locale.day_name(lang) |> String.slice(0, 3)

  defp clear_day_error(socket) do
    if socket.assigns[:save_error_kind] == :no_days,
      do: assign(socket, save_error: nil, save_error_kind: nil),
      else: socket
  end

  defp day_label(start) do
    case meal_date(start) do
      %Date{} = date -> MehungryWeb.DateFmt.strftime(date, "%A, %B %-d")
      nil -> nil
    end
  end

  defp meal_date(%NaiveDateTime{} = dt), do: NaiveDateTime.to_date(dt)
  defp meal_date(%DateTime{} = dt), do: DateTime.to_date(dt)
  defp meal_date(%Date{} = d), do: d

  defp meal_date(s) when is_binary(s) do
    case Date.from_iso8601(String.slice(s, 0, 10)) do
      {:ok, d} -> d
      _ -> nil
    end
  end

  defp meal_date(_), do: nil

  defp list_recipe_incomplete_user_meals(user) do
    History.list_incomplete_user_meals2(user.id, nil)
  end

  # One food over this many kcal in one meal is not a portion anyone means.
  @implausible_row_kcal 1200
  # More than this many of a counted unit (slice, medium, cup…).
  @implausible_count 20
  # A day past this share of the client's target.
  @implausible_day_share 1.5

  @doc false
  # The lines to ask about before saving, or [] (planner only).
  def implausible_amounts(socket) do
    if planner?(socket) do
      rows = ingredient_rows(socket)
      names = row_names(socket, rows)
      kcal = socket.assigns[:ingredient_kcal] || %{}
      measures = measure_unit_ids(rows)

      row_lines =
        Enum.flat_map(rows, fn {row, i} ->
          name = names[row.ingredient_id] || gettext("This food")
          row_kcal = kcal[i]

          cond do
            is_number(row_kcal) and row_kcal > @implausible_row_kcal ->
              [gettext("%{food}: %{kcal} kcal in one meal", food: name, kcal: row_kcal)]

            is_number(row.quantity) and row.quantity > @implausible_count and
                not MapSet.member?(measures, row.measurement_unit_id) ->
              [
                gettext("%{food}: %{count} portions — did you mean grams?",
                  food: name,
                  count: MehungryWeb.NumFmt.num(row.quantity)
                )
              ]

            true ->
              []
          end
        end)

      allergy_lines(socket, rows, names) ++ row_lines ++ day_line(socket)
    else
      []
    end
  end

  # A food holding one of the client's allergies, or one they must always
  # avoid, is said before it is saved — with the reaction on file
  # ("anaphylaxis 2019"), not only in a toast afterwards (9-D).
  defp allergy_lines(socket, rows, names) do
    allergies = socket.assigns[:allergies]

    if Mehungry.Professionals.ClientAllergies.checkable?(allergies) do
      intolerances = Mehungry.Food.Allergens.intolerance_codes()
      cache = socket.assigns[:nutrient_ingredients] || %{}

      ingredient_hits =
        for {row, _i} <- rows,
            shown = names[row.ingredient_id],
            catalogue = (Map.get(cache, row.ingredient_id) || %{}) |> Map.get(:name),
            codes =
              Mehungry.Professionals.ClientAllergies.codes_in_names(
                Enum.reject([shown, catalogue], &is_nil/1),
                allergies
              ),
            codes = Enum.reject(codes, &(&1 in intolerances)),
            codes != [],
            do: {shown || catalogue, codes}

      recipe_hits = recipe_allergy_hits(socket, allergies, intolerances)

      for {food, codes} <- Enum.uniq(ingredient_hits ++ recipe_hits) do
        what = MehungryWeb.AllergenMarks.labels(codes)

        reactions =
          codes
          |> Enum.map(&Mehungry.Professionals.ClientAllergies.reaction_for(allergies, &1))
          |> Enum.reject(&is_nil/1)
          |> Enum.uniq()

        case reactions do
          [] ->
            gettext("⚠ %{food}: the client must avoid %{what}", food: food, what: what)

          _ ->
            gettext("⚠ %{food}: the client must avoid %{what} (%{reaction})",
              food: food,
              what: what,
              reaction: Enum.join(reactions, "; ")
            )
        end
      end
    else
      []
    end
  end

  defp recipe_allergy_hits(socket, allergies, intolerances) do
    ids =
      case socket.assigns[:form] do
        %{source: %Ecto.Changeset{} = cs} -> Ecto.Changeset.get_assoc(cs, :recipe_user_meals)
        _ -> []
      end
      |> Enum.map(fn
        %Ecto.Changeset{} = row -> Ecto.Changeset.apply_changes(row)
        row -> row
      end)
      |> Enum.reject(&(Map.get(&1, :delete) == true or is_nil(&1.recipe_id)))
      |> Enum.map(& &1.recipe_id)

    recipes = Enum.filter(socket.assigns[:recipes] || [], &(&1.id in ids))
    hits = Mehungry.Professionals.CalendarAllergens.recipe_hits(recipes, allergies)

    for r <- recipes,
        codes = Enum.reject(Map.get(hits, r.id, []), &(&1 in intolerances)),
        codes != [],
        do: {r.title, codes}
  end

  defp day_line(socket) do
    upper = target_upper(socket.assigns[:calorie_target])
    others = socket.assigns[:day_kcal_others]

    meal =
      meal_kcal(socket.assigns.form, socket.assigns.recipes, socket.assigns[:ingredient_kcal])

    if is_number(upper) and is_number(meal) do
      day = round((others || 0) + meal)

      if day > upper * @implausible_day_share,
        do: [
          gettext(
            "The day would reach %{kcal} kcal, more than 150% of the target (%{target} kcal).",
            kcal: day,
            target: upper
          )
        ],
        else: []
    else
      []
    end
  end

  # Weights and volumes (250 ml, 120 g) are measured, not counted: only a
  # count of slices, pieces, cups or portions can be "too many".
  @measure_units ~w(gram g grams kg kilogram milligram mg microgram ml milliliter liter l oz ounces
                    fluid_ounce lb) ++ ["fl oz"]

  defp measure_unit_ids(rows) do
    ids = rows |> Enum.map(fn {row, _} -> row.measurement_unit_id end) |> Enum.reject(&is_nil/1)

    from(u in Mehungry.Food.MeasurementUnit,
      where: u.id in ^ids and u.name in ^@measure_units,
      select: u.id
    )
    |> Mehungry.Repo.all()
    |> MapSet.new()
  end

  defp target_upper(%{max: max}) when is_number(max), do: max
  defp target_upper(target) when is_number(target) and target > 0, do: target
  defp target_upper(_), do: nil

  defp ingredient_rows(socket) do
    case socket.assigns[:form] do
      %{source: %Ecto.Changeset{} = cs} -> Ecto.Changeset.get_assoc(cs, :ingredient_user_meals)
      _ -> []
    end
    |> Enum.map(fn
      %Ecto.Changeset{} = row -> Ecto.Changeset.apply_changes(row)
      row -> row
    end)
    |> Enum.with_index()
    |> Enum.reject(fn {row, _i} -> Map.get(row, :delete) == true or is_nil(row.ingredient_id) end)
  end

  # The names the grid shows (Greek in a Greek workspace), else the catalogue's.
  defp row_names(socket, rows) do
    ids = rows |> Enum.map(fn {row, _} -> row.ingredient_id end) |> Enum.uniq()
    shown = Food.workspace_ingredient_names(ids, socket.assigns[:current_language] || "en")
    cache = socket.assigns[:nutrient_ingredients] || %{}

    Map.new(ids, fn id ->
      {id, shown[id] || (Map.get(cache, id) || %{}) |> Map.get(:name)}
    end)
  end
end
