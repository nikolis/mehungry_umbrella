defmodule MehungryWeb.MealBlueprintLive.Editor do
  @moduledoc """
  Full-page editor for one blueprint.

  A blueprint is a **single typical day** — a generic daily ration. The editor
  therefore authors only one day; on submit that day is fanned out across the 7
  identical `BlueprintDay` rows the generation/calendar pipeline still expects
  (`fan_out_days/2`).

  Three levels of targets:

  * **Blueprint** — an optional disease/`Health.Condition` (native select). Picking
    one auto-suggests that condition's recommended bioactive compounds into the
    compound picker (`Health` links conditions to compounds only, so nutrients
    stay manual) — plus required nutrients and required compounds, each a
    searchable chip multi-select sourced from the DB (persisted as name arrays),
    and free-text preferred/avoid foods.
  * **Day** — the typical day's calorie aim and a single macro percentage split
    (protein / carbs / fats, always totalling 100 %) shared by every meal slot.
    Authored once (bound to the first meal's macro fields) and fanned out onto
    every meal of every stored day by `fan_out_days/2` on save.
  * **Meal** — a per-slot note (the only genuinely per-meal field), one row per
    calendar meal slot.

  The two chip pickers are managed as server events (`add_tag` / `remove_tag` /
  `search_tag`) on the working changeset — an apply-changes-then-rebuild pattern —
  and each renders hidden `name[...][]` inputs so the selections survive form submit.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Accounts
  alias Mehungry.Food
  alias Mehungry.Health
  alias Mehungry.MealBlueprints

  # ── render ────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-ink text-parchment pb-20">
      <div class="container max-w-3xl mx-auto px-4 py-8">
        <div class="flex items-center justify-between mb-6">
          <div class="min-w-0">
            <MehungryWeb.NutritionistNav.breadcrumbs
              class="mb-1"
              items={[
                {gettext("Blueprints"), ~p"/nutritionist/blueprints"},
                {@blueprint.name, nil}
              ]}
            />
            <h1 class="text-2xl font-display font-medium text-parchment truncate">
              {@blueprint.name}
            </h1>
          </div>
        </div>

        <.form for={@form} id="blueprint-form" phx-change="validate" phx-submit="save">
          <div class="bg-ink-panel rounded-xl border border-ink-panel2 p-4 mb-4 space-y-4">
            <div>
              <label class="block text-sm text-parchment-dim mb-1">{gettext("Name")}</label>
              <input
                type="text"
                name={@form[:name].name}
                value={@form[:name].value}
                placeholder={gettext("Template name")}
                class="w-full rounded-lg bg-ink border border-ink-panel2 text-parchment text-sm px-3 py-2"
              />
              <p :for={msg <- name_errors(@form)} class="text-paprika text-xs mt-1">{msg}</p>
            </div>

            <div>
              <label class="block text-sm text-parchment-dim mb-1">{gettext("Visibility")}</label>
              <select
                name="blueprint[visibility]"
                class="w-full rounded-lg bg-ink border border-ink-panel2 text-parchment text-sm px-3 py-2"
              >
                <option value="private" selected={@form[:visibility].value in [nil, "private"]}>
                  {gettext("Private — only you can see it")}
                </option>
                <option value="public" selected={@form[:visibility].value == "public"}>
                  {gettext("Public — browsable & shareable")}
                </option>
              </select>
              <p
                :if={@blueprint.visibility == "public" && @blueprint.slug}
                class="text-parchment-dim text-xs mt-1"
              >
                {gettext("Public page:")}
                <.link
                  navigate={~p"/blueprints/#{@blueprint.slug}"}
                  class="text-basil hover:underline"
                >
                  /blueprints/{@blueprint.slug}
                </.link>
              </p>
            </div>

            <div>
              <label class="block text-sm text-parchment-dim mb-1">{gettext("Condition (disease)")}</label>
              <select
                name="blueprint[condition_id]"
                class="w-full rounded-lg bg-ink border border-ink-panel2 text-parchment text-sm px-3 py-2"
              >
                <option value="">{pgettext("condition", "None")}</option>
                <option
                  :for={{id, name} <- @condition_items}
                  value={id}
                  selected={to_string(@form[:condition_id].value) == id}
                >
                  {name}
                </option>
              </select>
              <p class="text-parchment-dim text-xs mt-1">
                {gettext(
                  "Everything in this panel applies across every day. Selecting a condition suggests its recommended compounds below."
                )}
              </p>
            </div>

            <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
              <.tag_multiselect
                form={@form}
                field={:required_nutrients}
                pct_field={:required_nutrient_pcts}
                mode_field={:required_nutrient_modes}
                units={@nutrient_units}
                label={gettext("Required nutrients (≥ % of calories or per-day amount)")}
                placeholder={gettext("Search nutrients…")}
                tone={:required}
                active_search={@active_search}
              />
              <.tag_multiselect
                form={@form}
                field={:avoid_nutrients}
                pct_field={:avoid_nutrient_pcts}
                mode_field={:avoid_nutrient_modes}
                units={@nutrient_units}
                label={gettext("Avoid nutrients (≤ % of calories or per-day amount)")}
                placeholder={gettext("Search nutrients…")}
                tone={:avoid}
                active_search={@active_search}
              />
              <.tag_multiselect
                form={@form}
                field={:required_compounds}
                label={gettext("Required compounds")}
                placeholder={gettext("Search compounds…")}
                tone={:required}
                active_search={@active_search}
              />
              <.tag_multiselect
                form={@form}
                field={:avoid_compounds}
                label={gettext("Avoid compounds")}
                placeholder={gettext("Search compounds…")}
                tone={:avoid}
                active_search={@active_search}
              />
            </div>

            <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
              <div>
                <label class="block text-sm text-parchment-dim mb-1">{gettext("Preferred foods")}</label>
                <input
                  type="text"
                  name={@form[:preferred_foods].name}
                  value={tags_value(@form[:preferred_foods].value)}
                  placeholder={gettext("nuts, dairy, eggs, meat")}
                  phx-debounce="blur"
                  class="w-full rounded-lg bg-ink border border-ink-panel2 text-parchment text-sm px-3 py-2"
                />
              </div>
              <div>
                <label class="block text-sm text-parchment-dim mb-1">{gettext("Avoid foods")}</label>
                <input
                  type="text"
                  name={@form[:avoid_foods].name}
                  value={tags_value(@form[:avoid_foods].value)}
                  placeholder={gettext("onion, garlic, wheat")}
                  phx-debounce="blur"
                  class="w-full rounded-lg bg-ink border border-ink-panel2 text-parchment text-sm px-3 py-2"
                />
              </div>
            </div>
          </div>

          <%!-- A blueprint is a single *typical day* — a generic daily ration. We
                author only the first day here; on save it is fanned out across the
                7 identical days the generation/calendar pipeline still expects
                (`fan_out_days/2`). --%>
          <.inputs_for :let={df} field={@form[:days]}>
            <div
              :if={df.index == 0}
              class="bg-ink-panel rounded-xl border border-ink-panel2 mb-3 px-4 py-4 space-y-4"
            >
              <div class="flex items-center justify-between">
                <span class="font-semibold text-parchment">{gettext("Typical day")}</span>
                <span class="text-parchment-dim text-xs">{gettext("5 meals")}</span>
              </div>

              <input type="hidden" name={df[:day_index].name} value={df[:day_index].value} />

              <.input
                field={df[:total_calorie_target]}
                type="number"
                label={gettext("Total calorie aim (day)")}
                min="0"
              />

              <%!-- One macro split for the whole day (protein/carbs/fats as % of
                    the day's energy, always totalling 100). Bound to the first
                    meal's macro fields; `fan_out_days/2` copies it onto every meal
                    slot of every stored day on save. --%>
              <div class="rounded-lg border border-ink-panel2 p-3">
                <label class="block text-sm text-parchment-dim mb-2">{gettext("Daily macro split")}</label>
                <.inputs_for :let={mf} field={df[:meals]}>
                  <div :if={mf.index == 0}>
                    <div class="grid grid-cols-3 gap-2">
                      <.input
                        field={mf[:protein_pct]}
                        type="number"
                        step="1"
                        min="0"
                        max="100"
                        label={gettext("Protein %")}
                      />
                      <.input
                        field={mf[:carbs_pct]}
                        type="number"
                        step="1"
                        min="0"
                        max="100"
                        label={gettext("Carbs %")}
                      />
                      <.input
                        field={mf[:fats_pct]}
                        type="number"
                        step="1"
                        min="0"
                        max="100"
                        label={gettext("Fats %")}
                      />
                    </div>

                    <p class={[
                      "text-xs mt-1",
                      if(macro_total(mf) == 100, do: "text-parchment-dim", else: "text-paprika")
                    ]}>
                      {gettext("Total: %{pct}%", pct: macro_total(mf))}
                      <span :if={macro_total(mf) != 100}>{gettext("(must be 100%)")}</span>
                    </p>
                  </div>
                </.inputs_for>
              </div>

              <%!-- Per-slot notes (the one genuinely per-meal field). --%>
              <.inputs_for :let={mf} field={df[:meals]}>
                <div class="flex items-center gap-3">
                  <input type="hidden" name={mf[:meal_type].name} value={mf[:meal_type].value} />
                  <h3 class="font-semibold text-basil w-32 shrink-0">
                    {MehungryWeb.MealTypeLabels.label(mf[:meal_type].value)}
                  </h3>
                  <input
                    type="text"
                    name={mf[:note].name}
                    value={mf[:note].value}
                    phx-debounce="blur"
                    placeholder={gettext("Note (optional)")}
                    class="flex-1 rounded-lg bg-ink border border-ink-panel2 text-parchment text-sm px-3 py-2"
                  />
                </div>
              </.inputs_for>
            </div>
          </.inputs_for>

          <div class="sticky bottom-14 md:bottom-0 bg-ink/90 backdrop-blur py-3 flex justify-end gap-2">
            <.link
              navigate={~p"/nutritionist/blueprints"}
              class="px-4 py-2 rounded-lg text-parchment-dim hover:text-parchment"
            >
              {gettext("Cancel")}
            </.link>
            <.button type="primary">{gettext("Save template")}</.button>
          </div>
        </.form>
      </div>
    </div>
    """
  end

  # A day-level chip multi-select: current chips (with remove), a search box, and
  # a filtered dropdown. Selections live on the changeset; hidden `[]` inputs
  # (incl. an empty sentinel so a fully-cleared field still posts) carry them on
  # submit — `BlueprintDay`'s changeset trims the blank.
  #
  # `phx-click-away` lives on the dropdown `<ul>` (not the widget root): only the
  # single active widget renders a `<ul>`, so exactly one click-away handler is
  # live at a time. (One per widget would let the other pickers' handlers close
  # the dropdown the instant you interact with any one of them.)
  attr :form, :any, required: true
  attr :field, :atom, required: true
  attr :label, :string, required: true
  attr :placeholder, :string, required: true
  attr :tone, :atom, default: :required
  attr :active_search, :any, required: true
  # When set, each chip carries a threshold control: a value input backed by
  # `pct_field` and a mode selector backed by `mode_field` ("% of calories" vs a
  # per-day amount in the nutrient's `units` label).
  attr :pct_field, :atom, default: nil
  attr :mode_field, :atom, default: nil
  attr :units, :map, default: %{}

  defp tag_multiselect(assigns) do
    pct_field = assigns.pct_field
    mode_field = assigns.mode_field

    assigns =
      assigns
      |> assign(:selected, tag_list(assigns.form[assigns.field].value))
      |> assign(:name, assigns.form[assigns.field].name <> "[]")
      |> assign(:chip_class, chip_class(assigns.tone))
      |> assign(:with_pct, pct_field != nil)
      |> assign(:pct_name_base, pct_field && assigns.form[pct_field].name)
      |> assign(:mode_name_base, mode_field && assigns.form[mode_field].name)
      |> assign(:pcts, (pct_field && assigns.form[pct_field].value) || %{})
      |> assign(:modes, (mode_field && assigns.form[mode_field].value) || %{})

    ~H"""
    <div class="relative">
      <label class="block text-sm text-parchment-dim mb-1">{@label}</label>

      <input type="hidden" name={@name} value="" />
      <div class="flex flex-wrap gap-1.5 mb-1.5">
        <span
          :for={tag <- @selected}
          class={"inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-xs #{@chip_class}"}
        >
          <input type="hidden" name={@name} value={tag} />
          {tag}
          <span :if={@with_pct} class="inline-flex items-center gap-0.5">
            <input
              type="number"
              min="0"
              max={if tag_mode(@modes, tag) == "pct", do: "100"}
              step="any"
              name={"#{@pct_name_base}[#{tag}]"}
              value={tag_value(@pcts, tag, tag_mode(@modes, tag))}
              phx-blur="update_pct"
              phx-value-field={@pct_field}
              phx-value-tag={tag}
              class="w-14 rounded bg-ink border border-ink-panel2 text-parchment text-xs px-1 py-0.5"
            />
            <select
              name={"#{@mode_name_base}[#{tag}]"}
              phx-change="update_mode"
              phx-value-field={@mode_field}
              phx-value-tag={tag}
              class="rounded bg-ink border border-ink-panel2 text-parchment text-xs px-1 py-0.5"
            >
              <option value="pct" selected={tag_mode(@modes, tag) == "pct"}>
                {gettext("% cal")}
              </option>
              <option value="amount" selected={tag_mode(@modes, tag) == "amount"}>
                {gettext("%{unit}/day", unit: tag_unit(@units, tag))}
              </option>
            </select>
          </span>
          <button
            type="button"
            phx-click="remove_tag"
            phx-value-field={@field}
            phx-value-tag={tag}
            class="opacity-70 hover:opacity-100"
          >
            ×
          </button>
        </span>
      </div>

      <input
        type="text"
        autocomplete="off"
        placeholder={@placeholder}
        phx-keyup="search_tag"
        phx-value-field={@field}
        phx-focus="search_tag"
        class="w-full rounded-lg bg-ink border border-ink-panel2 text-parchment text-sm px-3 py-2"
      />

      <ul
        :if={search_open?(@active_search, @field)}
        phx-click-away="close_search"
        class="absolute z-50 left-0 right-0 mt-1 max-h-48 overflow-y-auto rounded-lg bg-ink-panel border border-ink-panel2 shadow-lg"
      >
        <li :if={@active_search.results == []} class="px-3 py-2 text-parchment-dim text-sm">
          {gettext("No matches")}
        </li>
        <li
          :for={{value, item_label} <- @active_search.results}
          phx-click="add_tag"
          phx-value-field={@field}
          phx-value-tag={value}
          class="px-3 py-2 text-sm text-parchment hover:bg-ink-panel2 cursor-pointer"
        >
          {item_label}
        </li>
      </ul>
    </div>
    """
  end

  defp chip_class(:avoid), do: "bg-paprika/20 text-paprika border border-paprika/40"
  defp chip_class(_), do: "bg-ink-panel2 text-parchment"

  # Translated validation messages for the name field (shown after a validate).
  defp name_errors(form) do
    Enum.map(form[:name].errors, fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
  end

  # Live sum of a meal's three macro percentages (for the "Total: X%" hint).
  defp macro_total(mf) do
    [:protein_pct, :carbs_pct, :fats_pct]
    |> Enum.map(&to_int(mf[&1].value))
    |> Enum.sum()
  end

  defp to_int(value) when is_integer(value), do: value

  defp to_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, _} -> n
      :error -> 0
    end
  end

  defp to_int(_), do: 0

  defp search_open?(%{field: f}, field), do: to_string(f) == to_string(field)
  defp search_open?(_, _), do: false

  # Renders a comma-separated tag string (for the free-text preferred_foods box).
  defp tags_value(value) when is_list(value), do: Enum.join(value, ", ")
  defp tags_value(value) when is_binary(value), do: value
  defp tags_value(_), do: ""

  # Drop blank entries — notably the hidden "" sentinel each picker posts, which
  # Phoenix reflects back into `form[field].value` from the raw params (the
  # cleaned changeset value equals the data, so Ecto drops the change and the form
  # falls back to the submitted param). Without this it renders as an empty chip.
  defp tag_list(value) when is_list(value), do: Enum.reject(value, &blank_tag?/1)
  defp tag_list(_), do: []

  defp blank_tag?(v), do: v |> to_string() |> String.trim() == ""

  # Threshold mode for a chip. A nutrient with no stored mode falls back to the
  # name-aware default ("amount" for fiber, "pct" otherwise).
  defp tag_mode(modes, tag) when is_map(modes),
    do: Map.get(modes, tag) || MealBlueprints.Blueprint.default_nutrient_mode(tag)

  defp tag_mode(_modes, tag), do: MealBlueprints.Blueprint.default_nutrient_mode(tag)

  # Display value for a chip's threshold input. With no stored value it falls back
  # to the mode-appropriate default (caloric % or a per-day amount); amount-mode
  # nutrients with no default amount stay blank until set.
  defp tag_value(values, tag, mode) do
    case {Map.get(values || %{}, tag), mode} do
      {nil, "pct"} -> MealBlueprints.Blueprint.default_nutrient_pct(tag)
      {nil, "amount"} -> default_amount_display(tag)
      {nil, _} -> ""
      {v, _} -> v
    end
  end

  defp default_amount_display(tag) do
    case MealBlueprints.Blueprint.default_nutrient_amount(tag) do
      amount when is_number(amount) and amount > 0 -> amount
      _ -> ""
    end
  end

  # Short unit label (e.g. "mg") for the amount-mode option; "unit" if unknown.
  defp tag_unit(units, tag), do: Map.get(units || %{}, tag) || "unit"

  # ── lifecycle ───────────────────────────────────────────────────────────────

  @impl true
  def mount(%{"id" => id}, session, socket) do
    user = Accounts.get_user_by_session_token(session["user_token"])
    blueprint = MealBlueprints.get_blueprint!(user.id, id)

    {:ok,
     socket
     |> assign(:user, user)
     |> assign(:blueprint, blueprint)
     |> assign(:condition_id, blueprint.condition_id)
     |> assign(:active_search, nil)
     |> assign(:nutrient_items, nutrient_items())
     |> assign(:nutrient_units, nutrient_units())
     |> assign(:compound_items, compound_items())
     |> assign(:condition_items, condition_items())
     |> assign(:page_title, blueprint.name)
     |> assign(:form, to_form(MealBlueprints.change_blueprint(blueprint), as: :blueprint))}
  end

  # Preloaded, bounded option lists ({value, label}); value == persisted string.
  defp nutrient_items do
    Food.list_nutrients()
    |> Enum.map(&{&1.name, &1.name})
    |> Enum.uniq()
    |> Enum.sort_by(fn {_v, l} -> l end)
  end

  # name => short unit label, for the amount-mode threshold option.
  defp nutrient_units do
    Food.list_nutrients()
    |> Enum.map(& &1.name)
    |> Food.nutrient_unit_labels()
  end

  defp compound_items do
    families = Enum.map(Food.Compounds.family_labels(), fn {_type, label} -> {label, label} end)
    specific = Enum.map(Food.list_compounds(), &{&1.name, &1.name})

    (families ++ specific)
    |> Enum.uniq_by(fn {v, _l} -> v end)
  end

  defp condition_items do
    # In the workspace language (6-K), alphabetical in it.
    Health.list_conditions()
    |> MehungryWeb.ConditionNames.localize()
    |> Enum.sort_by(&String.downcase(&1.name))
    |> Enum.map(&{to_string(&1.id), &1.name})
  end

  # ── events ────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("validate", %{"blueprint" => params}, socket) do
    new_condition_id = parse_condition_id(params["condition_id"])

    changeset =
      socket.assigns.blueprint
      |> MealBlueprints.change_blueprint(normalize_params(params, socket.assigns.blueprint))
      |> Map.put(:action, :validate)

    changeset = maybe_suggest_compounds(changeset, new_condition_id, socket.assigns.condition_id)

    {:noreply,
     socket
     |> assign(:condition_id, new_condition_id)
     |> assign(:form, to_form(changeset, as: :blueprint))}
  end

  @impl true
  def handle_event("save", %{"blueprint" => params}, socket) do
    params = normalize_params(params, socket.assigns.blueprint)

    case MealBlueprints.update_blueprint(socket.assigns.blueprint, params) do
      {:ok, _blueprint} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Template saved."))
         |> push_navigate(to: ~p"/nutritionist/blueprints")}

      {:error, changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Please fix the highlighted fields."))
         |> assign(:form, to_form(changeset, as: :blueprint))}
    end
  end

  @impl true
  def handle_event("search_tag", %{"field" => field} = params, socket) do
    field = String.to_existing_atom(field)
    query = Map.get(params, "value", "")

    selected = tag_list(Map.get(current_data(socket), field))
    results = filter_items(items_for(socket, field), query, selected)

    {:noreply, assign(socket, :active_search, %{field: field, results: results})}
  end

  @impl true
  def handle_event("add_tag", %{"field" => field, "tag" => value}, socket) do
    field = String.to_existing_atom(field)

    socket =
      socket
      |> update_field(field, fn cur -> Enum.uniq(tag_list(cur) ++ [value]) end)
      |> maybe_seed_pct(field, value)
      |> assign(:active_search, nil)

    {:noreply, socket}
  end

  @impl true
  def handle_event("remove_tag", %{"field" => field, "tag" => value}, socket) do
    field = String.to_existing_atom(field)

    socket =
      socket
      |> update_field(field, fn cur -> Enum.reject(tag_list(cur), &(&1 == value)) end)
      |> maybe_drop_pct(field, value)

    {:noreply, socket}
  end

  @impl true
  def handle_event("update_pct", %{"field" => field, "tag" => tag} = params, socket) do
    field = String.to_existing_atom(field)
    value = Map.get(params, "value", "")

    {:noreply, update_field(socket, field, fn cur -> put_pct(cur, tag, value) end)}
  end

  @impl true
  def handle_event("update_mode", %{"field" => field, "tag" => tag, "value" => mode}, socket) do
    field = String.to_existing_atom(field)
    mode = if mode in ["pct", "amount"], do: mode, else: "pct"

    {:noreply, update_field(socket, field, fn cur -> Map.put(cur || %{}, tag, mode) end)}
  end

  @impl true
  def handle_event("close_search", _params, socket) do
    {:noreply, assign(socket, :active_search, nil)}
  end

  # ── search helpers ────────────────────────────────────────────────────────

  defp items_for(socket, field) when field in [:required_nutrients, :avoid_nutrients],
    do: socket.assigns.nutrient_items

  defp items_for(socket, field) when field in [:required_compounds, :avoid_compounds],
    do: socket.assigns.compound_items

  # Case-insensitive substring match on the label, excluding already-picked
  # values; capped so the dropdown stays bounded.
  defp filter_items(items, query, exclude) do
    q = query |> to_string() |> String.trim() |> String.downcase()

    items
    |> Enum.reject(fn {value, _label} -> value in exclude end)
    |> Enum.filter(fn {_value, label} ->
      q == "" or String.contains?(String.downcase(label), q)
    end)
    |> Enum.take(20)
  end

  # ── condition auto-suggest ─────────────────────────────────────────────────

  defp parse_condition_id(value) do
    case value do
      nil -> nil
      "" -> nil
      v -> String.to_integer(v)
    end
  end

  # When the disease selection changes to a real condition, union its recommended
  # compounds AND nutrients into the blueprint — encouraged ones into the
  # required_* lists, discouraged ones into the avoid_* lists (editable afterwards).
  defp maybe_suggest_compounds(changeset, new_id, prev_id)
       when is_integer(new_id) and new_id != prev_id do
    compounds = MealBlueprints.recommended_compounds_for_condition(new_id)
    nutrients = MealBlueprints.recommended_nutrients_for_condition(new_id)

    case {compounds, nutrients} do
      {%{required: [], avoid: []}, %{required: [], avoid: []}} ->
        changeset

      {%{required: c_req, avoid: c_avoid}, %{required: n_req, avoid: n_avoid}} ->
        data = Ecto.Changeset.apply_changes(changeset)

        MealBlueprints.change_blueprint(%{
          data
          | required_compounds: Enum.uniq(tag_list(data.required_compounds) ++ c_req),
            avoid_compounds: Enum.uniq(tag_list(data.avoid_compounds) ++ c_avoid),
            required_nutrients: Enum.uniq(tag_list(data.required_nutrients) ++ n_req),
            avoid_nutrients: Enum.uniq(tag_list(data.avoid_nutrients) ++ n_avoid)
        })
    end
  end

  defp maybe_suggest_compounds(changeset, _new_id, _prev_id), do: changeset

  # ── changeset mutation helpers ─────────────────────────────────────────────

  # Current edited state as a %Blueprint{} struct (applies pending form changes).
  defp current_data(socket), do: Ecto.Changeset.apply_changes(socket.assigns.form.source)

  defp assign_data(socket, %_{} = data) do
    assign(socket, :form, to_form(MealBlueprints.change_blueprint(data), as: :blueprint))
  end

  defp update_field(socket, field, fun) do
    data = current_data(socket)
    assign_data(socket, Map.update!(data, field, fn cur -> fun.(cur) end))
  end

  # Nutrient name field → its companion {value map, mode map} fields.
  @nutrient_pct_fields %{
    required_nutrients: :required_nutrient_pcts,
    avoid_nutrients: :avoid_nutrient_pcts
  }

  @nutrient_mode_fields %{
    required_nutrients: :required_nutrient_modes,
    avoid_nutrients: :avoid_nutrient_modes
  }

  # Seed a newly-added nutrient with its default mode + threshold so its chip
  # shows a sensible value immediately (and the defaults persist on save). Fiber
  # seeds amount mode (≥25 g/day); everything else seeds a caloric-% floor.
  defp maybe_seed_pct(socket, field, tag) do
    case {Map.get(@nutrient_pct_fields, field), Map.get(@nutrient_mode_fields, field)} do
      {nil, _} ->
        socket

      {pct_field, mode_field} ->
        mode = MealBlueprints.Blueprint.default_nutrient_mode(tag)

        value =
          case mode do
            "amount" -> MealBlueprints.Blueprint.default_nutrient_amount(tag)
            _ -> MealBlueprints.Blueprint.default_nutrient_pct(tag)
          end

        socket
        |> update_field(pct_field, fn cur -> Map.put_new(cur || %{}, tag, value) end)
        |> maybe_seed_mode(mode_field, tag, mode)
    end
  end

  # Only persist a non-default mode ("amount"); "pct" is the implicit fallback, so
  # leaving it unset keeps the stored mode map lean.
  defp maybe_seed_mode(socket, nil, _tag, _mode), do: socket
  defp maybe_seed_mode(socket, _mode_field, _tag, "pct"), do: socket

  defp maybe_seed_mode(socket, mode_field, tag, mode) do
    update_field(socket, mode_field, fn cur -> Map.put_new(cur || %{}, tag, mode) end)
  end

  # Drop both the value and the mode when a nutrient is removed.
  defp maybe_drop_pct(socket, field, tag) do
    socket
    |> drop_from_companion(@nutrient_pct_fields, field, tag)
    |> drop_from_companion(@nutrient_mode_fields, field, tag)
  end

  defp drop_from_companion(socket, mapping, field, tag) do
    case Map.get(mapping, field) do
      nil -> socket
      companion -> update_field(socket, companion, fn cur -> Map.delete(cur || %{}, tag) end)
    end
  end

  defp put_pct(map, tag, value) do
    map = map || %{}

    case Float.parse(to_string(value)) do
      {f, _} -> Map.put(map, tag, normalize_number(f))
      :error -> Map.delete(map, tag)
    end
  end

  defp normalize_number(f) do
    truncated = trunc(f)
    if truncated == f, do: truncated, else: f
  end

  # ── params ────────────────────────────────────────────────────────────────

  # Split the free-text (blueprint-level) preferred_foods / avoid_foods fields into
  # arrays; the chip pickers already arrive as arrays via their hidden `[]` inputs.
  # Then fan the single authored "typical day" out across all 7 stored days.
  defp normalize_params(params, blueprint) do
    params
    |> split_csv_field("preferred_foods")
    |> split_csv_field("avoid_foods")
    |> fan_out_days(blueprint)
  end

  # The editor renders only the first day — a generic daily ration with a single
  # day-level macro split and per-slot notes. On submit, replicate that one day's
  # calorie aim + macro split + notes across every stored `BlueprintDay`, so the
  # 7×5 shape the generation/calendar pipeline still relies on stays consistent
  # (and `Blueprint.validate_day_count/1` passes). Each day/meal keeps its existing
  # primary key (sourced from the loaded blueprint) so `cast_assoc` updates the
  # rows in place rather than deleting + re-inserting.
  defp fan_out_days(%{"days" => days} = params, blueprint)
       when is_map(days) and map_size(days) > 0 do
    # The editor renders only the first day form, so the authored day arrives at
    # param key "0"; fall back to any entry carrying meals.
    typical =
      Map.get(days, "0") ||
        Enum.find(Map.values(days), &Map.has_key?(&1, "meals")) ||
        days |> Map.values() |> List.first()

    typical_meals = Map.values(typical["meals"] || %{})

    # The macro split is authored once for the day (bound to the first meal), so
    # take it from whichever submitted meal carries the macro fields and apply it
    # to every slot. Notes stay per-slot.
    split =
      case Enum.find(typical_meals, &Map.has_key?(&1, "protein_pct")) do
        nil -> %{}
        meal -> Map.take(meal, ["protein_pct", "carbs_pct", "fats_pct"])
      end

    notes_by_type =
      Map.new(typical_meals, fn meal -> {meal["meal_type"], Map.get(meal, "note")} end)

    fanned =
      blueprint.days
      |> Enum.with_index()
      |> Map.new(fn {day, i} ->
        meals =
          day.meals
          |> Enum.with_index()
          |> Map.new(fn {meal, j} ->
            meal_params =
              split
              |> Map.put("id", meal.id)
              |> Map.put("meal_type", meal.meal_type)
              |> Map.put("note", Map.get(notes_by_type, meal.meal_type))

            {to_string(j), meal_params}
          end)

        {to_string(i),
         %{
           "id" => day.id,
           "day_index" => day.day_index,
           "total_calorie_target" => typical["total_calorie_target"],
           "meals" => meals
         }}
      end)

    Map.put(params, "days", fanned)
  end

  defp fan_out_days(params, _blueprint), do: params

  defp split_csv_field(params, field) do
    case Map.get(params, field) do
      value when is_binary(value) ->
        tags = value |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
        Map.put(params, field, tags)

      _ ->
        params
    end
  end
end
