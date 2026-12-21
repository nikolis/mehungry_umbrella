defmodule Mehungry.Professionals.ProfessionalProfile do
  use Ecto.Schema
  import Ecto.Changeset

  schema "professional_profiles" do
    field(:specialization, :string)
    field(:bio, :string)

    # Identity / public
    field(:display_name, :string)
    field(:slug, :string)
    # Short, user-chosen vanity handle powering the personal short link
    # `/@handle` (see `docs/features/professionals/personal_handle.md`). Distinct
    # from `slug`, which stays the stable, SEO-indexed canonical URL key.
    field(:handle, :string)
    field(:photo_url, :string)
    # The practice logo printed on the letterhead of the meal-plan handout and
    # the client record (C-10). Not part of the public profile or the API.
    field(:logo_url, :string)
    field(:is_public, :boolean, default: false)

    # Details
    # The professional register the nutritionist says they are on, and their
    # number on it. Self-declared — shown as such, never presented as verified.
    field(:registration_body, :string)
    field(:registration_number, :string)
    field(:education, :string)
    field(:scientific_contributions, :string)
    field(:professional_achievements, :string)
    # Credentials a client looks for (P2-07): the degree and the state licence
    # to practise ("άδεια άσκησης επαγγέλματος" in Greece). Self-declared, like
    # the register fields.
    field(:degree, :string)
    field(:licence_number, :string)

    # Practice (P2-07). `specialties` uses the waitlist's topic vocabulary
    # (`specialties/0`) so directory filters and waitlist matching share one
    # list; `languages` are ISO 639-1 codes from `languages/0`.
    field(:specialties, {:array, :string}, default: [])
    field(:languages, {:array, :string}, default: [])
    field(:consults_in_person, :boolean, default: true)
    field(:consults_online, :boolean, default: false)
    # Returning clients' free bookings are confirmed without a request (Phase 4).
    field(:instant_booking_returning, :boolean, default: false)
    # The cancellation rule for sessions paid online (D-12): one of
    # `CancellationPolicy.keys/0`. Applies to bookings made from now on — each
    # booking keeps the hours it was made under.
    field(:cancellation_policy, :string, default: "standard")

    # Contact / location
    field(:city, :string)
    field(:region, :string)
    field(:office_address, :string)
    field(:phone, :string)
    field(:contact_email, :string)
    field(:website_url, :string)
    field(:timezone, :string)

    # Scheduling
    field(:appointment_slot_minutes, :integer, default: 60)

    # Payments (Stripe Connect — minimal slice). The fee is stored in cents but
    # entered/displayed in euros via the virtual `consultation_fee_eur` field,
    # which the changeset converts both directions (see `put_consultation_fee_cents/1`).
    field(:consultation_fee_cents, :integer)
    field(:consultation_fee_eur, :decimal, virtual: true)
    field(:stripe_connect_account_id, :string)
    field(:stripe_charges_enabled, :boolean, default: false)
    # When the "Set up your practice" card on Today was hidden (5-E); set by
    # `Professionals.hide_setup_checklist/1`, never through the profile form.
    field(:setup_hidden_at, :utc_datetime)

    # Follow-up reminders (D-7), set on the Availability page. nil = off.
    field(:note_reminder_hours, :integer)
    field(:logging_nudge_days, :integer)
    field(:quiet_digest_enabled, :boolean, default: false)
    # When the monthly quiet-clients email last went out; set only by
    # `Professionals.claim_quiet_digest/2`, never through the form.
    field(:quiet_digest_sent_at, :utc_datetime)

    belongs_to(:user, Mehungry.Accounts.User)

    has_many(:articles, Mehungry.Professionals.Article)

    timestamps()
  end

  # Handles that must never be claimed, because `/@<handle>` is served by a
  # lowest-priority single-segment catch-all: a handle equal to a real
  # top-level route name (or a locale code) would be confusing even though the
  # router still resolves the real route first. Keep in sync with the
  # single-segment routes in `MehungryWeb.Router`.
  @reserved_handles ~w(
    admin api auth professional nutritionist nutritionists foods browse home
    profile welcome search basket calendar upgrade trial messages
    notifications privacy_policy terms legal cookies conditions health sitemap
    meal-plans meal_plans blueprints dashboard oban metrics beam_scope dev
    webhooks test-accounts en el
  )

  @handle_format ~r/^[a-z0-9_]{3,30}$/

  # Languages a practice can list, ISO 639-1, in display order (Greek market
  # first). Labels live in the web layer.
  @languages ~w(el en de fr it es ru bg ro sq uk ar tr nl pl pt)

  @doc """
  What a nutritionist can say they help with: the waitlist's topic vocabulary
  (`Mehungry.NutritionistWaitlist.Entry.topics/0`) minus the catch-all "other",
  so a waitlist request and a profile speak the same words.
  """
  def specialties, do: Mehungry.NutritionistWaitlist.Entry.topics() -- ["other"]

  @doc "The selectable consultation languages (ISO 639-1 codes)."
  def languages, do: @languages

  @editable_fields [
    :user_id,
    :specialization,
    :bio,
    :display_name,
    :handle,
    :photo_url,
    :logo_url,
    :is_public,
    :registration_body,
    :registration_number,
    :education,
    :scientific_contributions,
    :professional_achievements,
    :degree,
    :licence_number,
    :specialties,
    :languages,
    :consults_in_person,
    :consults_online,
    :instant_booking_returning,
    :cancellation_policy,
    :city,
    :region,
    :office_address,
    :phone,
    :contact_email,
    :website_url,
    :timezone,
    :appointment_slot_minutes,
    :note_reminder_hours,
    :logging_nudge_days,
    :quiet_digest_enabled
  ]

  @note_reminder_hours [2, 6, 24, 48]
  @logging_nudge_days [3, 5, 7, 14]

  @doc "The choices for the visit-note reminder, in hours after a session (D-7)."
  def note_reminder_hours, do: @note_reminder_hours

  @doc "The choices for the client logging nudge, in days without logging (D-7)."
  def logging_nudge_days, do: @logging_nudge_days

  @doc """
  Changeset for the nutritionist editing their own profile. Handles all
  public-facing fields, generates a URL slug, and gates `is_public` on
  profile completeness (a public profile must have a display name, city and
  short bio so it renders well and ranks locally).
  """
  def changeset(profile, attrs) do
    profile
    |> seed_consultation_fee_eur()
    |> cast(attrs, [:consultation_fee_eur | @editable_fields])
    |> validate_required([:user_id, :specialization])
    |> validate_length(:specialization, max: 100)
    |> validate_length(:registration_body, max: 80)
    |> validate_length(:registration_number, max: 40)
    |> validate_length(:degree, max: 200)
    |> validate_length(:licence_number, max: 40)
    |> clean_list(:specialties)
    |> clean_list(:languages)
    |> validate_subset(:specialties, specialties())
    |> validate_subset(:languages, @languages)
    |> validate_inclusion(
      :cancellation_policy,
      Mehungry.Professionals.CancellationPolicy.keys()
    )
    |> validate_inclusion(:note_reminder_hours, @note_reminder_hours)
    |> validate_inclusion(:logging_nudge_days, @logging_nudge_days)
    |> normalize_city()
    |> validate_number(:appointment_slot_minutes, greater_than: 0, less_than_or_equal_to: 480)
    |> validate_number(:consultation_fee_eur, greater_than_or_equal_to: 0)
    |> validate_format(:contact_email, ~r/^[^\s]+@[^\s]+$/, message: "must be a valid email")
    |> validate_timezone()
    |> validate_logo_url()
    |> put_consultation_fee_cents()
    |> maybe_put_slug()
    |> normalize_handle()
    |> validate_handle()
    |> validate_public_completeness()
    |> unique_constraint(:user_id)
    |> unique_constraint(:slug)
    |> unique_constraint(:handle)
    |> foreign_key_constraint(:user_id)
  end

  # The timezone is an IANA name (e.g. "Europe/London") picked in the profile
  # editor. A blank pick clears it (nil → `Mehungry.Time` falls back to UTC);
  # anything the tz database does not know is rejected, so a bad value can never
  # reach the slot engine or the calendar invites.
  defp validate_timezone(changeset) do
    case fetch_change(changeset, :timezone) do
      {:ok, tz} when is_binary(tz) ->
        case String.trim(tz) do
          "" ->
            put_change(changeset, :timezone, nil)

          trimmed ->
            if Mehungry.Time.valid_zone?(trimmed),
              do: put_change(changeset, :timezone, trimmed),
              else: add_error(changeset, :timezone, "is not a known timezone")
        end

      _ ->
        changeset
    end
  end

  # The logo must be an object we stored under `practice_logos/`. A strict
  # prefix match on our own public base URL — `Storage.owned_url?/1` is a
  # substring check and would accept another host. Runs only when the field
  # changes to a value, so clearing it and saving other fields stay valid.
  defp validate_logo_url(changeset) do
    validate_change(changeset, :logo_url, fn :logo_url, url ->
      if String.starts_with?(url, Mehungry.Storage.public_url("practice_logos/")),
        do: [],
        else: [logo_url: "must be an uploaded image"]
    end)
  end

  # Checkbox groups submit a hidden "" so an all-unchecked group still clears
  # the list; drop blanks and duplicates, keep the vocabulary's order.
  defp clean_list(changeset, field) do
    case fetch_change(changeset, field) do
      {:ok, values} when is_list(values) ->
        put_change(changeset, field, values |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq())

      _ ->
        changeset
    end
  end

  # "  athens ", "ATHENS" and "Athens" are one city: trim, collapse spaces and
  # title-case each word on save, so the directory's city filter lists it once.
  # The migration that added this applied the same rule to existing rows.
  defp normalize_city(changeset) do
    case fetch_change(changeset, :city) do
      {:ok, city} when is_binary(city) -> put_change(changeset, :city, normalize_city_name(city))
      _ -> changeset
    end
  end

  @doc "Trim, collapse whitespace and title-case a city name; blank → nil."
  def normalize_city_name(city) when is_binary(city) do
    city
    |> String.split(~r/\s+/u, trim: true)
    |> Enum.map_join(" ", &capitalize_word/1)
    |> case do
      "" -> nil
      name -> name
    end
  end

  def normalize_city_name(nil), do: nil

  # Capitalise each hyphen-separated part ("aghios-nikolaos" → "Aghios-Nikolaos").
  defp capitalize_word(word),
    do: word |> String.split("-") |> Enum.map_join("-", &String.capitalize/1)

  # Normalize the vanity handle before validating: trim + downcase, and treat a
  # blank handle as "cleared" (nil) so a user can remove their short link.
  defp normalize_handle(changeset) do
    case fetch_change(changeset, :handle) do
      {:ok, handle} when is_binary(handle) ->
        case handle |> String.trim() |> String.downcase() do
          "" -> put_change(changeset, :handle, nil)
          normalized -> put_change(changeset, :handle, normalized)
        end

      _ ->
        changeset
    end
  end

  defp validate_handle(changeset) do
    case get_field(changeset, :handle) do
      nil ->
        changeset

      _handle ->
        changeset
        |> validate_format(:handle, @handle_format,
          message: "may only use 3–30 lowercase letters, numbers or underscores"
        )
        |> validate_exclusion(:handle, @reserved_handles, message: "is reserved")
    end
  end

  # The form displays/edits the fee in euros, so seed the virtual field from the
  # stored cents before casting — otherwise the input renders blank for a profile
  # that already has a fee. (No-op once the changeset is in flight.)
  defp seed_consultation_fee_eur(%__MODULE__{consultation_fee_cents: cents} = profile) do
    %{profile | consultation_fee_eur: cents_to_eur(cents)}
  end

  # Mirror the euro input back into the stored `consultation_fee_cents` whenever
  # the euro field actually changed (including being cleared → nil).
  defp put_consultation_fee_cents(changeset) do
    case fetch_change(changeset, :consultation_fee_eur) do
      {:ok, eur} -> put_change(changeset, :consultation_fee_cents, eur_to_cents(eur))
      :error -> changeset
    end
  end

  defp cents_to_eur(nil), do: nil
  defp cents_to_eur(cents) when is_integer(cents), do: Decimal.div(Decimal.new(cents), 100)

  defp eur_to_cents(nil), do: nil

  defp eur_to_cents(%Decimal{} = eur),
    do: eur |> Decimal.mult(100) |> Decimal.round(0) |> Decimal.to_integer()

  @doc """
  Internal changeset for Stripe Connect state — kept separate from the
  user-editable `changeset/2` so webhooks/onboarding never touch profile copy.
  """
  def stripe_changeset(profile, attrs) do
    profile
    |> cast(attrs, [:stripe_connect_account_id, :stripe_charges_enabled])
  end

  @doc """
  Whether this nutritionist can be paid onto — Stripe Connect onboarding is
  complete (an account id exists and Stripe reports `charges_enabled`). The
  *amount* to charge comes from the booked `ProfessionalService`, not the
  profile, so there is no fee check here (that moved to per-service pricing).
  """
  def payable?(%__MODULE__{stripe_connect_account_id: id, stripe_charges_enabled: true})
      when is_binary(id) and id != "",
      do: true

  def payable?(_), do: false

  # Generate a slug from display_name (falling back to specialization) the
  # first time one is needed; keep an existing slug stable across edits.
  defp maybe_put_slug(changeset) do
    existing = get_field(changeset, :slug)
    source = get_field(changeset, :display_name) || get_field(changeset, :specialization)

    cond do
      usable_slug?(existing) -> changeset
      is_nil(source) -> changeset
      true -> put_change(changeset, :slug, slugify(source, "nutritionist"))
    end
  end

  @doc """
  Whether a stored slug can stay: it must contain a letter. Slugs made before
  Greek names were transliterated came out empty (`""`, or `"-1"` once
  disambiguated) — those are regenerated on the next save.
  """
  def usable_slug?(slug) when is_binary(slug), do: slug =~ ~r/[a-z]/
  def usable_slug?(_), do: false

  @doc """
  Slugify a string into a URL-safe slug (lowercase, hyphenated, ascii).
  Greek is transliterated first ("Ελένη Παπαδάκη" → "eleni-papadaki"), so a
  Greek name gets a readable URL instead of an empty one. Returns `fallback`
  when nothing usable is left. Public so the context can build
  collision-avoiding variants.
  """
  def slugify(string, fallback \\ "")
  def slugify(nil, _fallback), do: nil

  def slugify(string, fallback) do
    slug =
      string
      |> String.downcase()
      |> :unicode.characters_to_nfd_binary()
      # Strip accents (tonos, dialytika) before transliterating.
      |> String.replace(~r/\p{Mn}/u, "")
      |> Mehungry.Greeklish.transliterate()
      |> String.replace(~r/[^a-z0-9\s-]/u, "")
      |> String.trim()
      |> String.replace(~r/[\s-]+/, "-")
      |> String.trim("-")

    if slug == "", do: fallback, else: slug
  end

  defp validate_public_completeness(changeset) do
    if get_field(changeset, :is_public) do
      changeset
      |> validate_required([:display_name, :city, :bio],
        message: "is required to make your profile public"
      )
    else
      changeset
    end
  end
end
