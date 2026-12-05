defmodule MehungryWeb.Onboarding.FormComponent do
  @moduledoc """
  First-run onboarding wizard, a modal that persists everything to the user's
  profile on finish and sets `onboarding_level: 1`:

    1. diet + language;
    2. calorie target, country and "Your kitchen" (time, budget, who cooks);
    3. "Anything you must avoid?" — EU-14 allergens, intolerances, Orthodox fasting;
    4. "Foods you enjoy" — optional (Skip for now saves no foods);
    5. admin-authored extra questions, only when any exist.

  Steps 2–4 use the shared `MehungryWeb.FoodPreferencesComponents` (the same
  screens as the profile's Food preferences panel). See
  docs/features/food_preferences.md.
  """
  use MehungryWeb, :live_component
  import MehungryWeb.CoreComponents

  import MehungryWeb.FoodPreferencesComponents

  alias Mehungry.Accounts
  alias Mehungry.Food
  alias Mehungry.Food.PreferenceFoods
  alias MehungryWeb.FoodPreferencesForm
  alias Mehungry.Onboarding
  alias Mehungry.Onboarding.Question

  # Diet, calories + kitchen, safety, foods are always steps 1–4. Admin-authored
  # `"user"` questions, when any exist, add a final step (see `update/2`).
  @base_steps 4
  @foods_step 4

  # ═══════════════════════════════════════════════════════════════════════════
  # View (Render)
  # ═══════════════════════════════════════════════════════════════════════════

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <.header>
        <h3 class="p-6 pb-2">{gettext("Welcome! Let's set up your preferences")}</h3>
      </.header>

      <.step_indicator step={@step} total={@total_steps} />

      <div class="p-6 pt-2 text-center">
        <%= case @step do %>
          <% 1 -> %>
            {diet_step(assigns)}
          <% 2 -> %>
            {calories_step(assigns)}
          <% 3 -> %>
            <.safety_fields form={@fp_form} target={@myself} locale={@selected_language} />
          <% 4 -> %>
            <.food_grid
              form={@fp_form}
              groups={@fp_groups}
              target={@myself}
              locale={@selected_language}
            />
          <% _ -> %>
            {extra_step(assigns)}
        <% end %>
      </div>

      <div class="flex justify-between gap-3 px-6 pb-6">
        <button
          :if={@step > 1}
          type="button"
          phx-click="prev_step"
          phx-target={@myself}
          class="px-5 py-2 rounded-full text-sm font-semibold border-2 border-line text-parchment hover:border-parchment-dim hover:text-parchment transition-colors"
        >
          {gettext("Back")}
        </button>
        <div class="flex-1"></div>
        <button
          :if={@step == @foods_step}
          type="button"
          id="onboarding_skip_foods"
          phx-click="skip_foods"
          phx-target={@myself}
          class="px-5 py-2 rounded-full text-sm font-semibold border-2 border-line text-parchment-dim hover:text-parchment transition-colors"
        >
          {gettext("Skip for now")}
        </button>
        <button
          :if={@step < @total_steps}
          type="button"
          phx-click="next_step"
          phx-target={@myself}
          class="px-6 py-2 rounded-full text-sm font-semibold bg-primary-500 text-white hover:bg-primary-600 transition-colors"
        >
          {gettext("Next")}
        </button>
        <button
          :if={@step == @total_steps}
          type="button"
          id="onboarding_submit_button"
          phx-click="save"
          phx-target={@myself}
          phx-disable-with={gettext("Saving...")}
          class="px-6 py-2 rounded-full text-sm font-semibold bg-primary-500 text-white hover:bg-primary-600 transition-colors"
        >
          {gettext("Finish")}
        </button>
      </div>
    </div>
    """
  end

  defp step_indicator(assigns) do
    ~H"""
    <div class="flex justify-center gap-2 mb-2">
      <span
        :for={n <- 1..@total}
        class={"h-1.5 w-8 rounded-full transition-colors #{if n <= @step, do: "bg-primary-500", else: "bg-ink-panel2"}"}
      ></span>
    </div>
    """
  end

  # Step 1 — dietary preferences (+ compact language selector)
  defp diet_step(assigns) do
    ~H"""
    <div>
      <p class="text-sm font-semibold text-parchment mb-3">{gettext("Choose your language")}</p>
      <div class="flex justify-center gap-2 mb-6">
        <button
          :for={{code, label} <- [{"en", "EN — English"}, {"el", "ΕΛ — Ελληνικά"}]}
          type="button"
          phx-click="set_onboarding_language"
          phx-value-lang={code}
          phx-target={@myself}
          class={pill_class(@selected_language == code)}
        >
          {label}
        </button>
      </div>

      <p class="text-sm font-semibold text-parchment mb-3">
        {gettext("What best describes your diet?")}
      </p>
      <div class="flex flex-wrap justify-center gap-2 mb-6">
        <button
          :for={{value, label} <- diet_options()}
          type="button"
          phx-click="set_base_diet"
          phx-value-diet={value}
          phx-target={@myself}
          class={pill_class(@base_diet == value)}
        >
          {label}
        </button>
      </div>
    </div>
    """
  end

  # Step 2 — daily calorie target
  defp calories_step(assigns) do
    ~H"""
    <div>
      <p class="text-sm font-semibold text-parchment mb-1">{gettext("Daily calorie target")}</p>
      <p class="text-xs text-parchment-dim mb-4">
        {gettext(
          "Optional — set a kcal/day goal to track against your meal plans. You can change or clear this later."
        )}
      </p>
      <form phx-change="set_calories" phx-target={@myself} class="flex justify-center">
        <input
          type="number"
          name="daily_calorie_target"
          value={@daily_calorie_target}
          min="1"
          max="19999"
          placeholder={gettext("e.g. 2000")}
          class="w-40 text-center rounded-lg border-2 border-line bg-transparent text-parchment px-4 py-2 focus:border-primary-500 focus:outline-none"
        />
      </form>

      <p class="text-sm font-semibold text-parchment mt-8 mb-1">{gettext("Where do you live?")}</p>
      <p class="text-xs text-parchment-dim mb-4">{MehungryWeb.CountryOptions.explanation()}</p>
      <form phx-change="set_country" phx-target={@myself} class="flex justify-center">
        <select
          name="country"
          class="w-48 rounded-lg border-2 border-line bg-ink-panel2 text-parchment px-4 py-2 focus:border-primary-500 focus:outline-none"
        >
          <option
            :for={{label, code} <- MehungryWeb.CountryOptions.options()}
            value={code}
            selected={code == @country}
          >
            {label}
          </option>
        </select>
      </form>

      <div class="mt-8">
        <.kitchen_fields form={@fp_form} target={@myself} />
      </div>
    </div>
    """
  end

  # Step 5 — admin-authored extra questions (only shown when any exist)
  defp extra_step(assigns) do
    ~H"""
    <form phx-change="set_extra" phx-target={@myself} class="space-y-5 text-left">
      <div :for={q <- @extra_questions} class="space-y-2">
        <p class="text-sm font-semibold text-parchment">
          {Question.prompt(q, @selected_language)}
          <span :if={q.required} class="text-primary-500">
            *
          </span>
        </p>
        {extra_question_input(
          assign(assigns,
            q: q,
            value: extra_value(@extra_answers, q.id),
            selected: extra_selected(@extra_answers, q.id)
          )
        )}
      </div>
    </form>
    """
  end

  defp extra_question_input(
         %{q: %Question{question_type: "value", value_kind: "number"}} = assigns
       ) do
    ~H"""
    <input
      type="number"
      name={"answers[#{@q.id}][value_text]"}
      value={@value}
      phx-debounce="blur"
      class="w-full rounded-lg border-2 border-line bg-transparent text-parchment px-4 py-2 focus:border-primary-500 focus:outline-none"
    />
    """
  end

  defp extra_question_input(%{q: %Question{question_type: "value"}} = assigns) do
    ~H"""
    <textarea
      name={"answers[#{@q.id}][value_text]"}
      rows="2"
      phx-debounce="blur"
      class="w-full rounded-lg border-2 border-line bg-transparent text-parchment px-4 py-2 focus:border-primary-500 focus:outline-none"
    >{@value}</textarea>
    """
  end

  defp extra_question_input(%{q: %Question{question_type: "single_choice"}} = assigns) do
    ~H"""
    <div class="space-y-1">
      <label :for={opt <- @q.options} class="flex items-center gap-2 text-sm text-parchment">
        <input
          type="radio"
          name={"answers[#{@q.id}][selected_options][]"}
          value={opt.key}
          checked={opt.key in @selected}
          class="accent-primary-500"
        />
        {Onboarding.QuestionOption.label(opt, @selected_language)}
      </label>
    </div>
    """
  end

  defp extra_question_input(%{q: %Question{question_type: "multi_choice"}} = assigns) do
    ~H"""
    <div class="space-y-1">
      <label :for={opt <- @q.options} class="flex items-center gap-2 text-sm text-parchment">
        <input
          type="checkbox"
          name={"answers[#{@q.id}][selected_options][]"}
          value={opt.key}
          checked={opt.key in @selected}
          class="accent-primary-500"
        />
        {Onboarding.QuestionOption.label(opt, @selected_language)}
      </label>
    </div>
    """
  end

  defp extra_value(extra_answers, qid),
    do: get_in(extra_answers, [to_string(qid), "value_text"]) || ""

  defp extra_selected(extra_answers, qid),
    do: get_in(extra_answers, [to_string(qid), "selected_options"]) || []

  defp pill_class(selected?) do
    base =
      "px-5 py-2 rounded-full text-sm font-semibold border-2 transition-colors"

    if selected? do
      "#{base} bg-primary-500 border-primary-500 text-white"
    else
      "#{base} border-line text-parchment-dim hover:border-parchment-dim hover:text-parchment"
    end
  end

  defp diet_options do
    [
      {"omnivore", gettext("Omnivore")},
      {"vegetarian", gettext("Vegetarian")},
      {"vegan", gettext("Vegan")},
      {"pescatarian", gettext("Pescatarian")}
    ]
  end

  # ═══════════════════════════════════════════════════════════════════════════
  # Update
  # ═══════════════════════════════════════════════════════════════════════════

  @impl true
  def update(assigns, socket) do
    # Default the language pill to the locale the wizard is actually rendering in
    # (established by the parent LiveView's `RestoreLocale` on_mount from the URL
    # / session). The wizard's language *is* the page locale, so the pill must
    # track it — picking another language re-mounts the page under that locale
    # (see `set_onboarding_language`), which is what keeps pill, wizard text, and
    # the saved preference in sync.
    existing_lang =
      case Gettext.get_locale(MehungryWeb.Gettext) do
        locale when locale in ["en", "el"] -> locale
        _ -> (assigns.user_profile && assigns.user_profile.language_preference) || "en"
      end

    extra_questions = Onboarding.list_active_questions("user")
    total_steps = if extra_questions == [], do: @base_steps, else: @base_steps + 1

    {:ok,
     socket
     |> assign(assigns)
     |> assign(:extra_questions, extra_questions)
     |> assign(:total_steps, total_steps)
     |> assign_new(:step, fn -> 1 end)
     |> assign_new(:selected_language, fn -> existing_lang end)
     |> assign_new(:base_diet, fn -> "omnivore" end)
     |> assign_new(:foods_step, fn -> @foods_step end)
     |> assign_new(:foods_skipped, fn -> false end)
     |> assign_new(:fp_form, fn ->
       FoodPreferencesForm.new(
         assigns.user_profile && Accounts.food_preferences_summary(assigns.user_profile.user_id)
       )
     end)
     |> assign_new(:fp_groups, fn -> PreferenceFoods.grouped_active() end)
     |> assign_new(:daily_calorie_target, fn -> nil end)
     |> assign_new(:country, fn ->
       (assigns.user_profile && assigns.user_profile.country) ||
         Mehungry.Food.SeasonalAvailability.default_country()
     end)
     |> assign_new(:extra_answers, fn -> %{} end)}
  end

  # ═══════════════════════════════════════════════════════════════════════════
  # Events
  # ═══════════════════════════════════════════════════════════════════════════

  @impl true
  def handle_event("next_step", _params, socket) do
    {:noreply, assign(socket, :step, min(socket.assigns.step + 1, socket.assigns.total_steps))}
  end

  def handle_event("set_extra", %{"answers" => answers}, socket) do
    {:noreply, assign(socket, :extra_answers, answers)}
  end

  def handle_event("set_extra", _params, socket) do
    # No inputs on the step produced an "answers" key (e.g. all unchecked).
    {:noreply, assign(socket, :extra_answers, %{})}
  end

  def handle_event("prev_step", _params, socket) do
    {:noreply, assign(socket, :step, max(socket.assigns.step - 1, 1))}
  end

  def handle_event("set_onboarding_language", %{"lang" => lang}, socket)
      when lang in ["en", "el"] do
    # Re-mount the wizard under the locale-prefixed route. `gettext/1` with
    # literal strings compiles to *static* markup in HEEx — it is never
    # re-rendered after mount — so `Gettext.put_locale` alone can't re-localize
    # the already-rendered wizard. A fresh navigation both re-renders it in the
    # new language and (via the `SetLocale` plug) switches the session locale, so
    # the page behind the modal and the post-"Finish" redirect follow too.
    {:noreply, push_navigate(socket, to: "/#{lang}/home")}
  end

  def handle_event("set_base_diet", %{"diet" => diet}, socket)
      when diet in ["omnivore", "vegetarian", "vegan", "pescatarian"] do
    {:noreply, assign(socket, :base_diet, diet)}
  end

  # "Foods you enjoy" skipped: save no foods (the nudge stays until they add some).
  def handle_event("skip_foods", _params, socket) do
    socket = assign(socket, :foods_skipped, true)

    if socket.assigns.step < socket.assigns.total_steps,
      do: {:noreply, assign(socket, :step, socket.assigns.step + 1)},
      else: save_onboarding(socket)
  end

  def handle_event("fp_" <> _ = event, params, socket) do
    socket = update(socket, :fp_form, &FoodPreferencesForm.handle_event(event, params, &1))
    # Marking a food after skipping means they did answer after all.
    socket = if event == "fp_cycle", do: assign(socket, :foods_skipped, false), else: socket
    {:noreply, socket}
  end

  def handle_event("set_calories", %{"daily_calorie_target" => value}, socket) do
    {:noreply, assign(socket, :daily_calorie_target, parse_calories(value))}
  end

  def handle_event("set_country", %{"country" => country}, socket) do
    if country in Mehungry.Food.SeasonalAvailability.supported_country_codes(),
      do: {:noreply, assign(socket, :country, country)},
      else: {:noreply, socket}
  end

  def handle_event("save", _params, socket) do
    save_onboarding(socket)
  end

  # ═══════════════════════════════════════════════════════════════════════════
  # Persistence
  # ═══════════════════════════════════════════════════════════════════════════

  defp save_onboarding(socket) do
    profile = socket.assigns.user_profile
    user_id = profile.user_id
    restriction = get_restriction()

    category_rules =
      if restriction do
        flags = if lactose?(socket), do: [:lactose_intolerant], else: []

        Food.diet_category_ids(String.to_existing_atom(socket.assigns.base_diet), flags)
        |> Enum.map(fn category_id ->
          %{category_id: category_id, food_restriction_type_id: restriction.id, user_id: user_id}
        end)
      else
        []
      end

    attrs =
      %{
        onboarding_level: 1,
        language_preference: socket.assigns.selected_language,
        diet: socket.assigns.base_diet,
        lactose_intolerant: lactose?(socket),
        country: socket.assigns.country,
        user_category_rules: category_rules
      }
      |> maybe_put_calories(socket.assigns.daily_calorie_target)

    Accounts.update_user_profile(profile, attrs)

    FoodPreferencesForm.save(user_id, socket.assigns.fp_form,
      foods?: not socket.assigns.foods_skipped
    )

    if socket.assigns.extra_questions != [] do
      Onboarding.upsert_answers(
        "user",
        user_id,
        socket.assigns.extra_answers,
        socket.assigns.extra_questions
      )
    end

    # The host LiveView reloads the profile on "profile-saved", which closes the
    # modal. (It used to push_patch to `patch`, "/", which is not a LiveView
    # route, so finishing onboarding crashed and remounted the page.)
    notify_parent("profile-saved")

    {:noreply, socket}
  end

  defp lactose?(socket), do: "lactose" in socket.assigns.fp_form.intolerances

  defp maybe_put_calories(attrs, nil), do: attrs
  defp maybe_put_calories(attrs, target), do: Map.put(attrs, :daily_calorie_target, target)

  defp parse_calories(value) do
    case Integer.parse(to_string(value)) do
      {int, _} when int > 0 -> int
      _ -> nil
    end
  end

  def get_restriction() do
    restrictions = Food.list_food_restriction_types()
    Enum.find(restrictions, fn x -> x.title == "Absolutely not" end)
  end

  defp notify_parent(msg), do: send(self(), {__MODULE__, msg})
end
