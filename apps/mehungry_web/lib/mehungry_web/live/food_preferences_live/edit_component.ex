defmodule MehungryWeb.FoodPreferencesLive.EditComponent do
  @moduledoc """
  The profile's Food preferences panel (`/profile?tab=food_preferences`): the
  same three screens as onboarding steps 2–4 — safety, foods you enjoy, kitchen —
  with one Save. See docs/features/food_preferences.md.
  """
  use MehungryWeb, :live_component

  import MehungryWeb.FoodPreferencesComponents

  alias Mehungry.Accounts
  alias Mehungry.Food.PreferenceFoods
  alias MehungryWeb.FoodPreferencesForm

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto w-full max-w-2xl space-y-8 px-4 pb-24" id="food-preferences-panel">
      <p class="text-sm text-parchment-dim">
        {gettext(
          "Your AI meal plans use these, and so does a nutritionist you connect with (once you give consent)."
        )}
      </p>

      <section class="rounded-2xl border border-line bg-ink-panel p-5">
        <.safety_fields form={@form} target={@myself} locale={@locale} />
      </section>

      <section class="rounded-2xl border border-line bg-ink-panel p-5">
        <.food_grid form={@form} groups={@groups} target={@myself} locale={@locale} />
      </section>

      <section class="rounded-2xl border border-line bg-ink-panel p-5">
        <.kitchen_fields form={@form} target={@myself} />
      </section>

      <div class="sticky bottom-20 flex items-center justify-end gap-3 md:bottom-4">
        <span :if={@saved?} class="text-sm text-basil" role="status">{gettext("Saved")}</span>
        <button
          type="button"
          id="food-preferences-save"
          phx-click="save"
          phx-target={@myself}
          phx-disable-with={gettext("Saving...")}
          class="min-h-[48px] rounded-xl bg-paprika px-6 text-sm font-bold text-ink shadow-lg"
        >
          {gettext("Save preferences")}
        </button>
      </div>
    </div>
    """
  end

  @impl true
  def update(%{user_id: user_id} = assigns, socket) do
    locale =
      case Gettext.get_locale(MehungryWeb.Gettext) do
        "el" -> "el"
        _ -> "en"
      end

    {:ok,
     socket
     |> assign(assigns)
     |> assign(:locale, locale)
     |> assign_new(:saved?, fn -> false end)
     |> assign_new(:groups, fn -> PreferenceFoods.grouped_active() end)
     |> assign_new(:form, fn ->
       FoodPreferencesForm.new(Accounts.food_preferences_summary(user_id))
     end)}
  end

  @impl true
  def handle_event("save", _params, socket) do
    case FoodPreferencesForm.save(socket.assigns.user_id, socket.assigns.form) do
      {:ok, _profile} ->
        {:noreply, assign(socket, :saved?, true)}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save your preferences."))}
    end
  end

  def handle_event("fp_" <> _ = event, params, socket) do
    {:noreply,
     socket
     |> assign(:saved?, false)
     |> update(:form, &FoodPreferencesForm.handle_event(event, params, &1))}
  end
end
