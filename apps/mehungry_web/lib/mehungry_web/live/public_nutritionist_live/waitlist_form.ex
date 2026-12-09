defmodule MehungryWeb.PublicNutritionistLive.WaitlistForm do
  @moduledoc """
  The nutritionist waitlist form shown on `/nutritionists` whenever a search
  finds nobody — "tell us what you need and we'll introduce you" instead of a
  dead end. Pure render: the events (`waitlist_validate` / `waitlist_submit`)
  are handled by `MehungryWeb.PublicNutritionistLive.Index`, which owns the
  client IP (rate limit) and Turnstile verification.

  Rendered inside `<section id="find-help">` so food pages can deep-link to it.
  The topics are `Mehungry.NutritionistWaitlist.Entry.topics/0`; the wording
  stays non-prescriptive (broad goals, never a diagnosis or advice).
  """
  use MehungryWeb, :html

  alias Mehungry.NutritionistWaitlist.Entry

  attr(:form, :any, required: true)
  attr(:submitted, :boolean, default: false)
  attr(:city, :string, default: nil)
  attr(:filtered, :boolean, default: false)
  attr(:locale, :string, default: "en")
  attr(:turnstile_site_key, :string, default: nil)

  def waitlist(assigns) do
    ~H"""
    <section
      id="find-help"
      aria-labelledby="find-help-heading"
      class="max-w-2xl rounded-2xl border border-ink-panel2 bg-ink-panel p-6 sm:p-8 scroll-mt-24"
    >
      <%= if @submitted do %>
        <h2 id="find-help-heading" class="text-xl font-display font-bold text-parchment mb-2">
          {gettext("You're on the list")}
        </h2>
        <p class="text-parchment-dim">
          {gettext(
            "Thanks! We've emailed you a confirmation. As soon as a nutritionist who fits your request joins M3Hungry, we'll write to introduce you."
          )}
        </p>
        <a
          href={"/#{@locale}/foods"}
          class="mt-4 inline-block text-paprika hover:underline font-medium"
        >
          {gettext("Explore foods meanwhile →")}
        </a>
      <% else %>
        <h2 id="find-help-heading" class="text-xl font-display font-bold text-parchment mb-2">
          <%= if @filtered and @city do %>
            {gettext("No nutritionist in %{city} yet", city: MehungryWeb.CityNames.localize(@city))}
          <% else %>
            {gettext("Looking for a nutritionist?")}
          <% end %>
        </h2>
        <p class="text-parchment-dim mb-6">
          {gettext(
            "Nutritionists are just joining M3Hungry. Tell us what you need and where you are, and we'll email you when one who fits joins."
          )}
        </p>

        <.form
          for={@form}
          id="nutritionist-waitlist-form"
          phx-change="waitlist_validate"
          phx-submit="waitlist_submit"
          class="space-y-5"
        >
          <fieldset>
            <legend class="block text-sm font-medium text-parchment-dim mb-2">
              {gettext("What would you like help with?")}
            </legend>
            <input type="hidden" name="entry[topics][]" value="" />
            <div class="flex flex-wrap gap-2">
              <label
                :for={topic <- Entry.topics()}
                class="flex min-h-[44px] items-center gap-2 cursor-pointer select-none rounded-lg border border-ink-panel2 bg-ink px-3 py-2 hover:border-paprika/60 transition"
              >
                <input
                  type="checkbox"
                  name="entry[topics][]"
                  value={topic}
                  checked={topic in (@form[:topics].value || [])}
                  class="rounded border-ink-panel2 bg-ink text-paprika focus:ring-paprika"
                />
                <span class="text-sm text-parchment">{topic_label(topic)}</span>
              </label>
            </div>
            <.field_errors field={@form[:topics]} />
          </fieldset>

          <div class="grid gap-4 sm:grid-cols-2">
            <div>
              <label for="waitlist-city" class="block text-sm font-medium text-parchment-dim mb-1.5">
                {gettext("City")}
              </label>
              <input
                id="waitlist-city"
                type="text"
                name="entry[city]"
                value={@form[:city].value}
                placeholder={gettext("e.g. your city")}
                autocomplete="address-level2"
                class="w-full rounded-lg border border-ink-panel2 bg-ink px-3 py-2 text-parchment placeholder-parchment-dim focus:outline-none focus:border-paprika"
              />
              <.field_errors field={@form[:city]} />
            </div>
            <label class="flex min-h-[44px] items-center gap-2 self-end cursor-pointer select-none text-sm text-parchment">
              <input type="hidden" name="entry[online_ok]" value="false" />
              <input
                type="checkbox"
                name="entry[online_ok]"
                value="true"
                checked={@form[:online_ok].value in [true, "true"]}
                class="rounded border-ink-panel2 bg-ink text-paprika focus:ring-paprika"
              />
              {gettext("Online sessions are fine")}
            </label>
          </div>

          <div>
            <label for="waitlist-email" class="block text-sm font-medium text-parchment-dim mb-1.5">
              {gettext("Your email")}
            </label>
            <input
              id="waitlist-email"
              type="email"
              name="entry[email]"
              value={@form[:email].value}
              placeholder="you@example.com"
              autocomplete="email"
              class="w-full rounded-lg border border-ink-panel2 bg-ink px-3 py-2 text-parchment placeholder-parchment-dim focus:outline-none focus:border-paprika"
            />
            <.field_errors field={@form[:email]} />
          </div>

          <div>
            <label for="waitlist-note" class="block text-sm font-medium text-parchment-dim mb-1.5">
              {gettext("Anything else we should know? (optional)")}
            </label>
            <textarea
              id="waitlist-note"
              name="entry[note]"
              rows="3"
              maxlength="500"
              class="w-full rounded-lg border border-ink-panel2 bg-ink px-3 py-2 text-parchment focus:outline-none focus:border-paprika"
            >{@form[:note].value}</textarea>
            <.field_errors field={@form[:note]} />
          </div>

          <label class="flex items-start gap-3 cursor-pointer text-sm text-parchment-dim">
            <input type="hidden" name="entry[consent]" value="false" />
            <input
              type="checkbox"
              name="entry[consent]"
              value="true"
              checked={@form[:consent].value in [true, "true"]}
              class="mt-0.5 rounded border-ink-panel2 bg-ink text-paprika focus:ring-paprika"
            />
            <span>
              {gettext(
                "I agree that M3Hungry stores what I need help with and my email, only to introduce me to a suitable nutritionist. Deleted after 12 months, or anytime via the link in our email."
              )}
              <a href="/privacy_policy#nutritionist-waitlist" class="text-paprika hover:underline">
                {gettext("Privacy policy")}
              </a>
            </span>
          </label>
          <.field_errors field={@form[:consent]} />

          <div
            :if={@turnstile_site_key}
            id="waitlist-turnstile"
            phx-hook="Turnstile"
            phx-update="ignore"
            data-sitekey={@turnstile_site_key}
          >
          </div>

          <button
            type="submit"
            class="w-full min-h-[44px] py-2.5 rounded-lg bg-paprika hover:bg-paprika-soft text-ink font-bold transition-colors"
          >
            {gettext("Tell me when one joins")}
          </button>
        </.form>
      <% end %>
    </section>
    """
  end

  attr(:field, Phoenix.HTML.FormField, required: true)

  defp field_errors(assigns) do
    ~H"""
    <p
      :for={msg <- Enum.map(@field.errors, &MehungryWeb.CoreComponents.translate_error/1)}
      :if={Phoenix.Component.used_input?(@field)}
      class="mt-1.5 text-xs text-red-400"
    >
      {msg}
    </p>
    """
  end

  @doc "Display label for a topic key."
  def topic_label("weight"), do: gettext("Weight management")
  def topic_label("blood_sugar"), do: gettext("Blood sugar / diabetes")
  def topic_label("pcos"), do: gettext("PCOS")
  def topic_label("cholesterol_heart"), do: gettext("Cholesterol & heart health")
  def topic_label("digestion"), do: gettext("Digestion / IBS")
  def topic_label("kidney"), do: gettext("Kidney health")
  def topic_label("pregnancy"), do: gettext("Pregnancy & breastfeeding")
  def topic_label("food_allergies"), do: gettext("Food allergies & intolerances")
  def topic_label("sports"), do: gettext("Sports performance")
  def topic_label("healthy_eating"), do: gettext("Eating healthier in general")
  def topic_label("other"), do: gettext("Something else")
  def topic_label(other), do: other
end
