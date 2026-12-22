defmodule MehungryWeb.NutritionistLive.ProfileEdit do
  @moduledoc """
  The nutritionist's own profile editor: public-facing details, a photo, the
  practice logo printed on the letterhead, the publish toggle, the weekly hours
  (several windows a day — `WeeklyHours`) and
  days off (`Professionals.create_blocked_date/2`). Payments (Stripe
  onboarding + service pricing) live on the separate `/nutritionist/payments`
  workspace.
  """
  use MehungryWeb, :live_view

  alias Mehungry.Professionals
  alias Mehungry.Professionals.ProfessionalProfile
  alias Mehungry.Storage
  alias MehungryWeb.NutritionistLive.WeeklyHours
  alias MehungryWeb.PracticeLabels

  # ═══════════════════════════════════════════════════════════════════════════
  # Update (mount / events)
  # ═══════════════════════════════════════════════════════════════════════════

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    profile =
      Professionals.get_professional_profile(user.id) || %ProfessionalProfile{user_id: user.id}

    socket =
      socket
      |> assign(:page_title, gettext("Public page"))
      |> assign(:profile, profile)
      # The real address, never localhost (worklist 3-C 10).
      |> assign(:short_link_base, MehungryWeb.SeoUrls.base_url())
      |> assign(:dirty?, false)
      |> assign(:expanded, MapSet.new())
      # The public host, like the link below — never the server it runs on
      # ("localhost" in development, the Fly hostname in production) (5-H).
      |> assign(:short_link_host, URI.parse(MehungryWeb.SeoUrls.base_url()).host)
      |> assign(
        :changeset,
        Professionals.change_professional_profile(profile, %{user_id: user.id})
      )
      |> assign_hours(user.id)
      |> assign(:just_saved, false)
      # The cancellation rule only affects sessions paid online (D-12).
      |> assign(:payments_enabled, Professionals.consultation_payments_enabled?())
      |> assign_days_off()
      |> assign(:timezones, Mehungry.Time.zones())
      |> assign(:remove_photo, false)
      |> allow_upload(:photo,
        accept: ~w(.jpg .jpeg .png .webp),
        max_entries: 1,
        max_file_size: 5_000_000,
        # Upload to storage on selection (not on form submit) so the progress
        # bar advances immediately and the preview is ready before Save.
        auto_upload: true,
        external: &presign_upload/2
      )
      # The practice logo printed on the letterhead (C-10): same flow as the photo.
      |> assign(:remove_logo, false)
      |> allow_upload(:logo,
        accept: ~w(.jpg .jpeg .png .webp),
        max_entries: 1,
        max_file_size: 2_000_000,
        auto_upload: true,
        external: &presign_logo_upload/2
      )

    {:ok, socket}
  end

  # Two pages of one editor (5-K): the public profile, and availability.
  @impl true
  def handle_params(_params, _uri, socket) do
    title =
      if socket.assigns.live_action == :availability,
        do: gettext("Availability"),
        else: gettext("Public page")

    {:noreply, assign(socket, :page_title, title)}
  end

  # Used by the TimezoneDefault hook only when the browser's zone can't be read.
  defp fallback_zone do
    if Gettext.get_locale(MehungryWeb.Gettext) == "el", do: "Europe/Athens", else: nil
  end

  @impl true
  def handle_event("validate", %{"professional_profile" => params} = all, socket) do
    changeset =
      socket.assigns.profile
      |> Professionals.change_professional_profile(with_user_id(params, socket))
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:changeset, changeset)
     |> assign(:just_saved, false)
     |> assign(:dirty?, true)
     |> put_hours(WeeklyHours.merge_params(socket.assigns.hours, all["availability"]))}
  end

  # An "Add …" row was opened: keep it open across re-renders while empty.
  def handle_event("expand_field", %{"field" => field}, socket),
    do: {:noreply, update(socket, :expanded, &MapSet.put(&1, field))}

  def handle_event("add_window", %{"dow" => dow}, socket) do
    hours = WeeklyHours.add_window(socket.assigns.hours, to_int(dow))
    {:noreply, socket |> assign(:dirty?, true) |> put_hours(hours)}
  end

  def handle_event("remove_window", %{"dow" => dow, "index" => index}, socket) do
    hours = WeeklyHours.remove_window(socket.assigns.hours, to_int(dow), to_int(index))
    {:noreply, socket |> assign(:dirty?, true) |> put_hours(hours)}
  end

  def handle_event("add_day_off", %{"blocked_date" => params}, socket) do
    case Professionals.create_blocked_date(socket.assigns.current_user.id, params) do
      {:ok, blocked} ->
        # 6-E: confirmed sessions on the new time off are listed to move.
        stranded =
          Professionals.appointments_on_days(
            socket.assigns.current_user.id,
            blocked.starts_on,
            blocked.ends_on,
            (socket.assigns.profile && socket.assigns.profile.timezone) || "Etc/UTC"
          )

        {:noreply, socket |> assign_days_off() |> assign(:day_off_conflicts, stranded)}

      {:error, changeset} ->
        {:noreply, assign(socket, :day_off_form, to_form(changeset))}
    end
  end

  def handle_event("delete_day_off", %{"id" => id}, socket) do
    Professionals.delete_blocked_date(socket.assigns.current_user.id, to_int(id))
    {:noreply, assign_days_off(socket)}
  end

  @impl true
  def handle_event("save", %{"professional_profile" => params} = all, socket) do
    user = socket.assigns.current_user
    old_photo_url = socket.assigns.profile.photo_url
    old_logo_url = socket.assigns.profile.logo_url
    hours = WeeklyHours.merge_params(socket.assigns.hours, all["availability"])

    if WeeklyHours.errors(hours) != %{} do
      {:noreply,
       socket
       |> put_hours(hours)
       |> put_flash(:error, gettext("Please check your weekly hours."))}
    else
      save_profile(socket, user, params, hours, old_photo_url, old_logo_url)
    end
  end

  @impl true
  def handle_event("cancel-photo", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :photo, ref)}
  end

  @impl true
  def handle_event("remove-photo", _params, socket) do
    {:noreply, assign(socket, :remove_photo, true)}
  end

  @impl true
  def handle_event("keep-photo", _params, socket) do
    {:noreply, assign(socket, :remove_photo, false)}
  end

  @impl true
  def handle_event("cancel-logo", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :logo, ref)}
  end

  @impl true
  def handle_event("remove-logo", _params, socket) do
    {:noreply, assign(socket, :remove_logo, true)}
  end

  @impl true
  def handle_event("keep-logo", _params, socket) do
    {:noreply, assign(socket, :remove_logo, false)}
  end

  defp assign_hours(socket, user_id),
    do: put_hours(socket, WeeklyHours.from_rows(Professionals.list_availabilities(user_id)))

  defp put_hours(socket, hours),
    do: socket |> assign(:hours, hours) |> assign(:hours_errors, WeeklyHours.errors(hours))

  # The upcoming days off and an empty "add" form.
  defp assign_days_off(socket) do
    socket
    |> assign(:days_off, Professionals.list_blocked_dates(socket.assigns.current_user.id))
    |> assign(:day_off_form, to_form(Professionals.change_blocked_date()))
    |> assign(:day_off_conflicts, [])
  end

  defp to_int(v) when is_integer(v), do: v
  defp to_int(v), do: String.to_integer(v)

  defp day_off_label(%{starts_on: d, ends_on: d}), do: MehungryWeb.DateFmt.short(d)

  defp day_off_label(%{starts_on: from, ends_on: to}),
    do: MehungryWeb.DateFmt.short(from) <> " – " <> MehungryWeb.DateFmt.short(to)

  defp save_profile(socket, user, params, hours, old_photo_url, old_logo_url) do
    # The form has no logo field: the logo is only ever set from this socket's
    # own upload. A posted "logo_url" is dropped, so a hand-made post cannot
    # adopt another practice's stored logo (and later delete it by replacing it).
    attrs =
      params
      |> Map.delete("logo_url")
      |> with_user_id(socket)
      |> maybe_put_photo(socket)
      |> maybe_put_logo(socket)

    result =
      case socket.assigns.profile do
        %ProfessionalProfile{id: nil} -> Professionals.create_professional_profile(attrs)
        profile -> Professionals.update_professional_profile(profile, attrs)
      end

    case result do
      {:ok, profile} ->
        Professionals.replace_availabilities(user.id, WeeklyHours.to_rows(hours))

        cleanup_replaced_image(old_photo_url, profile.photo_url)
        cleanup_replaced_image(old_logo_url, profile.logo_url)

        {:noreply,
         socket
         |> assign(:profile, profile)
         |> assign(:remove_photo, false)
         |> assign(:remove_logo, false)
         |> assign(:changeset, Professionals.change_professional_profile(profile))
         |> assign_hours(user.id)
         |> assign(:just_saved, true)
         |> assign(:dirty?, false)
         |> put_flash(:info, profile_saved_flash(profile))}

      {:error, changeset} ->
        {:noreply,
         socket
         |> assign(:changeset, Map.put(changeset, :action, :insert))
         |> put_hours(hours)
         |> put_flash(:error, gettext("Please fix the errors below."))}
    end
  end

  defp with_user_id(params, socket),
    do: Map.put(params, "user_id", socket.assigns.current_user.id)

  # Resolve the photo for this save: a freshly uploaded file wins; otherwise, if
  # the nutritionist asked to remove their current photo, clear it; else leave
  # the stored value untouched (so it survives an unrelated field edit).
  defp maybe_put_photo(attrs, socket) do
    case consume_uploaded_entries(socket, :photo, fn %{public_url: public_url}, _entry ->
           {:ok, public_url}
         end) do
      [photo_url | _] -> Map.put(attrs, "photo_url", photo_url)
      [] -> if socket.assigns.remove_photo, do: Map.put(attrs, "photo_url", nil), else: attrs
    end
  end

  # The same rule for the practice logo.
  defp maybe_put_logo(attrs, socket) do
    case consume_uploaded_entries(socket, :logo, fn %{public_url: public_url}, _entry ->
           {:ok, public_url}
         end) do
      [logo_url | _] -> Map.put(attrs, "logo_url", logo_url)
      [] -> if socket.assigns.remove_logo, do: Map.put(attrs, "logo_url", nil), else: attrs
    end
  end

  # Delete the previous object once the profile no longer points at it (replaced
  # or removed), so swapping a photo or logo doesn't orphan files in storage.
  # `delete_by_url/1` is a no-op for URLs we don't own.
  defp cleanup_replaced_image(old_url, new_url)
       when is_binary(old_url) and old_url != "" and old_url != new_url do
    Storage.delete_by_url(old_url)
    :ok
  end

  defp cleanup_replaced_image(_old_url, _new_url), do: :ok

  defp error_to_string(:too_large), do: gettext("That image is too large (max 5 MB).")
  defp error_to_string(:not_accepted), do: gettext("Please choose a JPG, PNG or WebP image.")
  defp error_to_string(:too_many_files), do: gettext("Please choose a single image.")
  defp error_to_string(_), do: gettext("That file could not be uploaded.")

  defp logo_error_to_string(:too_large), do: gettext("That image is too large (max 2 MB).")
  defp logo_error_to_string(err), do: error_to_string(err)

  # Initial letter for the empty-photo avatar, read live from the changeset so it
  # tracks the display-name field as it's typed.
  attr(:field, Phoenix.HTML.FormField, required: true)
  attr(:label, :string, required: true)
  attr(:add_label, :string, required: true)
  attr(:expanded, :any, required: true)
  slot(:inner_block, required: true)

  # An optional field shown as a quiet "+ Add …" row until it has a value or
  # the nutritionist opens it (worklist 3-C 10). The input stays in the DOM
  # either way, so saving never drops it.
  defp optional_field(assigns) do
    assigns =
      assign(
        assigns,
        :open?,
        present?(assigns.field.value) or
          MapSet.member?(assigns.expanded, assigns.field.field |> to_string())
      )

    ~H"""
    <div id={"optional-#{@field.field}"}>
      <.field :if={@open?} label={@label}>
        {render_slot(@inner_block)}
      </.field>
      <%!-- Closed: the input stays in the form (hidden) so a save never drops
           it; the row asks the server to open it. --%>
      <div :if={not @open?}>
        <button
          type="button"
          phx-click="expand_field"
          phx-value-field={@field.field}
          class="text-sm text-paprika hover:underline"
        >
          + {@add_label}
        </button>
        <div class="hidden">{render_slot(@inner_block)}</div>
      </div>
    </div>
    """
  end

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  defp display_initial(changeset, email) do
    case Ecto.Changeset.get_field(changeset, :display_name) do
      name when is_binary(name) and name != "" -> String.first(name)
      _ -> MehungryWeb.CoreComponents.initial(nil, email)
    end
  end

  defp presign_upload(entry, socket) do
    key = MehungryWeb.Uploads.key_for("profile_photos", entry)
    {:ok, MehungryWeb.Uploads.meta(entry, key, 5_000_000), socket}
  end

  defp presign_logo_upload(entry, socket) do
    key = MehungryWeb.Uploads.key_for("practice_logos", entry)
    {:ok, MehungryWeb.Uploads.meta(entry, key, 2_000_000), socket}
  end

  defp profile_saved_flash(%{is_public: true, slug: slug}) when is_binary(slug),
    do: gettext("Profile saved and published at /nutritionists/%{slug}.", slug: slug)

  defp profile_saved_flash(_), do: gettext("Profile saved.")

  # ═══════════════════════════════════════════════════════════════════════════
  # Render
  # ═══════════════════════════════════════════════════════════════════════════

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-3xl">
      <div
        :if={@just_saved and @live_action != :availability and @profile.is_public and @profile.slug}
        id="saved-banner"
        class="mb-6 flex flex-wrap items-center justify-between gap-3 rounded-xl border border-basil/30 bg-basil/10 px-4 py-3"
      >
        <p class="text-parchment text-sm">{gettext("Saved. This is what clients see now.")}</p>
        <a
          href={~p"/nutritionists/#{@profile.slug}"}
          target="_blank"
          class="px-4 py-2 rounded-lg bg-paprika hover:bg-paprika-soft text-ink text-sm font-medium transition"
        >
          {gettext("View public profile")}
        </a>
      </div>

      <.form
        :let={f}
        id="profile-form"
        for={@changeset}
        phx-change="validate"
        phx-submit="save"
        class="space-y-8"
      >
        <%= if @live_action == :availability do %>
          <div>
            <MehungryWeb.NutritionistNav.breadcrumbs
              class="mb-1"
              items={[
                {gettext("Schedule"), ~p"/nutritionist/appointments"},
                {gettext("Availability"), nil}
              ]}
            />
            <h1 class="text-2xl font-display font-bold text-parchment">{gettext("Availability")}</h1>
            <p class="text-parchment-dim text-sm mt-1">
              {gettext("When clients can book you: your timezone, weekly hours and days off.")}
            </p>
            <p
              :if={is_nil(@profile.id)}
              id="availability-needs-profile"
              class="mt-3 rounded-lg border border-status-warn/40 bg-status-warn/10 px-3 py-2 text-sm text-parchment"
            >
              {gettext("Set up your public page first — your name, city and a short bio.")}
              <.link navigate={~p"/nutritionist/profile"} class="text-paprika hover:underline">
                {gettext("Public page →")}
              </.link>
            </p>
          </div>
        <% else %>
          <%!-- Header: the title and the Draft / Public switch (worklist 3-C 10). --%>
          <div class="flex flex-wrap items-center justify-between gap-3">
            <h1 class="text-2xl font-display font-bold text-parchment">
              {gettext("Public page")}
            </h1>
            <div class="flex items-center gap-3">
              <a
                :if={@profile.slug && @profile.is_public}
                href={~p"/nutritionists/#{@profile.slug}"}
                target="_blank"
                class="text-sm text-paprika hover:text-paprika-soft"
              >
                {gettext("View public page →")}
              </a>
              <label
                id="publish-switch"
                class="inline-flex items-center gap-2 rounded-full border border-line bg-ink-panel px-3 py-1.5 text-sm cursor-pointer"
              >
                <input type="hidden" name={f[:is_public].name} value="false" />
                <input
                  type="checkbox"
                  name={f[:is_public].name}
                  value="true"
                  checked={Phoenix.HTML.Form.normalize_value("checkbox", f[:is_public].value)}
                  class="rounded"
                />
                <%= if Phoenix.HTML.Form.normalize_value("checkbox", f[:is_public].value) do %>
                  <.icon name="hero-globe-alt" class="w-4 h-4 text-status-ok" />
                  <span class="font-medium text-parchment">{gettext("Public")}</span>
                <% else %>
                  <.icon name="hero-eye-slash" class="w-4 h-4 text-parchment-dim" />
                  <span class="font-medium text-parchment">{gettext("Draft")}</span>
                <% end %>
              </label>
            </div>
            <p class="basis-full text-parchment-dim text-xs">
              {gettext(
                "A display name, city and short bio are required to publish. Public profiles appear in the nutritionist directory and search engines."
              )}
            </p>
            <%!-- Public but not in the directory (5-I): say what is missing. --%>
            <% gaps = Mehungry.Professionals.directory_gaps(@profile) -- [:not_public] %>
            <div
              :if={@profile && @profile.is_public && gaps != []}
              id="directory-gaps"
              class="basis-full rounded-lg border border-status-warn/40 bg-status-warn/10 px-3 py-2 text-xs text-parchment"
            >
              <p class="font-semibold">
                {gettext(
                  "Your page is public, but not in the directory yet. It lists dietitians and nutritionists who:"
                )}
              </p>
              <ul class="mt-1 list-disc pl-5 space-y-0.5">
                <li :if={:profession in gaps}>
                  {gettext(
                    "say so in their title — e.g. \"Clinical dietitian\" or \"Διαιτολόγος - Διατροφολόγος\""
                  )}
                </li>
                <li :if={:credential in gaps}>
                  {gettext(
                    "give a degree, a licence number or the register they belong to (Credentials, below)"
                  )}
                </li>
                <li :if={:bio in gaps}>{gettext("have a short bio about their practice")}</li>
              </ul>
            </div>
          </div>
        <% end %>
        <!-- Public details -->
        <section
          :if={@live_action != :availability}
          class="bg-ink-panel border border-ink-panel2 rounded-xl p-6 space-y-4"
        >
          <h2 class="text-lg font-semibold text-parchment">
            {gettext("Public details")}
          </h2>

          <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
            <.field label={gettext("Display name")}>
              <.input
                field={f[:display_name]}
                type="text"
                placeholder={gettext("e.g. Sarah Murphy")}
                class="w-full"
              />
            </.field>
            <.field label={gettext("Specialization")}>
              <.input
                field={f[:specialization]}
                type="text"
                placeholder={gettext("Clinical Dietitian")}
                class="w-full"
              />
            </.field>
          </div>

          <.field label={gettext("Short bio")}>
            <.input field={f[:bio]} type="textarea" rows="3" class="w-full" />
          </.field>
          <.optional_field
            field={f[:education]}
            label={gettext("Education")}
            add_label={gettext("Add education")}
            expanded={@expanded}
          >
            <.input field={f[:education]} type="textarea" rows="3" class="w-full" />
          </.optional_field>
          <.optional_field
            field={f[:scientific_contributions]}
            label={gettext("Scientific contributions")}
            add_label={gettext("Add scientific contributions")}
            expanded={@expanded}
          >
            <.input field={f[:scientific_contributions]} type="textarea" rows="3" class="w-full" />
          </.optional_field>
          <.optional_field
            field={f[:professional_achievements]}
            label={gettext("Professional achievements")}
            add_label={gettext("Add professional achievements")}
            expanded={@expanded}
          >
            <.input field={f[:professional_achievements]} type="textarea" rows="3" class="w-full" />
          </.optional_field>

          <div>
            <label class="block text-sm text-parchment-dim mb-1">{gettext("Profile photo")}</label>
            <p class="text-parchment-dim text-xs mb-3">
              {gettext(
                "A clear, friendly headshot — shown on your public profile and in the nutritionist directory. JPG, PNG or WebP, up to 5 MB."
              )}
            </p>

            <div class="flex items-center gap-4" phx-drop-target={@uploads.photo.ref}>
              <div class="shrink-0">
                <%!-- Selected-but-unsaved file preview wins over the stored photo. --%>
                <.live_img_preview
                  :for={entry <- @uploads.photo.entries}
                  entry={entry}
                  class="w-24 h-24 rounded-full object-cover border border-ink-panel2"
                />
                <img
                  :if={
                    @uploads.photo.entries == [] and not is_nil(@profile.photo_url) and
                      not @remove_photo
                  }
                  src={@profile.photo_url}
                  class="w-24 h-24 rounded-full object-cover border border-ink-panel2"
                />
                <div
                  :if={@uploads.photo.entries == [] and (is_nil(@profile.photo_url) or @remove_photo)}
                  class="w-24 h-24 rounded-full bg-paprika/10 text-paprika flex items-center justify-center font-bold text-3xl"
                >
                  {display_initial(@changeset, @current_user.email)}
                </div>
              </div>

              <div class="space-y-2">
                <%!-- The native file input is hidden app-wide (essentials.css), so a
                     styled <label> tied to its ref is the visible, clickable trigger. --%>
                <label
                  for={@uploads.photo.ref}
                  class="inline-flex items-center gap-2 px-3 py-1.5 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm cursor-pointer transition"
                >
                  <.icon name="hero-arrow-up-tray" class="w-4 h-4" />
                  {if @profile.photo_url, do: gettext("Change photo"), else: gettext("Choose photo")}
                </label>
                <.live_file_input upload={@uploads.photo} />

                <div :for={entry <- @uploads.photo.entries} class="flex items-center gap-3">
                  <span class="text-parchment-dim text-xs">{entry.progress}%</span>
                  <button
                    type="button"
                    phx-click="cancel-photo"
                    phx-value-ref={entry.ref}
                    class="text-xs text-paprika hover:text-paprika-soft"
                  >
                    {gettext("Cancel")}
                  </button>
                </div>

                <button
                  :if={
                    @uploads.photo.entries == [] and not is_nil(@profile.photo_url) and
                      not @remove_photo
                  }
                  type="button"
                  phx-click="remove-photo"
                  class="text-xs text-parchment-dim hover:text-paprika"
                >
                  {gettext("Remove photo")}
                </button>
                <div :if={@remove_photo} class="space-y-1">
                  <button
                    type="button"
                    phx-click="keep-photo"
                    class="text-xs text-parchment-dim hover:text-paprika"
                  >
                    {gettext("Keep current photo")}
                  </button>
                  <p class="text-parchment-dim text-xs">
                    {gettext("Your photo will be removed when you save.")}
                  </p>
                </div>
              </div>
            </div>

            <p :for={err <- upload_errors(@uploads.photo)} class="text-rose-400 text-xs mt-2">
              {error_to_string(err)}
            </p>
            <%= for entry <- @uploads.photo.entries, err <- upload_errors(@uploads.photo, entry) do %>
              <p class="text-rose-400 text-xs mt-2">{error_to_string(err)}</p>
            <% end %>
          </div>
        </section>

        <!-- Practice: what you help with, languages, how you meet clients -->
        <section
          :if={@live_action != :availability}
          id="practice-details"
          class="bg-ink-panel border border-ink-panel2 rounded-xl p-6 space-y-5"
        >
          <div>
            <h2 class="text-lg font-semibold text-parchment">
              {gettext("Your practice")}
            </h2>
            <p class="text-parchment-dim text-sm mt-1">
              {gettext(
                "Shown on your profile and used by the directory filters. People who ask us to find them a nutritionist are matched to you by these topics."
              )}
            </p>
          </div>

          <.check_group
            legend={gettext("What you help with")}
            name="professional_profile[specialties][]"
            options={
              Enum.map(ProfessionalProfile.specialties(), &{PracticeLabels.specialty_label(&1), &1})
            }
            selected={list_value(f[:specialties].value)}
          />

          <.check_group
            legend={gettext("Languages you consult in")}
            name="professional_profile[languages][]"
            options={
              Enum.map(ProfessionalProfile.languages(), &{PracticeLabels.language_label(&1), &1})
            }
            selected={list_value(f[:languages].value)}
          />

          <fieldset>
            <legend class="block text-sm text-parchment-dim mb-2">
              {gettext("How you see clients")}
            </legend>
            <div class="flex flex-wrap gap-4">
              <label class="flex min-h-[44px] items-center gap-2 text-sm text-parchment">
                <.input field={f[:consults_in_person]} type="checkbox" />
                {gettext("In person, at your office")}
              </label>
              <label class="flex min-h-[44px] items-center gap-2 text-sm text-parchment">
                <.input field={f[:consults_online]} type="checkbox" />
                {gettext("Online (video call)")}
              </label>
            </div>
          </fieldset>

          <p class="text-parchment-dim text-sm">
            {gettext("Your services and prices are set on the")}
            <a href="/nutritionist/payments" class="text-paprika hover:text-paprika-soft">{gettext(
              "Payments"
            )}</a>
            {gettext("page and listed on your profile.")}
          </p>
        </section>

        <!-- Credentials -->
        <section
          :if={@live_action != :availability}
          id="credentials"
          class="bg-ink-panel border border-ink-panel2 rounded-xl p-6 space-y-4"
        >
          <div>
            <h2 class="text-lg font-semibold text-parchment">
              {gettext("Credentials")}
            </h2>
            <p class="text-parchment-dim text-sm mt-1">
              {gettext(
                "Clients check these before they book. Shown on your profile as you enter them; where the register has a public lookup we link to it."
              )}
            </p>
          </div>
          <.field label={gettext("Degree")}>
            <.input
              field={f[:degree]}
              type="text"
              placeholder={gettext("e.g. BSc Nutrition and Dietetics, Harokopio University")}
              class="w-full"
            />
          </.field>
          <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
            <.field label={gettext("Licence to practise (number)")}>
              <.input field={f[:licence_number]} type="text" class="w-full" />
            </.field>
            <div></div>
            <.field label={gettext("Professional association or register")}>
              <.input
                field={f[:registration_body]}
                type="text"
                placeholder={gettext("e.g. ΠΣΔΔ, HCPC, CORU")}
                class="w-full"
              />
            </.field>
            <.field label={gettext("Membership or registration number")}>
              <.input field={f[:registration_number]} type="text" class="w-full" />
            </.field>
          </div>
        </section>

        <!-- Personal short link -->
        <section
          :if={@live_action != :availability}
          class="bg-ink-panel border border-ink-panel2 rounded-xl p-6 space-y-4"
        >
          <h2 class="text-lg font-semibold text-parchment">
            {gettext("Personal short link")}
          </h2>
          <p class="text-parchment-dim text-sm">
            {gettext(
              "A short, memorable link to print on cards or drop in your social bios. It redirects visitors to your public profile."
            )}
          </p>
          <.field label={gettext("Handle")}>
            <div class="flex items-center gap-2">
              <span class="text-parchment-dim text-sm whitespace-nowrap">{@short_link_host}/@</span>
              <.input field={f[:handle]} type="text" placeholder={gettext("yourname")} class="flex-1" />
            </div>
          </.field>
          <div :if={(f[:handle].value || "") != ""} class="flex items-center gap-3 flex-wrap">
            <code class="text-parchment text-sm break-all">
              {@short_link_base}/@{f[:handle].value}
            </code>
            <.copy_button
              id="copy-profile-link"
              text={"#{@short_link_base}/@#{f[:handle].value}"}
              label={gettext("Copy link")}
              class="py-1.5"
            />
          </div>
          <p
            :if={(f[:handle].value || "") != "" and not @profile.is_public}
            class="text-parchment-dim text-xs"
          >
            {gettext("Publish your profile below for this link to go live.")}
          </p>
        </section>

        <!-- Contact & location -->
        <section
          :if={@live_action != :availability}
          class="bg-ink-panel border border-ink-panel2 rounded-xl p-6 space-y-4"
        >
          <h2 class="text-lg font-semibold text-parchment">
            {gettext("Contact & location")}
          </h2>
          <p class="text-parchment-dim text-sm">
            {gettext(
              "The city is used to rank your profile for local searches (e.g. “dietitian Dublin”)."
            )}
          </p>
          <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
            <.field label={gettext("City")}>
              <.input
                field={f[:city]}
                type="text"
                placeholder={gettext("e.g. Dublin")}
                class="w-full"
              />
            </.field>
            <.field label={gettext("Region")}>
              <.input
                field={f[:region]}
                type="text"
                placeholder={gettext("e.g. Leinster")}
                class="w-full"
              />
            </.field>
            <.field label={gettext("Office address")}>
              <.input field={f[:office_address]} type="text" class="w-full" />
            </.field>
            <.field label={gettext("Phone")}>
              <.input field={f[:phone]} type="text" class="w-full" />
            </.field>
            <.field label={gettext("Contact email")}>
              <.input field={f[:contact_email]} type="text" class="w-full" />
            </.field>
            <.optional_field
              field={f[:website_url]}
              label={gettext("Website")}
              add_label={gettext("Add a website")}
              expanded={@expanded}
            >
              <.input field={f[:website_url]} type="text" placeholder="https://" class="w-full" />
            </.optional_field>
          </div>

          <%!-- Practice logo (C-10): printed on the letterhead only. --%>
          <div id="practice-logo">
            <label class="block text-sm text-parchment-dim mb-1">{gettext("Practice logo")}</label>
            <p class="text-parchment-dim text-xs mb-3">
              {gettext(
                "Printed at the top of the meal plan handout and the client record. JPG, PNG or WebP, up to 2 MB."
              )}
            </p>

            <div class="flex flex-wrap items-center gap-4" phx-drop-target={@uploads.logo.ref}>
              <%!-- Selected-but-unsaved file preview wins over the stored logo.
                   White tile: a dark logo on a transparent PNG stays visible. --%>
              <.live_img_preview
                :for={entry <- @uploads.logo.entries}
                entry={entry}
                class="h-12 w-auto max-w-[12rem] object-contain bg-white rounded border border-ink-panel2 p-0.5"
              />
              <img
                :if={@uploads.logo.entries == [] and present?(@profile.logo_url) and not @remove_logo}
                id="practice-logo-current"
                src={@profile.logo_url}
                alt=""
                class="h-12 w-auto max-w-[12rem] object-contain bg-white rounded border border-ink-panel2 p-0.5"
              />

              <div class="flex flex-col items-start gap-2">
                <label
                  for={@uploads.logo.ref}
                  class="inline-flex items-center gap-2 px-3 py-1.5 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm cursor-pointer transition"
                >
                  <.icon name="hero-arrow-up-tray" class="w-4 h-4" />
                  {if present?(@profile.logo_url),
                    do: gettext("Change logo"),
                    else: gettext("Choose logo")}
                </label>
                <.live_file_input upload={@uploads.logo} />

                <div :for={entry <- @uploads.logo.entries} class="flex items-center gap-3">
                  <span class="text-parchment-dim text-xs">{entry.progress}%</span>
                  <button
                    type="button"
                    phx-click="cancel-logo"
                    phx-value-ref={entry.ref}
                    class="text-xs text-paprika hover:text-paprika-soft"
                  >
                    {gettext("Cancel")}
                  </button>
                </div>

                <button
                  :if={
                    @uploads.logo.entries == [] and present?(@profile.logo_url) and not @remove_logo
                  }
                  type="button"
                  phx-click="remove-logo"
                  class="text-xs text-parchment-dim hover:text-paprika"
                >
                  {gettext("Remove logo")}
                </button>
                <div :if={@remove_logo} class="space-y-1">
                  <button
                    type="button"
                    phx-click="keep-logo"
                    class="text-xs text-parchment-dim hover:text-paprika"
                  >
                    {gettext("Keep current logo")}
                  </button>
                  <p class="text-parchment-dim text-xs">
                    {gettext("Your logo will be removed when you save.")}
                  </p>
                </div>
              </div>
            </div>

            <p :for={err <- upload_errors(@uploads.logo)} class="text-rose-400 text-xs mt-2">
              {logo_error_to_string(err)}
            </p>
            <%= for entry <- @uploads.logo.entries, err <- upload_errors(@uploads.logo, entry) do %>
              <p class="text-rose-400 text-xs mt-2">{logo_error_to_string(err)}</p>
            <% end %>
          </div>
        </section>

        <!-- Availability (its own page since 5-K: /nutritionist/availability) -->
        <section
          :if={@live_action == :availability}
          class="bg-ink-panel border border-ink-panel2 rounded-xl p-6 space-y-4"
        >
          <h2 class="text-lg font-semibold text-parchment">
            {gettext("Weekly availability")}
          </h2>
          <p class="text-parchment-dim text-sm">
            {gettext(
              "Set the hours you take appointments each week. A day can have more than one block of hours (e.g. 09:00–14:00 and 17:00–21:00). No times are offered on public holidays or your days off below."
            )}
          </p>
          <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
            <.field label={gettext("Timezone")}>
              <%!-- TimezoneDefault pre-selects the browser's zone while nothing is
                   chosen yet; it never replaces a saved value. --%>
              <.input
                field={f[:timezone]}
                type="select"
                options={@timezones}
                prompt={gettext("Select your timezone")}
                phx-hook="TimezoneDefault"
                data-fallback-zone={fallback_zone()}
              />
              <p class="text-parchment-dim text-xs mt-1">
                {gettext("Your weekly hours and every appointment time are in this timezone.")}
              </p>
              <p :if={is_nil(@profile.timezone)} class="text-paprika text-xs mt-1">
                {gettext(
                  "No timezone saved yet, so your times are treated as UTC. Pick yours and save."
                )}
              </p>
            </.field>
            <.field label={gettext("Default appointment length (minutes)")}>
              <.input
                field={f[:appointment_slot_minutes]}
                type="number"
                min="15"
                step="15"
                class="w-full"
              />
              <p class="text-parchment-dim text-xs mt-1">
                {gettext("When a client books a service, its own length is used instead.")}
              </p>
            </.field>
          </div>
          <WeeklyHours.grid model={@hours} errors={@hours_errors} />

          <%!-- Instant booking for returning clients (worklist Phase 4). --%>
          <label id="instant-booking" class="flex items-start gap-3 pt-2 cursor-pointer">
            <input type="hidden" name={f[:instant_booking_returning].name} value="false" />
            <input
              type="checkbox"
              name={f[:instant_booking_returning].name}
              value="true"
              checked={
                Phoenix.HTML.Form.normalize_value("checkbox", f[:instant_booking_returning].value)
              }
              class="mt-0.5 rounded"
            />
            <span>
              <span class="block text-sm font-medium text-parchment">
                {gettext("Returning clients book instantly")}
              </span>
              <span class="block text-xs text-parchment-dim">
                {gettext(
                  "Your clients, and anyone you have met before, get a confirmed appointment straight away instead of sending a request. New people still send a request, and paid sessions always wait for you."
                )}
              </span>
            </span>
          </label>

          <%!-- Cancellation rule for sessions paid online (outside review D-12). --%>
          <fieldset :if={@payments_enabled} id="cancellation-rule" class="pt-4 scroll-mt-24">
            <legend class="block text-sm font-medium text-parchment">
              {gettext("Cancellation rule for sessions paid online")}
            </legend>
            <div class="mt-2 space-y-2">
              <label
                :for={rule <- cancellation_rules()}
                class="flex items-start gap-3 cursor-pointer"
              >
                <input
                  type="radio"
                  name={f[:cancellation_policy].name}
                  value={rule.key}
                  checked={to_string(f[:cancellation_policy].value || "standard") == rule.key}
                  class="mt-0.5 border-ink-panel2 bg-ink text-paprika focus:ring-paprika"
                />
                <span>
                  <span class="block text-sm font-medium text-parchment">
                    {MehungryWeb.CancellationRuleText.name(rule.key)}
                  </span>
                  <span class="block text-xs text-parchment-dim">
                    {MehungryWeb.CancellationRuleText.sentence(rule)}
                  </span>
                </span>
              </label>
            </div>
            <p class="text-parchment-dim text-xs mt-2">
              {gettext(
                "Applies to sessions paid online and booked from now on. Sessions already booked keep the rule they were booked under. A request cancelled before you accept it is never charged."
              )}
            </p>
          </fieldset>

          <%!-- Follow-up reminders, all off until turned on (outside review D-7). --%>
          <fieldset id="follow-up-reminders" class="pt-4 scroll-mt-24 space-y-3">
            <legend class="block text-sm font-medium text-parchment">
              {gettext("Follow-up reminders")}
            </legend>
            <p class="text-parchment-dim text-xs">
              {gettext("Sent by email. Each one is off until you choose it.")}
            </p>
            <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
              <.field label={gettext("Remind me to write the visit note")}>
                <.input
                  field={f[:note_reminder_hours]}
                  type="select"
                  options={note_reminder_options()}
                  prompt={gettext("Off")}
                />
                <p class="text-parchment-dim text-xs mt-1">
                  {gettext(
                    "After a session with a client, if no visit note has been written for it yet."
                  )}
                </p>
              </.field>
              <.field label={gettext("Nudge a client who has logged nothing")}>
                <.input
                  field={f[:logging_nudge_days]}
                  type="select"
                  options={logging_nudge_options()}
                  prompt={gettext("Off")}
                />
                <p class="text-parchment-dim text-xs mt-1">
                  {gettext(
                    "We email the client once, in their language, with a link to their calendar. Another one only after they log again and then stop. Only clients who have given consent to share health information get it."
                  )}
                </p>
              </.field>
            </div>
            <label id="quiet-digest" class="flex items-start gap-3 cursor-pointer">
              <input type="hidden" name={f[:quiet_digest_enabled].name} value="false" />
              <input
                type="checkbox"
                name={f[:quiet_digest_enabled].name}
                value="true"
                checked={
                  Phoenix.HTML.Form.normalize_value("checkbox", f[:quiet_digest_enabled].value)
                }
                class="mt-0.5 rounded"
              />
              <span>
                <span class="block text-sm font-medium text-parchment">
                  {gettext("Monthly list of clients not seen in 30+ days")}
                </span>
                <span class="block text-xs text-parchment-dim">
                  {gettext(
                    "An email to you once a month, the first soon after you turn it on. Your clients are not contacted."
                  )}
                </span>
              </span>
            </label>
          </fieldset>
        </section>

        <%!-- Sticky save bar: always reachable, says whether anything is unsaved. --%>
        <div
          id="save-bar"
          class="sticky bottom-14 md:bottom-0 z-20 -mx-4 md:-mx-8 flex items-center justify-end gap-4 border-t border-line bg-ink-panel/95 px-4 md:px-8 py-3 backdrop-blur"
        >
          <p id="save-state" role="status" class="mr-auto flex items-center gap-1.5 text-sm">
            <%= if @dirty? do %>
              <.icon name="hero-pencil-square" class="w-4 h-4 text-status-warn" />
              <span class="text-parchment">{gettext("Unsaved changes")}</span>
            <% else %>
              <.icon name="hero-check-circle" class="w-4 h-4 text-status-ok" />
              <span class="text-parchment-dim">{gettext("All changes saved")}</span>
            <% end %>
          </p>
          <button
            type="submit"
            phx-disable-with={gettext("Saving…")}
            class="px-5 py-2.5 rounded-lg bg-paprika hover:bg-paprika-soft text-ink font-medium text-sm transition"
          >
            {if @live_action == :availability,
              do: gettext("Save availability"),
              else: gettext("Save profile")}
          </button>
        </div>
      </.form>

      <!-- Days off: saved straight away, outside the profile form -->
      <section
        :if={@live_action == :availability}
        id="days-off"
        class="mt-8 bg-ink-panel border border-ink-panel2 rounded-xl p-6 space-y-4"
      >
        <div>
          <h2 class="text-lg font-semibold text-parchment">{gettext("Days off")}</h2>
          <p class="text-parchment-dim text-sm mt-1">
            {gettext(
              "Holidays, leave, a conference: no times are offered on these days. Public holidays are closed already. Saved as soon as you add them."
            )}
          </p>
        </div>

        <ul :if={@days_off != []} class="divide-y divide-ink-panel2">
          <li
            :for={d <- @days_off}
            id={"day-off-#{d.id}"}
            class="flex items-center justify-between gap-3 py-2"
          >
            <span class="text-parchment text-sm tabular-nums">
              {day_off_label(d)}
              <span :if={d.reason} class="text-parchment-dim"> · {d.reason}</span>
            </span>
            <button
              type="button"
              phx-click="delete_day_off"
              phx-value-id={d.id}
              class="text-xs text-parchment-dim hover:text-paprika"
            >
              {gettext("Remove")}
            </button>
          </li>
        </ul>

        <div
          :if={@day_off_conflicts != []}
          id="day-off-conflicts"
          role="alert"
          class="mb-4 rounded-lg border border-status-warn/50 bg-status-warn/10 px-3 py-2 text-sm"
        >
          <p class="font-semibold text-parchment">
            {ngettext(
              "1 confirmed session falls on this time off — move or cancel it:",
              "%{count} confirmed sessions fall on this time off — move or cancel them:",
              length(@day_off_conflicts)
            )}
          </p>
          <ul class="mt-1 space-y-0.5 text-xs">
            <li :for={appt <- @day_off_conflicts}>
              <.link
                navigate={
                  ~p"/nutritionist/appointments?#{[date: Date.to_iso8601(Mehungry.Time.to_local(appt.scheduled_at, @profile.timezone || "Etc/UTC") |> NaiveDateTime.to_date())]}"
                }
                class="text-paprika hover:underline"
              >
                {MehungryWeb.ClientNames.name(appt.client)} · {Mehungry.Time.to_local(
                  appt.scheduled_at,
                  @profile.timezone || "Etc/UTC"
                )
                |> MehungryWeb.DateFmt.strftime("%a %-d %b, %H:%M")}
              </.link>
            </li>
          </ul>
        </div>

        <.form
          for={@day_off_form}
          id="day-off-form"
          phx-submit="add_day_off"
          class="flex flex-wrap items-end gap-3"
        >
          <.field label={gettext("From")}>
            <.input field={@day_off_form[:starts_on]} type="date" required />
          </.field>
          <.field label={gettext("To (optional)")}>
            <.input field={@day_off_form[:ends_on]} type="date" />
          </.field>
          <.field label={gettext("Note (optional)")}>
            <.input
              field={@day_off_form[:reason]}
              type="text"
              placeholder={gettext("e.g. Summer holiday")}
            />
          </.field>
          <button
            type="submit"
            class="px-4 py-2 rounded-lg border border-paprika/40 text-paprika hover:bg-paprika/10 text-sm transition"
          >
            {gettext("Add days off")}
          </button>
        </.form>
      </section>
    </div>
    """
  end

  # A wrapping row of checkbox chips for a list field. The leading hidden ""
  # lets an all-unchecked group clear the list (the changeset drops blanks).
  attr(:legend, :string, required: true)
  attr(:name, :string, required: true)
  attr(:options, :list, required: true)
  attr(:selected, :list, default: [])

  defp check_group(assigns) do
    ~H"""
    <fieldset>
      <legend class="block text-sm text-parchment-dim mb-2">{@legend}</legend>
      <input type="hidden" name={@name} value="" />
      <div class="flex flex-wrap gap-2">
        <label
          :for={{label, value} <- @options}
          class="flex min-h-11 items-center gap-2 cursor-pointer select-none rounded-lg border border-ink-panel2 bg-ink px-3 py-1.5 hover:border-paprika/60 transition"
        >
          <input
            type="checkbox"
            name={@name}
            value={value}
            checked={value in @selected}
            class="rounded border-ink-panel2 bg-ink text-paprika focus:ring-paprika"
          />
          <span class="text-sm text-parchment">{label}</span>
        </label>
      </div>
    </fieldset>
    """
  end

  defp list_value(values) when is_list(values), do: values
  defp list_value(_), do: []

  defp cancellation_rules,
    do:
      Enum.map(Professionals.CancellationPolicy.keys(), &Professionals.CancellationPolicy.rule/1)

  # The follow-up reminder choices (D-7); "Off" is the select's prompt (blank → nil).
  defp note_reminder_options do
    for h <- ProfessionalProfile.note_reminder_hours(),
        do: {gettext("%{n} hours after the session", n: h), h}
  end

  defp logging_nudge_options do
    for d <- ProfessionalProfile.logging_nudge_days(),
        do: {gettext("After %{n} days with nothing logged", n: d), d}
  end
end
