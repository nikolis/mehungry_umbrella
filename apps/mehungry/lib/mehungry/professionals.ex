defmodule Mehungry.Professionals do
  import Ecto.Query
  require Logger
  alias Mehungry.Repo
  alias Mehungry.Accounts
  alias Mehungry.Accounts.User

  alias Mehungry.Professionals.{
    ProfessionalProfile,
    ProfessionalAvailability,
    BlockedDate,
    ProfessionalService,
    TutorInvitation,
    ClientJoinInvitation,
    TutorClientAssignment,
    Appointment,
    MealPlanRating,
    Article,
    ArticleParagraph,
    ArticleReference,
    ProfessionalClient,
    ClientIntake,
    ClientCondition,
    ConsultationNote,
    AssignmentMessage,
    AppointmentPayment,
    GoogleAccount,
    CalendarBusy,
    Anthropometrics,
    ClinicalConsent,
    ClientPackages,
    CancellationPolicy
  }

  alias Mehungry.Professionals.DietaryHistory
  alias Mehungry.Professionals.AccessLog
  alias Mehungry.Professionals.ClientAttachments
  alias Mehungry.Professionals.ClientLabs
  alias Mehungry.Health.Condition
  alias Mehungry.Billing.StripeHandler
  alias Mehungry.ObanWorkers.AppointmentCalendarSyncWorker
  alias Mehungry.ObanWorkers.AppointmentMailerWorker
  alias Mehungry.ObanWorkers.ClientConnectionMailerWorker
  alias Mehungry.Progress

  # ── Professional Profile ───────────────────────────────────────────────────────

  def get_professional_profile(user_id) do
    Repo.get_by(ProfessionalProfile, user_id: user_id)
  end

  @doc """
  Hides the "Set up your practice" card on Today (5-E): it then shows as one
  line. A nutritionist without a profile has nothing to hide it on — the first
  step is creating one.
  """
  def hide_setup_checklist(user_id) do
    case get_professional_profile(user_id) do
      nil ->
        {:error, :no_profile}

      profile ->
        profile
        |> Ecto.Changeset.change(
          setup_hidden_at: DateTime.utc_now() |> DateTime.truncate(:second)
        )
        |> Repo.update()
    end
  end

  def get_professional_profile!(user_id) do
    Repo.get_by!(ProfessionalProfile, user_id: user_id)
  end

  def create_professional_profile(attrs) do
    %ProfessionalProfile{}
    |> ProfessionalProfile.changeset(attrs)
    |> ensure_unique_slug(nil)
    |> Repo.insert()
  end

  def update_professional_profile(%ProfessionalProfile{} = profile, attrs) do
    profile
    |> ProfessionalProfile.changeset(attrs)
    |> ensure_unique_slug(profile.id)
    |> Repo.update()
  end

  def change_professional_profile(%ProfessionalProfile{} = profile, attrs \\ %{}) do
    ProfessionalProfile.changeset(profile, attrs)
  end

  @doc "Update only the Stripe Connect fields (used by onboarding + webhooks)."
  def update_professional_stripe(%ProfessionalProfile{} = profile, attrs) do
    profile
    |> ProfessionalProfile.stripe_changeset(attrs)
    |> Repo.update()
  end

  @doc "Fetch a profile by its Stripe connected-account id, or nil."
  def get_profile_by_stripe_account(account_id) do
    Repo.get_by(ProfessionalProfile, stripe_connect_account_id: account_id)
  end

  @doc "Webhook helper: flip `stripe_charges_enabled` for a connected account."
  def set_stripe_charges_enabled(account_id, enabled) do
    case get_profile_by_stripe_account(account_id) do
      nil -> {:error, :not_found}
      profile -> update_professional_stripe(profile, %{stripe_charges_enabled: enabled})
    end
  end

  @doc """
  Webhook helper (Accounts v2): re-fetch the connected account's live capability
  status and persist whether it can be charged onto. Used by the thin
  `v2.core.account[...]` events, which carry only the account id — so we read the
  authoritative status from Stripe rather than an inline payload.
  """
  def sync_stripe_account_status(account_id) when is_binary(account_id) do
    with profile when not is_nil(profile) <- get_profile_by_stripe_account(account_id),
         {:ok, %{charges_enabled: enabled}} <- payment_client().get_connect_account(account_id) do
      update_professional_stripe(profile, %{stripe_charges_enabled: enabled})
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  # Disambiguate a freshly-generated slug against existing rows (self excluded).
  defp ensure_unique_slug(changeset, self_id) do
    case Ecto.Changeset.get_change(changeset, :slug) do
      nil -> changeset
      base -> Ecto.Changeset.put_change(changeset, :slug, unique_slug(base, self_id, 0))
    end
  end

  defp unique_slug(base, self_id, n) do
    candidate = if n == 0, do: base, else: "#{base}-#{n}"

    query = from(p in ProfessionalProfile, where: p.slug == ^candidate)
    query = if self_id, do: from(p in query, where: p.id != ^self_id), else: query

    if Repo.exists?(query), do: unique_slug(base, self_id, n + 1), else: candidate
  end

  # ── Public discovery ───────────────────────────────────────────────────────────

  # A profile is public while it is published AND its owner's Pro subscription
  # hasn't ended (see `Subscriptions.lapsed_nutritionist?/1`): a lapsed one
  # drops out of the directory, the profile page, /@handle, articles and the
  # sitemap, so no one books a nutritionist who can no longer open the
  # workspace to answer (P1-08). The owner account is never hidden.
  defp listable(query) do
    owner = Mehungry.Subscriptions.owner_email()

    from(p in query,
      as: :profile,
      where: p.is_public == true,
      where:
        not exists(
          from(s in Mehungry.Subscriptions.UserSubscription,
            where: s.user_id == parent_as(:profile).user_id and s.tier != "pro"
          )
        ) or
          exists(
            from(u in User,
              where: u.id == parent_as(:profile).user_id and u.email == ^owner
            )
          )
    )
  end

  # A bio that says nothing — blank, or a whole-bio placeholder like "test",
  # "asdf", "lorem ipsum", "..." — keeps a profile out of the directory and the
  # sitemap (P2-07). The page itself stays reachable by its link.
  @junk_bio_pattern "^[[:space:][:punct:]]*(test(ing)?|asdf+|qwert[yz]?|lorem ipsum.*|x+|a+|\\.+|-+|tbd|todo)?[[:space:][:punct:]]*$"

  # The directory promises "qualified nutritionists and dietitians" (5-I): a
  # profile is listed when its professional title says dietitian / nutritionist
  # (in English or Greek) and it states at least one credential — a degree, a
  # licence number or a register. Nothing is verified; a life coach with no
  # credential isn't listed (their page still works by its link).
  @profession_pattern "(diet|nutri|διαιτ|διατροφ|Διαιτ|Διατροφ)"

  defp directory_ready(query) do
    from(p in query,
      where: not is_nil(p.bio),
      where: fragment("? !~* ?", p.bio, ^@junk_bio_pattern),
      where: fragment("coalesce(?, '') ~* ?", p.specialization, ^@profession_pattern),
      where:
        fragment("coalesce(btrim(?), '') <> ''", p.degree) or
          fragment("coalesce(btrim(?), '') <> ''", p.licence_number) or
          fragment("coalesce(btrim(?), '') <> ''", p.registration_body)
    )
  end

  @doc """
  Why a public profile is not in the directory (5-I): `[]` when it is listed,
  else any of `:not_public`, `:bio`, `:profession`, `:credential`. Mirrors
  `listable_profiles_query/0`'s profile rules (a lapsed subscription aside).
  """
  def directory_gaps(nil), do: [:not_public]

  def directory_gaps(%ProfessionalProfile{} = p) do
    present? = &(is_binary(&1) and String.trim(&1) != "")

    [
      {:not_public, p.is_public != true},
      {:bio, not present?.(p.bio) or Regex.match?(~r/#{@junk_bio_pattern}/i, p.bio || "")},
      {:profession, not Regex.match?(~r/#{@profession_pattern}/iu, p.specialization || "")},
      {:credential, not Enum.any?([p.degree, p.licence_number, p.registration_body], present?)}
    ]
    |> Enum.filter(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
  end

  @doc """
  The profiles the directory lists, as a query — public, not lapsed, with a real
  bio. The sitemap builds on it.
  """
  def listable_profiles_query, do: ProfessionalProfile |> listable() |> directory_ready()

  @doc """
  List published (`is_public`) professional profiles for the public directory.
  Optional filters: `:city` (exact, case-insensitive), `:specialization`
  (substring), `:q` (free-text over display name / specialization / city),
  `:topic` (one of `ProfessionalProfile.specialties/0`), `:language` (ISO
  639-1) and `:mode` (`"online"` / `"in_person"`). String keys work too.
  """
  def list_public_professionals(filters \\ %{}) do
    f = fn key -> filters[key] || filters[Atom.to_string(key)] end

    listable_profiles_query()
    |> filter_by_city(f.(:city))
    |> filter_by_specialization(f.(:specialization))
    |> filter_by_query(f.(:q))
    |> filter_by_topic(f.(:topic))
    |> filter_by_language(f.(:language))
    |> filter_by_mode(f.(:mode))
    |> order_by([p], asc: p.display_name)
    |> Repo.all()
  end

  defp filter_by_city(query, nil), do: query
  defp filter_by_city(query, ""), do: query

  defp filter_by_city(query, city),
    do: where(query, [p], fragment("lower(?)", p.city) == ^String.downcase(city))

  defp filter_by_specialization(query, nil), do: query
  defp filter_by_specialization(query, ""), do: query

  defp filter_by_specialization(query, spec),
    do: where(query, [p], ilike(p.specialization, ^"%#{spec}%"))

  defp filter_by_query(query, nil), do: query
  defp filter_by_query(query, ""), do: query

  defp filter_by_query(query, q) do
    like = "%#{q}%"

    where(
      query,
      [p],
      ilike(p.display_name, ^like) or ilike(p.specialization, ^like) or ilike(p.city, ^like)
    )
  end

  defp filter_by_topic(query, topic) when topic in [nil, ""], do: query
  defp filter_by_topic(query, topic), do: where(query, [p], ^topic in p.specialties)

  defp filter_by_language(query, lang) when lang in [nil, ""], do: query
  defp filter_by_language(query, lang), do: where(query, [p], ^lang in p.languages)

  defp filter_by_mode(query, "online"), do: where(query, [p], p.consults_online == true)
  defp filter_by_mode(query, "in_person"), do: where(query, [p], p.consults_in_person == true)
  defp filter_by_mode(query, _), do: query

  @doc """
  Directory profiles that fit a waitlist request (P2-07): they list at least one
  of the request's topics, and either practise in its city or consult online
  when the person is happy to meet online. Nearest first: same-city profiles,
  then online-only ones; most shared topics first within each.
  """
  def match_waitlist_entry(%{topics: topics} = entry) do
    topics = Enum.reject(topics || [], &(&1 == "other"))
    city = entry.city && String.downcase(String.trim(entry.city))
    online_ok = entry.online_ok == true

    if topics == [] or (is_nil(city) and not online_ok) do
      []
    else
      listable_profiles_query()
      |> where([p], fragment("? && ?", p.specialties, ^topics))
      |> where_place(city, online_ok)
      |> Repo.all()
      |> Enum.sort_by(fn p ->
        same_city = city != nil and p.city != nil and String.downcase(p.city) == city
        shared = Enum.count(p.specialties, &(&1 in topics))
        {if(same_city, do: 0, else: 1), -shared, p.display_name || ""}
      end)
    end
  end

  defp where_place(query, nil, true), do: where(query, [p], p.consults_online == true)

  defp where_place(query, city, false),
    do: where(query, [p], fragment("lower(?)", p.city) == ^city and p.consults_in_person == true)

  defp where_place(query, city, true) do
    where(
      query,
      [p],
      (fragment("lower(?)", p.city) == ^city and p.consults_in_person == true) or
        p.consults_online == true
    )
  end

  @doc "Fetch a published profile by slug (with its user preloaded), or nil."
  def get_public_professional_by_slug(slug) do
    ProfessionalProfile
    |> listable()
    |> where([p], p.slug == ^slug)
    |> preload(:user)
    |> Repo.one()
  end

  @doc """
  Fetch a published profile by its vanity `handle` (case-insensitive), or nil.
  Backs the personal short link `/@handle` → canonical `/nutritionists/:slug`.
  """
  def get_public_professional_by_handle(handle) when is_binary(handle) do
    normalized = handle |> String.trim() |> String.downcase()

    ProfessionalProfile
    |> listable()
    |> where([p], p.handle == ^normalized)
    |> Repo.one()
  end

  def get_public_professional_by_handle(_), do: nil

  @doc "Distinct cities of published professionals, for directory filters."
  def list_professional_cities do
    listable_profiles_query()
    |> where([p], not is_nil(p.city) and p.city != "")
    |> select([p], p.city)
    |> distinct(true)
    |> order_by([p], asc: p.city)
    |> Repo.all()
  end

  # ── Invitations ────────────────────────────────────────────────────────────────

  @doc """
  Send an invitation from a professional to a user identified by email.

  Resolution falls back from an exact email match to the canonical form, so a
  registered user invited via a Gmail-style alias (`johndoe@` vs the stored
  `john.doe@`) still resolves — matching what `onboard_client_by_email/4`
  treats as already-registered, which otherwise dead-ends the invite flow.

  `opts` are those of `invite_client_by_id/4`.
  """
  def invite_client(professional_id, client_email, message \\ nil, opts \\ []) do
    client =
      Accounts.get_user_by_email(client_email) ||
        Accounts.get_user_by_canonical_email(client_email)

    case client do
      nil -> {:error, :client_not_found}
      client -> invite_client_by_id(professional_id, client.id, message, opts)
    end
  end

  @doc """
  Invite a not-yet-registered person to join Mehungry as this professional's client.

  This is the fallback for `invite_client/3` when the typed email matches no
  existing user. It reuses the managed-client machinery: a login-less `User` is
  created and assigned to the professional (via `create_managed_client/2`), then an
  onboarding email with the `/claim/:token` link is sent to `email`. When the
  recipient claims the account they set their own email + password and land already
  connected as this professional's client.

  `claim_url_fun` is injected by the caller (the web layer) as `fn token -> url end`
  so this core function stays URL-free. The real `email` is used only to send the
  invite — the managed account keeps its synthetic placeholder address.

  Returns `{:ok, user}`, `{:error, :already_registered}` (someone now owns that
  email — caller should invite them normally instead), `{:error, :invalid_email}`,
  `{:error, :email_failed}` (account created but the email could not be sent — the
  professional can resend the claim link from their clients roster), or
  `{:error, changeset}`.

  With `questionnaire: true` in `opts` the questionnaire goes with the
  invitation (see `invite_client_by_id/4`): the email says so, and claiming the
  account leads to it.
  """
  def onboard_client_by_email(professional_id, email, message, claim_url_fun, opts \\ [])
      when is_function(claim_url_fun, 1) do
    trimmed = String.trim(to_string(email))
    stamp = questionnaire_stamp(professional_id, opts)

    cond do
      trimmed == "" ->
        {:error, :invalid_email}

      not is_nil(Accounts.get_user_by_email(trimmed)) or
          not is_nil(Accounts.get_user_by_canonical_email(trimmed)) ->
        {:error, :already_registered}

      true ->
        with {:ok, %{user: user, claim_token: token}} <-
               create_managed_client(professional_id, client_name_from_email(trimmed)),
             {:ok, _join} <- record_join_invitation(professional_id, user, trimmed, stamp),
             {:ok, _email} <-
               Accounts.deliver_client_onboarding_invite(
                 trimmed,
                 professional_display_name(professional_id),
                 claim_url_fun.(token),
                 message,
                 Accounts.get_user_language(professional_id),
                 questionnaire?: not is_nil(stamp)
               ) do
          {:ok, user}
        else
          {:error, %Ecto.Changeset{} = changeset} -> {:error, changeset}
          # Managed account was created but the email bounced/failed to send.
          {:error, _reason} -> {:error, :email_failed}
        end
    end
  end

  defp record_join_invitation(professional_id, user, email, stamp) do
    %ClientJoinInvitation{}
    |> ClientJoinInvitation.changeset(%{
      professional_id: professional_id,
      client_id: user.id,
      email: email,
      questionnaire_requested_at: stamp
    })
    |> Repo.insert()
  end

  @doc """
  Invite someone by email, **the same way whether or not they have an account**
  — so the nutritionist can't use the invite box to find out who is on the
  platform (worklist P1-06). An existing account gets a client invitation
  (`invite_client/3`); an unknown address gets an invitation to join
  (`onboard_client_by_email/4`). Either way `{:ok, :sent}`.

  Errors the nutritionist can act on stay distinct: `:invalid_email`,
  `:self_invite`, `:already_invited`, `:already_client` (they only concern people
  already connected to this nutritionist), `:email_failed`.

  `questionnaire: true` in `opts` sends the questionnaire with the invitation,
  for both kinds (see `invite_client_by_id/4`).
  """
  def invite_by_email(professional_id, email, message, claim_url_fun, opts \\ []) do
    trimmed = String.trim(to_string(email))

    case invite_client(professional_id, trimmed, message, opts) do
      {:ok, _invitation} ->
        {:ok, :sent}

      {:error, :client_not_found} ->
        case onboard_client_by_email(professional_id, trimmed, message, claim_url_fun, opts) do
          {:ok, _user} ->
            {:ok, :sent}

          # Registered between the two lookups: invite them normally.
          {:error, :already_registered} ->
            invite_by_email(professional_id, trimmed, message, claim_url_fun, opts)

          {:error, %Ecto.Changeset{}} ->
            {:error, :invalid_email}

          {:error, reason} ->
            {:error, reason}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Invitations to join sent by `professional_id` (people who had no account),
  newest first, each with its managed `client` user. Pending while
  `Accounts.managed_unclaimed?(client)`.
  """
  def list_join_invitations(professional_id) do
    Repo.all(
      from(j in ClientJoinInvitation,
        where: j.professional_id == ^professional_id,
        order_by: [desc: j.inserted_at],
        preload: [:client]
      )
    )
  end

  @doc "How many invitations of either kind from `professional_id` are still waiting."
  def count_pending_invitations(professional_id) do
    sent =
      Repo.one(
        from(i in TutorInvitation,
          where: i.professional_id == ^professional_id and i.status == "pending",
          select: count(i.id)
        )
      )

    joining =
      professional_id
      |> list_join_invitations()
      |> Enum.count(&Accounts.managed_unclaimed?(&1.client))

    sent + joining
  end

  # Human-ish display name for a managed client created from only an email — the
  # local part, so the professional recognises the row in their clients roster.
  defp client_name_from_email(email) do
    email |> String.split("@") |> List.first() |> to_string()
  end

  @doc "The professional's IANA timezone (profile setting), or nil when unset."
  def professional_timezone(professional_id) do
    case get_professional_profile(professional_id) do
      %ProfessionalProfile{timezone: tz} when is_binary(tz) and tz != "" -> tz
      _ -> nil
    end
  end

  @doc """
  The name a professional signs emails and notifications with: their public
  display name, falling back to their account name.
  """
  def professional_display_name(professional_id) do
    professional_id
    |> Accounts.get_user!()
    |> Repo.preload([:professional_profile, :user_profile])
    |> professional_name() || "Your nutritionist"
  end

  @doc """
  The name a client sees for a professional `User` (8-A): the professional
  profile's display name, else the account's display name, else the account
  name. `nil` when none is set — **never the email**, which is a login, not a
  name. Associations that aren't loaded are skipped, so preload
  `[:professional_profile, :user_profile]` to get the full chain.
  """
  def professional_name(%User{} = user) do
    [
      loaded(user.professional_profile, :display_name),
      loaded(user.user_profile, :display_name),
      user.name
    ]
    |> Enum.find(&(is_binary(&1) and String.trim(&1) != ""))
  end

  def professional_name(_), do: nil

  defp loaded(%{} = struct, field) when not is_struct(struct, Ecto.Association.NotLoaded),
    do: Map.get(struct, field)

  defp loaded(_, _), do: nil

  @doc """
  Send an invitation from a professional directly to a registered user by id.

  This is the primary path behind the search-and-pick invite UI, so a
  professional can reach users they couldn't name by email — e.g. Facebook/Google
  logins whose only email is a synthetic `*@facebook.user` placeholder. The
  email-based `invite_client/3` resolves the address and delegates here.

  `questionnaire: true` in `opts` sends the nutritionist's questionnaire with
  the invitation (D-6): the invitation is stamped (`questionnaire_requested_at`),
  the notification and email say so, and accepting leads the client to it
  (`questionnaire_after_connect?/2`). Ignored when the nutritionist asks their
  clients no questions. An invitation that is already pending is left as it is.
  """
  def invite_client_by_id(professional_id, client_id, message \\ nil, opts \\ [])
      when is_integer(client_id) do
    stamp = questionnaire_stamp(professional_id, opts)

    with {:ok, invitation} <- insert_invitation(professional_id, client_id, message, stamp) do
      notify_invited(invitation)
      {:ok, invitation}
    end
  end

  # An invitation nobody hears about is never accepted: put it in the client's
  # notification inbox (and phone) and email them a link to answer it.
  defp notify_invited(%TutorInvitation{} = invitation) do
    Mehungry.Notifications.emit(invitation.client_id, "invitation",
      actor_id: invitation.professional_id,
      subject_type: "tutor_invitation",
      subject_id: invitation.id,
      data:
        %{
          "invitation_id" => invitation.id,
          "professional_name" => professional_display_name(invitation.professional_id)
        }
        |> put_questionnaire_flag(invitation.questionnaire_requested_at)
    )

    ClientConnectionMailerWorker.enqueue_invitation(invitation)
    :ok
  end

  defp put_questionnaire_flag(data, nil), do: data
  defp put_questionnaire_flag(data, _stamp), do: Map.put(data, "questionnaire", true)

  # When the questionnaire goes with an invitation: now, or nil when it was not
  # asked for or the nutritionist asks their clients nothing.
  defp questionnaire_stamp(professional_id, opts) do
    if opts[:questionnaire] && Mehungry.Onboarding.list_client_questions(professional_id) != [] do
      DateTime.utc_now() |> DateTime.truncate(:second)
    end
  end

  defp insert_invitation(professional_id, client_id, message, stamp) do
    cond do
      client_id == professional_id ->
        {:error, :self_invite}

      is_nil(Repo.get(User, client_id)) ->
        {:error, :client_not_found}

      true ->
        existing =
          Repo.get_by(TutorInvitation, professional_id: professional_id, client_id: client_id)

        cond do
          not is_nil(existing) and existing.status == "pending" ->
            {:error, :already_invited}

          already_client?(professional_id, client_id) ->
            {:error, :already_client}

          not is_nil(existing) ->
            existing
            # The stamp is written even when nil: a plain re-invite clears an old one.
            |> TutorInvitation.changeset(%{
              status: "pending",
              message: message,
              questionnaire_requested_at: stamp
            })
            |> Repo.update()

          true ->
            %TutorInvitation{}
            |> TutorInvitation.changeset(%{
              professional_id: professional_id,
              client_id: client_id,
              message: message,
              questionnaire_requested_at: stamp
            })
            |> Repo.insert()
        end
    end
  end

  defp already_client?(professional_id, client_id) do
    Repo.exists?(
      from(a in TutorClientAssignment,
        where: a.professional_id == ^professional_id and a.client_id == ^client_id
      )
    )
  end

  @doc """
  Searches the people a professional can invite **among those who booked an
  appointment with them**, matching on display name or profile alias. This is
  the way to reach someone the email box can't (an OAuth login without a usable
  email) — after they booked through the public profile.

  Deliberately limited to bookers, and with no email lookup: searching every
  user on the platform let any subscriber list the user base and find out who
  has an account (worklist P1-06). Excludes the professional themselves and
  managed, unclaimed placeholder accounts (login-less stand-ins that can't
  accept).
  Each result is a `%{user: user, status: :invitable | :invited | :client}` map
  so the UI can label people already invited or already a client. Requires at
  least 2 chars; returns `[]` otherwise.

  Options: `:limit` (default 10).
  """
  def search_invitable_users(professional_id, query, opts \\ []) when is_binary(query) do
    trimmed = String.trim(query)

    if String.length(trimmed) < 2 do
      []
    else
      limit = Keyword.get(opts, :limit, 10)
      like = "%#{escape_like(trimmed)}%"

      users =
        Repo.all(
          from(u in User,
            as: :user,
            left_join: p in assoc(u, :user_profile),
            where: u.id != ^professional_id,
            where: is_nil(u.managed_by_professional_id),
            where:
              exists(
                from(a in Appointment,
                  where:
                    a.professional_id == ^professional_id and a.client_id == parent_as(:user).id
                )
              ),
            where: ilike(u.name, ^like) or ilike(p.alias, ^like),
            order_by: [asc: u.name],
            limit: ^limit,
            preload: [user_profile: p]
          )
        )

      annotate_invite_status(professional_id, users)
    end
  end

  defp annotate_invite_status(_professional_id, []), do: []

  defp annotate_invite_status(professional_id, users) do
    ids = Enum.map(users, & &1.id)

    invited =
      MapSet.new(
        Repo.all(
          from(i in TutorInvitation,
            where:
              i.professional_id == ^professional_id and i.client_id in ^ids and
                i.status == "pending",
            select: i.client_id
          )
        )
      )

    clients =
      MapSet.new(
        Repo.all(
          from(a in TutorClientAssignment,
            where: a.professional_id == ^professional_id and a.client_id in ^ids,
            select: a.client_id
          )
        )
      )

    Enum.map(users, fn u ->
      status =
        cond do
          MapSet.member?(clients, u.id) -> :client
          MapSet.member?(invited, u.id) -> :invited
          true -> :invitable
        end

      %{user: u, status: status}
    end)
  end

  defp escape_like(value), do: String.replace(value, ~r/([\\%_])/, "\\\\\\1")

  def get_invitation(id), do: Repo.get(TutorInvitation, id)

  def accept_invitation(invitation_id, client_id) do
    with %TutorInvitation{} = inv <- Repo.get(TutorInvitation, invitation_id),
         true <- inv.client_id == client_id,
         true <- inv.status == "pending" do
      # Transactional so the assignment, the invitation state, and the client's
      # nutritionist-aligned progress period can never get out of sync. Note a
      # nutritionist *switch* lands here too (the old assignment is replaced
      # directly, without remove_client/unassign) — the Progress hook closes
      # whatever period was active, so the switch is covered by this one call.
      result =
        Repo.transaction(fn ->
          with {:ok, inv} <-
                 inv |> TutorInvitation.changeset(%{status: "accepted"}) |> Repo.update(),
               # Remove any existing assignment for this client (one nutritionist max)
               {_, previous} <-
                 Repo.delete_all(
                   from(a in TutorClientAssignment,
                     where: a.client_id == ^client_id,
                     select: a.professional_id
                   )
                 ),
               {:ok, assignment} <-
                 %TutorClientAssignment{}
                 |> TutorClientAssignment.changeset(%{
                   professional_id: inv.professional_id,
                   client_id: client_id
                 })
                 |> Repo.insert(),
               {:ok, _period} <-
                 Progress.on_nutritionist_assigned(client_id, inv.professional_id) do
            {assignment, previous}
          else
            {:error, cs} -> Repo.rollback(cs)
          end
        end)

      case result do
        {:ok, {assignment, previous}} ->
          # A previous nutritionist's open client file drops the shared photos
          # now, not on its next reload (D-4) — after the commit, so it reads
          # the new state.
          Progress.broadcast_photo_shares(previous -- [inv.professional_id], client_id)
          {:ok, assignment}

        error ->
          error
      end
    else
      nil -> {:error, :not_found}
      false -> {:error, :unauthorized}
      {:error, cs} -> {:error, cs}
    end
  end

  def decline_invitation(invitation_id, client_id) do
    with %TutorInvitation{} = inv <- Repo.get(TutorInvitation, invitation_id),
         true <- inv.client_id == client_id,
         true <- inv.status == "pending" do
      inv |> TutorInvitation.changeset(%{status: "declined"}) |> Repo.update()
    else
      nil -> {:error, :not_found}
      false -> {:error, :unauthorized}
    end
  end

  def revoke_invitation(invitation_id, professional_id) do
    with %TutorInvitation{} = inv <- Repo.get(TutorInvitation, invitation_id),
         true <- inv.professional_id == professional_id,
         true <- inv.status == "pending" do
      Repo.delete(inv)
    else
      nil -> {:error, :not_found}
      false -> {:error, :unauthorized}
    end
  end

  def list_pending_invitations_for_client(client_id) do
    Repo.all(
      from(i in TutorInvitation,
        where: i.client_id == ^client_id and i.status == "pending",
        preload: [professional: [:user_profile, :professional_profile]]
      )
    )
  end

  def list_sent_invitations(professional_id) do
    Repo.all(
      from(i in TutorInvitation,
        where: i.professional_id == ^professional_id,
        order_by: [desc: i.inserted_at],
        preload: [client: :user_profile]
      )
    )
  end

  @doc """
  The user ids `professional_id` has a pending invitation out to, as a `MapSet`
  — what `list_sent_invitations/1` filtered to pending would give, in one
  column and without the profiles.
  """
  def pending_invited_client_ids(professional_id) do
    from(i in TutorInvitation,
      where: i.professional_id == ^professional_id and i.status == "pending",
      select: i.client_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  def count_pending_invitations_for_client(client_id) do
    Repo.one(
      from(i in TutorInvitation,
        where: i.client_id == ^client_id and i.status == "pending",
        select: count(i.id)
      )
    )
  end

  # ── Client Assignments ─────────────────────────────────────────────────────────

  def list_clients(professional_id) do
    Repo.all(
      from(a in TutorClientAssignment,
        where: a.professional_id == ^professional_id,
        order_by: [asc: a.inserted_at],
        preload: [client: :user_profile]
      )
    )
  end

  @doc "The user id of `professional_id`'s first client (as `list_clients/1` orders them), or nil."
  def first_client_id(professional_id) do
    from(a in TutorClientAssignment,
      where: a.professional_id == ^professional_id,
      order_by: [asc: a.inserted_at],
      limit: 1,
      select: a.client_id
    )
    |> Repo.one()
  end

  @doc "The user ids of `professional_id`'s current clients, as a `MapSet`."
  def client_ids(professional_id) do
    from(a in TutorClientAssignment,
      where: a.professional_id == ^professional_id,
      select: a.client_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  def count_clients(professional_id) do
    Repo.one(
      from(a in TutorClientAssignment,
        where: a.professional_id == ^professional_id,
        select: count(a.id)
      )
    )
  end

  def get_assignment_for_client(client_id) do
    Repo.get_by(TutorClientAssignment, client_id: client_id)
    |> Repo.preload(professional: [:professional_profile, :user_profile])
  end

  def get_assignment(professional_id, client_id) do
    Repo.get_by(TutorClientAssignment,
      professional_id: professional_id,
      client_id: client_id
    )
  end

  def remove_client(professional_id, client_id) do
    case get_assignment(professional_id, client_id) do
      nil ->
        {:error, :not_found}

      assignment ->
        with {:ok, deleted} <- Repo.delete(assignment) do
          # Close the client's nutritionist-aligned progress period and resume
          # self-tracking (no-op when they never had one).
          Progress.on_nutritionist_unassigned(client_id)
          archive_client_records(professional_id, client_id)
          revoke_claim_links(client_id)
          {:ok, deleted}
        end
    end
  end

  # A removed client's unclaimed account must not be taken over later through a
  # link the nutritionist sent while it was theirs.
  defp revoke_claim_links(client_id) do
    case Repo.get(User, client_id) do
      %User{} = user ->
        if Accounts.managed_unclaimed?(user), do: Accounts.revoke_claim_tokens(user)

      nil ->
        :ok
    end
  end

  @doc """
  Client-initiated unlink: a client ends their own link to their nutritionist
  (a client has at most one assignment). Returns `{:error, :not_found}` when the
  client has no nutritionist.
  """
  def unassign_nutritionist(client_id) do
    case Repo.get_by(TutorClientAssignment, client_id: client_id) do
      nil ->
        {:error, :not_found}

      assignment ->
        with {:ok, deleted} <- Repo.delete(assignment) do
          # Close the aligned progress period, reopen self-tracking (see
          # Progress.on_nutritionist_unassigned/1; no-op without one).
          Progress.on_nutritionist_unassigned(client_id)
          archive_client_records(assignment.professional_id, client_id)
          {:ok, deleted}
        end
    end
  end

  # ── Past clients (worklist P2-04) ───────────────────────────────────────────
  #
  # A disconnect (either side) keeps the nutritionist's file on the client,
  # read-only: it is "past" for as long as the two have no assignment. Messaging,
  # planning and the client calendar already require the assignment, so they
  # stop by themselves. The client can download a copy of the file and ask for
  # it to be deleted; the nutritionist decides (health records may have to be
  # kept for a legal period) and deletes it from Past clients.

  defp archive_client_records(professional_id, client_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    from(c in ProfessionalClient,
      where: c.professional_id == ^professional_id and c.user_id == ^client_id
    )
    |> Repo.update_all(set: [archived_at: now, updated_at: NaiveDateTime.utc_now(:second)])
  end

  defp current_client_ids(professional_id) do
    from(a in TutorClientAssignment,
      where: a.professional_id == ^professional_id,
      select: a.client_id
    )
  end

  @doc """
  The nutritionist's files on people who are no longer their clients, most
  recently disconnected first. Each has `:last_visit` (latest visit date or nil).
  """
  def list_past_clients(professional_id) do
    last_visits =
      from(n in ConsultationNote,
        group_by: n.professional_client_id,
        select: %{id: n.professional_client_id, last: max(n.visit_date)}
      )

    from(c in ProfessionalClient,
      left_join: lv in subquery(last_visits),
      on: lv.id == c.id,
      where: c.professional_id == ^professional_id,
      where: c.user_id not in subquery(current_client_ids(professional_id)),
      order_by: [desc_nulls_last: c.archived_at, asc: c.full_name],
      select: %{c | last_visit: lv.last}
    )
    |> Repo.all()
  end

  @doc """
  Sets (or clears, with nil) the client's dietary phase, which AI drafts for the
  client enforce (`Professionals.DietaryPhase`, worklist P2-05).
  """
  def set_dietary_phase(%ProfessionalClient{} = record, phase) do
    if is_nil(phase) or Mehungry.Professionals.DietaryPhase.valid?(phase) do
      record
      |> Ecto.Changeset.change(dietary_phase: phase)
      |> prefill_nutrient_limits(phase)
      |> update_file_logged("diet_settings_changed")
    else
      {:error, :unknown_phase}
    end
  end

  # Choosing the renal phase with no limits set pre-fills the guideline values
  # (KDOQI 2020; 0.6–0.8 g/kg protein with diabetes) for the nutritionist to
  # adjust (8-G). Limits already entered are kept.
  defp prefill_nutrient_limits(changeset, phase) do
    record = changeset.data

    if Mehungry.Professionals.NutrientLimits.active?(record.nutrient_limits) do
      changeset
    else
      diabetes? =
        record.id
        |> list_client_conditions()
        |> Enum.any?(&(&1.name =~ ~r/diabet/i and not (&1.name =~ ~r/gestational|insipidus/i)))

      case Mehungry.Professionals.NutrientLimits.suggested(phase, diabetes?) do
        empty when empty == %{} ->
          changeset

        suggested ->
          Ecto.Changeset.put_change(
            changeset,
            :nutrient_limits,
            Mehungry.Professionals.NutrientLimits.normalize(suggested)
          )
      end
    end
  end

  @doc """
  Sets a client's daily nutrient limits (8-G): protein g/kg range, sodium,
  potassium, phosphorus (mg), normalized by `NutrientLimits.normalize/1`; blanks
  clear a limit.
  """
  def set_nutrient_limits(%ProfessionalClient{} = record, params) do
    record
    |> Ecto.Changeset.change(
      nutrient_limits: Mehungry.Professionals.NutrientLimits.normalize(params)
    )
    |> update_file_logged("diet_settings_changed")
  end

  @doc """
  Sets the vitamins/minerals the nutritionist watches for this client on the
  Plan (`MicronutrientReference` keys, unknown ones dropped); `nil`
  goes back to the default for the client's profile.
  """
  def set_focus_micronutrients(%ProfessionalClient{} = record, keys) do
    record
    |> Ecto.Changeset.change(
      focus_micronutrients: Mehungry.Food.MicronutrientReference.normalize_focus(keys)
    )
    |> update_file_logged("diet_settings_changed")
  end

  @doc """
  Sets a client's daily exchanges per group (worklist Phase 4), normalized by
  `Mehungry.Food.Exchanges.normalize_plan/1`. An empty plan clears it.
  """
  def set_exchange_plan(%ProfessionalClient{} = record, params) do
    # With a per-meal split (5-G), the daily counts follow it.
    {plan, meals} = Mehungry.Food.Exchanges.normalize_split(params)

    record
    |> Ecto.Changeset.change(exchange_plan: plan, exchange_meals: meals)
    |> update_file_logged("diet_settings_changed")
  end

  @doc """
  Records the allergies the nutritionist keeps on a client file (5-B):
  `allergens` / `intolerances` (`Food.Allergens` codes) and `allergy_notes`
  (free text). AI drafts always follow them.
  """
  def set_client_allergies(%ProfessionalClient{} = record, params) do
    params =
      params
      |> Map.new(fn {k, v} -> {to_string(k), v} end)
      |> Map.update("allergens", [], &codes_param/1)
      |> Map.update("intolerances", [], &codes_param/1)

    record
    |> ProfessionalClient.allergies_changeset(params)
    |> update_file_logged("allergies_changed")
  end

  defp codes_param(list) when is_list(list), do: Enum.reject(list, &(&1 in [nil, ""]))
  defp codes_param(_), do: []

  @doc """
  The allergies a nutritionist's drafts for `client_id` enforce
  (`ClientAllergies.for_file/3` over the file, its current intake and — with
  health-data consent — the client's own answers), with the suggestions to
  confirm (6-A).
  """
  def client_allergies(professional_id, client_id) do
    record = get_client_record_by_user(professional_id, client_id)
    intake = record && get_current_intake(record.id)

    record
    |> Mehungry.Professionals.ClientAllergies.for_file(
      intake,
      client_reported_allergies(client_id, record)
    )
    # Foods the nutritionist marked "avoid — hard" are enforced the same way (8-G).
    |> Mehungry.Professionals.ClientAllergies.with_avoid_foods(
      Mehungry.Professionals.ClientFoodNotes.avoid_foods(record && record.id)
    )
  end

  @doc """
  The allergy marks the client's nutritionist sees on the client's meals between
  `from` and `to` (7-B), for the client's own calendar (8-D):
  `%{meal_id => %{"recipe:12" | "ingredient:7" | "food:3" => %{codes, low_lactose}}}`.
  Empty without a connected nutritionist or anything recorded.
  """
  def client_meal_marks(client_id, %Date{} = from, %Date{} = to, locale \\ nil) do
    case get_assignment_for_client(client_id) do
      %{professional_id: professional_id} ->
        professional_id
        |> client_allergies(client_id)
        |> Mehungry.Professionals.CalendarAllergens.marks_for(client_id, from, to, locale: locale)
        |> Enum.group_by(& &1.meal_id)
        |> Map.new(fn {meal_id, marks} ->
          {meal_id,
           Map.new(marks, fn %{ref: {kind, id}} = m ->
             {"#{kind}:#{id}", %{codes: m.codes, low_lactose: m.low_lactose}}
           end)}
        end)

      _ ->
        %{}
    end
  end

  @doc """
  What the client reported themselves, for `ClientAllergies.for_file/3`: their
  food-preference allergens and intolerance note, and (8-C) their answers to
  the nutritionist's allergy / intolerance questions. nil without health-data
  consent.
  """
  def client_reported_allergies(client_id, record) do
    if clinical_consent_granted?(client_id) do
      answers =
        if record,
          do:
            Mehungry.Onboarding.answer_texts("professional_client", record.id, [
              "allergies",
              "food_intolerances"
            ]),
          else: []

      client_id
      |> Mehungry.Accounts.food_preferences_summary()
      |> Map.put(:answers, answers)
    end
  end

  @doc """
  Confirms an allergy suggestion on the file (6-A): an allergen or intolerance
  is ticked; a food with no allergen code is added to the allergy note.
  `key` is a suggestion's key ("allergen:nuts", "entry:kiwi (severe)").
  """
  def confirm_allergy_suggestion(%ProfessionalClient{} = record, key, text \\ nil) do
    dismissed = List.delete(record.allergy_dismissed || [], key)

    changes =
      case String.split(key, ":", parts: 2) do
        # A suggestion that names a reaction ("Καρύδια (αναφυλαξία 2019)") keeps
        # its words in the note, so the severity is printed and said beside the
        # allergen, not lost to a bare "Nuts" (9-D).
        ["allergen", code] ->
          %{allergens: Enum.uniq((record.allergens || []) ++ [code])}
          |> with_reaction_note(record, text)

        ["intolerance", code] ->
          %{intolerances: Enum.uniq((record.intolerances || []) ++ [code])}
          |> with_reaction_note(record, text)

        ["entry", _] when is_binary(text) ->
          %{allergy_notes: append_note(record.allergy_notes, text)}

        _ ->
          %{}
      end

    record
    |> ProfessionalClient.allergies_changeset(changes)
    |> Ecto.Changeset.put_change(:allergy_dismissed, dismissed)
    |> update_file_logged("allergies_changed")
  end

  defp with_reaction_note(changes, record, text) do
    if Mehungry.Professionals.ClientAllergies.reaction?(text) and
         not String.contains?(record.allergy_notes || "", text),
       do: Map.put(changes, :allergy_notes, append_note(record.allergy_notes, text)),
       else: changes
  end

  defp append_note(nil, text), do: text
  defp append_note("", text), do: text
  defp append_note(notes, text), do: notes <> "; " <> text

  @doc "Dismisses an allergy suggestion: it is no longer suggested or enforced (6-A)."
  def dismiss_allergy_suggestion(%ProfessionalClient{} = record, key) when is_binary(key) do
    record
    |> Ecto.Changeset.change(
      allergy_dismissed: Enum.uniq((record.allergy_dismissed || []) ++ [key])
    )
    |> update_file_logged("allergies_changed")
  end

  @doc "Undoes a dismissed allergy suggestion (`stored` as `ClientAllergies.dismiss_key/1` made it)."
  def restore_allergy_suggestion(%ProfessionalClient{} = record, stored) when is_binary(stored) do
    record
    |> Ecto.Changeset.change(
      allergy_dismissed: List.delete(record.allergy_dismissed || [], stored)
    )
    |> update_file_logged("allergies_changed")
  end

  @doc "Whether a file belongs to someone who is no longer the nutritionist's client."
  def past_client?(%ProfessionalClient{professional_id: pid, user_id: uid}),
    do: is_nil(get_assignment(pid, uid))

  @doc """
  Deletes a past client's file (intake, visits and condition links go with it).
  A current client's file can't be deleted this way.
  """
  def delete_past_client_record(professional_id, record_id) do
    case Repo.get_by(ProfessionalClient, id: record_id, professional_id: professional_id) do
      nil ->
        {:error, :not_found}

      record ->
        if past_client?(record),
          do: delete_client_record(record),
          else: {:error, :current_client}
    end
  end

  @doc """
  Files kept about `user_id` by nutritionists they are no longer connected to,
  each with `:nutritionist_name`.
  """
  def past_files_for_client(user_id) do
    connected =
      from(a in TutorClientAssignment, where: a.client_id == ^user_id, select: a.professional_id)

    from(c in ProfessionalClient,
      join: u in assoc(c, :professional),
      left_join: p in ProfessionalProfile,
      on: p.user_id == c.professional_id,
      where: c.user_id == ^user_id,
      where: c.professional_id not in subquery(connected),
      order_by: [desc_nulls_last: c.archived_at, desc: c.id],
      select: %{c | nutritionist_name: coalesce(p.display_name, u.name)}
    )
    |> Repo.all()
  end

  @doc """
  The client asks a past nutritionist to delete the file kept about them. Stamps
  `deletion_requested_at` (once) and tells the nutritionist.
  """
  def request_record_deletion(user_id, record_id) do
    case Enum.find(past_files_for_client(user_id), &(&1.id == record_id)) do
      nil ->
        {:error, :not_found}

      %{deletion_requested_at: %DateTime{}} = record ->
        {:ok, record}

      record ->
        now = DateTime.utc_now() |> DateTime.truncate(:second)

        {:ok, updated} =
          record
          |> Ecto.Changeset.change(deletion_requested_at: now)
          |> Repo.update()

        Mehungry.Notifications.emit(record.professional_id, "record_deletion_requested",
          actor_id: user_id,
          subject_type: "professional_client",
          subject_id: record.id
        )

        {:ok, updated}
    end
  end

  @doc """
  A copy of a file kept about `user_id`, as plain maps for a JSON download: the
  file's details, every intake, every visit, the linked conditions, the lab
  values and the documents (as private links that work for
  `ClientAttachments.export_url_ttl/0` seconds; `documents_links_expire_at`
  says until when, nil when no link was signed). `nil` when the file isn't about
  this user.
  """
  def client_record_export(user_id, record_id) do
    case Repo.get_by(ProfessionalClient, id: record_id, user_id: user_id) do
      nil ->
        nil

      record ->
        AccessLog.log_record(record, "client_downloaded_copy", actor_id: user_id)
        documents = ClientAttachments.export_entries(record)

        %{
          file: export_fields(record, [:deletion_requested_at, :last_visit, :nutritionist_name]),
          nutritionist: get_professional_profile(record.professional_id) |> nutritionist_export(),
          conditions: Enum.map(list_client_conditions(record.id), & &1.name),
          intakes:
            Enum.map(list_intakes(record.id), &export_fields(&1, [:professional_client_id])),
          visits:
            Enum.map(
              list_consultation_notes(record.id),
              &export_fields(&1, [:professional_client_id, :appointment_id])
            ),
          lab_values: Enum.map(ClientLabs.list(record.professional_id, record.id), &lab_export/1),
          documents: documents,
          documents_links_expire_at: documents_expiry(documents)
        }
    end
  end

  defp lab_export(lv) do
    %{
      marker: lv.marker,
      value: lv.value,
      unit: lv.unit,
      measured_on: lv.measured_on,
      visit_number: lv.visit_number,
      visit_date: lv.visit_date,
      recorded_at: lv.inserted_at
    }
  end

  # Nil when no document link was signed (none, or signing failed), so the
  # copy never promises links it doesn't carry.
  defp documents_expiry(documents) do
    if Enum.any?(documents, &is_binary(&1.download_url)) do
      DateTime.utc_now()
      |> DateTime.add(ClientAttachments.export_url_ttl())
      |> DateTime.truncate(:second)
    end
  end

  defp nutritionist_export(nil), do: nil
  defp nutritionist_export(profile), do: %{name: profile.display_name}

  defp export_fields(struct, drop) do
    struct
    |> Map.from_struct()
    |> Map.drop([:__meta__, :professional_id, :user_id | drop])
    |> Enum.reject(fn {_k, v} -> match?(%Ecto.Association.NotLoaded{}, v) end)
    |> Map.new()
  end

  # ── Clinical-data consent (GDPR Art. 9) ──────────────────────────────────────────
  #
  # Explicit consent to process a client's special-category health data (onboarding
  # answers + "My progress" measurements). Recorded per user; append-only with a
  # `withdrawn_at` tombstone so the grant/withdrawal history is auditable.

  # The consent copy/version the server currently requires. Bump it to force a
  # re-consent when the consent wording materially changes; the mobile client
  # mirrors it as `CLINICAL_CONSENT_VERSION`.
  @clinical_consent_version "2026-11"

  @doc "The consent version the server currently requires."
  def clinical_consent_version, do: @clinical_consent_version

  @doc """
  The user's **active** clinical-data consent at the current version, or `nil`
  when none is on record / it was withdrawn / it is stale (an older version).
  """
  def current_clinical_consent(user_id) do
    Repo.one(
      from(c in ClinicalConsent,
        where:
          c.user_id == ^user_id and c.version == ^@clinical_consent_version and
            is_nil(c.withdrawn_at),
        order_by: [desc: c.inserted_at],
        limit: 1
      )
    )
  end

  @doc "True when the user has an active consent at the current version."
  def clinical_consent_granted?(user_id), do: not is_nil(current_clinical_consent(user_id))

  @doc """
  Record explicit consent at `version`. Idempotent — returns the existing active
  consent when one is already on record rather than inserting a duplicate.
  Returns `{:error, :consent_version_mismatch}` when `version` is not the current
  server version (a stale client that should be prompted to update).
  """
  def grant_clinical_consent(user_id, version)

  def grant_clinical_consent(user_id, @clinical_consent_version = version) do
    case current_clinical_consent(user_id) do
      nil ->
        %ClinicalConsent{}
        |> ClinicalConsent.changeset(%{user_id: user_id, version: version})
        |> Repo.insert()

      consent ->
        {:ok, consent}
    end
  end

  def grant_clinical_consent(_user_id, _version), do: {:error, :consent_version_mismatch}

  @doc """
  Withdraw the user's consent (Art. 7(3) — as easy as giving it) by stamping
  `withdrawn_at` on every still-active row. Idempotent: `{:ok, count}` even when
  nothing was active. Does not delete measurements the nutritionist already
  recorded — it only re-gates the client's in-app clinical surface. The
  progress photos the client shared with a nutritionist stop being shared
  (D-4); agreeing again does not bring them back.
  """
  def withdraw_clinical_consent(user_id) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    {count, _} =
      Repo.update_all(
        from(c in ClinicalConsent, where: c.user_id == ^user_id and is_nil(c.withdrawn_at)),
        set: [withdrawn_at: now, updated_at: now]
      )

    user_id
    |> Progress.revoke_nutritionist_photo_shares()
    |> Progress.broadcast_photo_shares(user_id)

    {:ok, count}
  end

  # ── Client ↔ Nutritionist messages ──────────────────────────────────────────────
  #
  # One running conversation per (professional, client) pair. Either party posts;
  # a message is unread for its recipient (the party who is not the sender) while
  # `read_at` is nil. Live updates ride the shared `Mehungry.PubSub` on a
  # per-user topic (mirrors the posts/agent conventions).

  @doc "Subscribe a LiveView to the viewer's message stream (both their threads as client and as professional)."
  def subscribe_to_messages(user_id) do
    Phoenix.PubSub.subscribe(Mehungry.PubSub, message_topic(user_id))
  end

  defp message_topic(user_id), do: "assignment_messages:#{user_id}"

  @doc "All messages in one thread, oldest first."
  def list_messages(professional_id, client_id) do
    Repo.all(
      from(m in AssignmentMessage,
        where: m.professional_id == ^professional_id and m.client_id == ^client_id,
        order_by: [asc: m.inserted_at, asc: m.id]
      )
    )
  end

  @doc "Post a message and broadcast it to both parties' topics."
  def send_message(professional_id, client_id, sender_user_id, body) do
    attrs = %{
      professional_id: professional_id,
      client_id: client_id,
      sender_user_id: sender_user_id,
      body: body
    }

    recipient_id = if sender_user_id == professional_id, do: client_id, else: professional_id
    # Read before inserting: was the recipient already sitting on unread messages?
    first_unread? = count_unread_in_thread(professional_id, client_id, recipient_id) == 0

    case %AssignmentMessage{} |> AssignmentMessage.changeset(attrs) |> Repo.insert() do
      {:ok, message} ->
        notify_message(message, recipient_id, first_unread?)

        Phoenix.PubSub.broadcast(
          Mehungry.PubSub,
          message_topic(professional_id),
          {:assignment_message, message}
        )

        Phoenix.PubSub.broadcast(
          Mehungry.PubSub,
          message_topic(client_id),
          {:assignment_message, message}
        )

        {:ok, message}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  # Someone who is not looking at the thread must still hear about a message:
  # a notification (inbox + phone; one unread entry per sender) every time, and
  # an email for the first unread message only — sent a little later, and only
  # if it is still unread then (see ClientConnectionMailerWorker).
  defp notify_message(%AssignmentMessage{} = message, recipient_id, first_unread?) do
    Mehungry.Notifications.emit(recipient_id, "message",
      actor_id: message.sender_user_id,
      subject_type: "assignment_thread",
      subject_id: message.client_id,
      data: %{
        "professional_id" => message.professional_id,
        "client_id" => message.client_id
      }
    )

    if first_unread?, do: ClientConnectionMailerWorker.enqueue_message(message)
    :ok
  end

  @doc """
  Mark every message in the thread that the reader received (did not send) as
  read, and the reader's unread `message` notification for the thread with it.
  Returns the count of messages updated.
  """
  def mark_thread_read(professional_id, client_id, reader_user_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {count, _} =
      Repo.update_all(
        from(m in AssignmentMessage,
          where: m.professional_id == ^professional_id and m.client_id == ^client_id,
          where: m.sender_user_id != ^reader_user_id and is_nil(m.read_at)
        ),
        set: [read_at: now]
      )

    other_side = if reader_user_id == client_id, do: professional_id, else: client_id

    Mehungry.Notifications.mark_read_for_subject(
      reader_user_id,
      "message",
      other_side,
      "assignment_thread",
      client_id
    )

    count
  end

  @doc "Unread messages in one thread that `reader_user_id` received (did not send)."
  def count_unread_in_thread(professional_id, client_id, reader_user_id) do
    Repo.one(
      from(m in AssignmentMessage,
        where: m.professional_id == ^professional_id and m.client_id == ^client_id,
        where: m.sender_user_id != ^reader_user_id and is_nil(m.read_at),
        select: count(m.id)
      )
    )
  end

  @doc "Total unread messages addressed to this user across all their threads (as client or as professional)."
  def count_unread_messages_for(user_id) do
    Repo.one(
      from(m in AssignmentMessage,
        where: m.sender_user_id != ^user_id and is_nil(m.read_at),
        where: m.client_id == ^user_id or m.professional_id == ^user_id,
        select: count(m.id)
      )
    )
  end

  @doc """
  The nutritionist's conversations, newest first (5-K, the Messages page): one
  `%{client, last, unread}` per current client with at least one message — the
  latest message and how many from the client are unread.
  """
  def message_threads(professional_id) do
    latest =
      from(m in AssignmentMessage,
        join: a in TutorClientAssignment,
        on: a.professional_id == m.professional_id and a.client_id == m.client_id,
        where: m.professional_id == ^professional_id,
        distinct: m.client_id,
        order_by: [asc: m.client_id, desc: m.inserted_at, desc: m.id],
        preload: [client: :user_profile]
      )
      |> Repo.all()

    unread = unread_counts_by_client(professional_id)

    latest
    |> Enum.map(&%{client: &1.client, last: &1, unread: Map.get(unread, &1.client_id, 0)})
    |> Enum.sort_by(&{&1.last.inserted_at, &1.last.id}, :desc)
  end

  @doc "Per-client unread counts for a professional's roster — `%{client_id => count}`."
  def unread_counts_by_client(professional_id) do
    Repo.all(
      from(m in AssignmentMessage,
        where: m.professional_id == ^professional_id,
        where: m.sender_user_id != ^professional_id and is_nil(m.read_at),
        group_by: m.client_id,
        select: {m.client_id, count(m.id)}
      )
    )
    |> Map.new()
  end

  @doc """
  Creates a login-less "managed" client account for a professional from just an
  alias, assigns it to them, and returns a claim token.

  The account is a real, pre-confirmed `User` (so it has a calendar and can hold
  meal plans) but has no password and cannot be logged into until the client
  claims it via the returned token. Returns `{:ok, %{user: user, claim_token: token}}`.

  Deliberately does **not** fire `Progress.on_nutritionist_assigned/2`: a
  login-less managed account has never self-tracked, so opening a
  nutritionist-aligned progress period would only create a phantom journal.
  """
  def create_managed_client(professional_id, alias_name) do
    result =
      Repo.transaction(fn ->
        with {:ok, user} <-
               Accounts.create_managed_client(%{
                 name: alias_name,
                 managed_by_professional_id: professional_id
               }),
             {:ok, _assignment} <-
               %TutorClientAssignment{}
               |> TutorClientAssignment.changeset(%{
                 professional_id: professional_id,
                 client_id: user.id
               })
               |> Repo.insert() do
          user
        else
          {:error, changeset} -> Repo.rollback(changeset)
        end
      end)

    case result do
      {:ok, user} ->
        {:ok, %{user: user, claim_token: Accounts.build_managed_client_claim_token(user)}}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  @doc """
  Returns a claim link token for an existing managed client owned by
  `professional_id` — a new one each time, but earlier links keep working until
  the client claims the account (5-D); `revoke: true` cancels them first (a link
  sent to the wrong person). Returns `{:error, :not_found}` if the user is not
  an unclaimed managed client assigned to this professional.
  """
  def regenerate_claim_token(professional_id, client_id, opts \\ []) do
    with %TutorClientAssignment{} <- get_assignment(professional_id, client_id),
         user <- Accounts.get_user!(client_id),
         true <- Accounts.managed_unclaimed?(user) do
      {:ok,
       Accounts.build_managed_client_claim_token(user,
         revoke: Keyword.get(opts, :revoke, false)
       )}
    else
      _ -> {:error, :not_found}
    end
  end

  # ── Professional Services (session + package pricing, free intro) ────────────────

  @doc "The name the free intro is seeded with; the web layer shows it localized."
  def default_intro_name, do: "Free 15-minute intro"

  @doc "The seeded intro description (shown in the viewer's language while unchanged)."
  def default_intro_description, do: "A short no-cost call to see if we're a good fit."

  @doc "All services for a nutritionist, intro first, then by `position`."
  def list_services(professional_id) do
    ProfessionalService
    |> where([s], s.professional_id == ^professional_id)
    |> Repo.all()
    |> sort_services()
  end

  @doc "Active services only (intro first, then by position) — for the public profile/booking."
  def list_active_services(professional_id) do
    ProfessionalService
    |> where([s], s.professional_id == ^professional_id and s.active == true)
    |> Repo.all()
    |> sort_services()
  end

  def get_service!(id), do: Repo.get!(ProfessionalService, id)

  @doc "Fetch a service scoped to its owning nutritionist (nil on cross-tenant access)."
  def get_service_for_professional(professional_id, id) do
    Repo.get_by(ProfessionalService, id: id, professional_id: professional_id)
  end

  def create_service(attrs) do
    %ProfessionalService{}
    |> ProfessionalService.changeset(attrs)
    |> Repo.insert()
  end

  def update_service(%ProfessionalService{} = service, attrs) do
    service
    |> ProfessionalService.changeset(attrs)
    |> Repo.update()
  end

  @doc "Soft-hide a service (keeps historical appointments valid)."
  def archive_service(%ProfessionalService{} = service) do
    update_service(service, %{active: false})
  end

  @doc "Permanently delete a service; the mandatory intro can't be deleted."
  def delete_service(%ProfessionalService{kind: "intro"}), do: {:error, :intro_undeletable}
  def delete_service(%ProfessionalService{} = service), do: Repo.delete(service)

  def change_service(%ProfessionalService{} = service, attrs \\ %{}) do
    ProfessionalService.changeset(service, attrs)
  end

  @doc """
  Return the nutritionist's free intro service, lazily seeding the locked row if
  it doesn't exist yet. Idempotent — safe to call on every Payments-page load.
  The partial unique index guarantees at most one intro per professional.

  The intro is **optional and off by default** (P2-08): a new row is seeded
  inactive, and `set_intro_offered/2` switches it on or off.
  """
  def ensure_intro_service(professional_id) do
    case Repo.get_by(ProfessionalService, professional_id: professional_id, kind: "intro") do
      %ProfessionalService{} = intro ->
        {:ok, intro}

      nil ->
        create_service(%{
          professional_id: professional_id,
          kind: "intro",
          name: default_intro_name(),
          description: default_intro_description(),
          position: 0,
          active: false
        })
    end
  end

  @doc "Offer (or stop offering) the free 15-minute intro on the public profile."
  def set_intro_offered(professional_id, offered?) when is_boolean(offered?) do
    with {:ok, intro} <- ensure_intro_service(professional_id) do
      update_service(intro, %{active: offered?})
    end
  end

  # Intro always first, then by stored position (stable, DB-agnostic ordering).
  defp sort_services(services) do
    Enum.sort_by(services, fn s -> {s.kind != "intro", s.position} end)
  end

  # ── Appointments ───────────────────────────────────────────────────────────────

  def list_appointments_for_professional(professional_id, start_dt, end_dt) do
    Repo.all(
      from(a in Appointment,
        where:
          a.professional_id == ^professional_id and
            a.scheduled_at >= ^start_dt and
            a.scheduled_at <= ^end_dt,
        order_by: [asc: a.scheduled_at],
        preload: [:service, client: :user_profile]
      )
    )
  end

  def list_appointments_for_client(client_id) do
    Repo.all(
      from(a in Appointment,
        where: a.client_id == ^client_id,
        order_by: [desc: a.scheduled_at],
        preload: [:payment, :service, professional: [:user_profile, :professional_profile]]
      )
    )
  end

  @doc """
  Fetch an appointment scoped to its owning client (nil cross-tenant), with its
  payment and service preloaded (for the client-facing serializers).
  """
  def get_appointment_for_client(client_id, id) do
    case Repo.get_by(Appointment, id: id, client_id: client_id) do
      nil -> nil
      appointment -> Repo.preload(appointment, [:payment, :service])
    end
  end

  @doc """
  Appointments between a specific professional and client, scoped so a
  nutritionist only ever sees the appointments they hold with that client (not
  any the client had with a previous nutritionist).
  """
  def list_appointments_for_professional_client(professional_id, client_id) do
    Repo.all(
      from(a in Appointment,
        where: a.professional_id == ^professional_id and a.client_id == ^client_id,
        order_by: [desc: a.scheduled_at],
        preload: [:service, professional: :user_profile]
      )
    )
  end

  def list_upcoming_appointments(professional_id, limit \\ 5) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    Repo.all(
      from(a in Appointment,
        where: a.professional_id == ^professional_id and a.scheduled_at >= ^now,
        order_by: [asc: a.scheduled_at],
        limit: ^limit,
        preload: [client: :user_profile]
      )
    )
  end

  @quiet_after_days 30

  @doc """
  What a nutritionist needs to see first each morning — the "Today" dashboard
  (worklist P1-07), in their timezone `tz`:

    * `:sessions` — `[%{appointment:, day: :today | :tomorrow}]`, accepted
      appointments today and tomorrow (local), soonest first, client preloaded;
    * `:upcoming_count` — all accepted appointments still ahead;
    * `:requests` — booking requests waiting for an answer;
    * `:drafts` — AI plan drafts waiting for approval;
    * `:unread` — `[%{client: user, count: n}]`, threads with unread messages;
    * `:quiet` — `[%{client: user, last_visit: date | nil}]`, clients with no
      visit in #{@quiet_after_days}+ days (or none since joining that long ago),
      longest-quiet first, at most 5;
    * `:bookers` — people who booked but are not clients yet
      (`bookers_not_clients/1`, 8-E).
  """
  def today_overview(professional_id, tz) do
    today = Mehungry.Time.local_today(tz)
    from = Mehungry.Time.to_utc(NaiveDateTime.new!(today, ~T[00:00:00]), tz)
    until = Mehungry.Time.to_utc(NaiveDateTime.new!(Date.add(today, 2), ~T[00:00:00]), tz)
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    sessions =
      Repo.all(
        from(a in Appointment,
          where: a.professional_id == ^professional_id and a.status == "accepted",
          where: a.scheduled_at >= ^from and a.scheduled_at < ^until,
          order_by: [asc: a.scheduled_at],
          preload: [:service, client: :user_profile]
        )
      )
      |> Enum.map(fn a ->
        local_day = a.scheduled_at |> Mehungry.Time.to_local(tz) |> NaiveDateTime.to_date()
        %{appointment: a, day: if(local_day == today, do: :today, else: :tomorrow)}
      end)

    upcoming_count =
      Repo.one(
        from(a in Appointment,
          where: a.professional_id == ^professional_id and a.status == "accepted",
          where: a.scheduled_at >= ^now,
          select: count(a.id)
        )
      )

    %{
      today: today,
      sessions: sessions,
      upcoming_count: upcoming_count,
      requests: list_pending_requests(professional_id),
      drafts: Mehungry.Professionals.PlanDrafts.list_pending_for_professional(professional_id),
      unread: unread_threads(professional_id),
      quiet: quiet_clients(professional_id, today, 5),
      bookers: bookers_not_clients(professional_id)
    }
  end

  @doc "Whether `client_id` has ever booked an appointment with `professional_id`."
  def booked_by?(professional_id, client_id) do
    Repo.exists?(
      from(a in Appointment,
        where: a.professional_id == ^professional_id and a.client_id == ^client_id
      )
    )
  end

  @bookers_window_days 60

  @doc """
  People with an account who booked this nutritionist (an accepted appointment
  from #{@bookers_window_days} days ago onwards, past or coming) but are not their
  client yet and have no pending invitation (worklist 8-E) — the "Invite as
  client" list on Today. `[%{client: user, appointment: latest}]`, most recent
  booking first, at most 5.
  """
  def bookers_not_clients(professional_id) do
    since = NaiveDateTime.add(NaiveDateTime.utc_now(), -@bookers_window_days * 86_400, :second)

    Repo.all(
      from(a in Appointment,
        where: a.professional_id == ^professional_id and a.status == "accepted",
        where: not is_nil(a.client_id) and a.scheduled_at >= ^since,
        where:
          a.client_id not in subquery(
            from(t in TutorClientAssignment,
              where: t.professional_id == ^professional_id,
              select: t.client_id
            )
          ),
        where:
          a.client_id not in subquery(
            from(i in TutorInvitation,
              where: i.professional_id == ^professional_id and i.status == "pending",
              where: not is_nil(i.client_id),
              select: i.client_id
            )
          ),
        order_by: [desc: a.scheduled_at],
        preload: [client: :user_profile]
      )
    )
    |> Enum.uniq_by(& &1.client_id)
    |> Enum.take(5)
    |> Enum.map(&%{client: &1.client, appointment: &1})
  end

  defp unread_threads(professional_id) do
    counts = unread_counts_by_client(professional_id)

    users =
      Repo.all(from(u in User, where: u.id in ^Map.keys(counts)))
      |> Map.new(&{&1.id, &1})

    counts
    |> Enum.flat_map(fn {client_id, n} ->
      case users[client_id] do
        nil -> []
        user -> [%{client: user, count: n}]
      end
    end)
    |> Enum.sort_by(& &1.count, :desc)
  end

  @doc """
  Every client of `professional_id` with no visit in #{@quiet_after_days}+ days as
  of `today` (or none since joining that long ago), longest-quiet first —
  `[%{client: user, name: shown_name, last_visit: date | nil}]`. The full list
  behind Today's capped "quiet clients" card; read by the monthly digest (D-7).
  `name` is the name on the client file, else the account's name or email.
  """
  def list_quiet_clients(professional_id, %Date{} = today) do
    names = client_full_names(professional_id)

    for %{client: user} = row <- quiet_clients(professional_id, today, :all) do
      Map.put(row, :name, names[user.id] || present(user.name) || user.email)
    end
  end

  defp present(s) when is_binary(s), do: if(String.trim(s) == "", do: nil, else: s)
  defp present(_), do: nil

  # Clients whose last visit (not counting future-dated ones) is more than
  # @quiet_after_days ago — or who have had none since being connected that long.
  # `limit` is a count or `:all`.
  defp quiet_clients(professional_id, today, limit) do
    cutoff = Date.add(today, -@quiet_after_days)
    joined_cutoff = NaiveDateTime.new!(cutoff, ~T[00:00:00])

    rows =
      Repo.all(
        from(a in TutorClientAssignment,
          where: a.professional_id == ^professional_id,
          left_join: pc in ProfessionalClient,
          on: pc.professional_id == a.professional_id and pc.user_id == a.client_id,
          left_join: n in ConsultationNote,
          on: n.professional_client_id == pc.id and n.visit_date <= ^today,
          group_by: [a.client_id, a.inserted_at],
          select: {a.client_id, max(n.visit_date), a.inserted_at}
        )
      )

    quiet =
      Enum.filter(rows, fn
        {_id, nil, joined_at} -> NaiveDateTime.compare(joined_at, joined_cutoff) == :lt
        {_id, last, _joined} -> Date.compare(last, cutoff) == :lt
      end)
      |> Enum.sort_by(fn {_id, last, _} -> last || ~D[0001-01-01] end, Date)
      |> then(fn rows -> if limit == :all, do: rows, else: Enum.take(rows, limit) end)

    users =
      Repo.all(from(u in User, where: u.id in ^Enum.map(quiet, &elem(&1, 0))))
      |> Map.new(&{&1.id, &1})

    for {id, last, _} <- quiet, user = users[id], do: %{client: user, last_visit: last}
  end

  @doc "Pending (status `requested`) appointment requests for a professional, soonest first."
  def list_pending_requests(professional_id) do
    Repo.all(
      from(a in Appointment,
        where: a.professional_id == ^professional_id and a.status == "requested",
        order_by: [asc: a.scheduled_at],
        preload: [:service, client: :user_profile]
      )
    )
  end

  @doc """
  Client cancellations the nutritionist hasn't acknowledged yet — their unread
  `appointment_cancelled` notifications, each with its appointment (client
  preloaded), newest first. Acknowledge one with
  `Mehungry.Notifications.mark_read/2` on its `notification_id`.
  """
  def list_unseen_client_cancellations(professional_id) do
    notifications = Mehungry.Notifications.list_unread(professional_id, "appointment_cancelled")
    ids = Enum.map(notifications, & &1.subject_id)

    appointments =
      from(a in Appointment,
        where: a.id in ^ids and a.professional_id == ^professional_id,
        preload: [:service, client: :user_profile]
      )
      |> Repo.all()
      |> Map.new(&{&1.id, &1})

    for n <- notifications, appt = appointments[n.subject_id], appt != nil do
      %{notification_id: n.id, appointment: appt}
    end
  end

  def get_appointment!(id), do: Repo.get!(Appointment, id)

  def get_appointment(id), do: Repo.get(Appointment, id)

  @doc """
  Fetch an appointment by id, scoped to its owning professional. Returns `nil`
  when the appointment does not exist or belongs to a different professional —
  so callers can reject cross-tenant mutations instead of acting on another
  nutritionist's rows.
  """
  def get_appointment_for_professional(professional_id, id) do
    Repo.get_by(Appointment, id: id, professional_id: professional_id)
  end

  def create_appointment(attrs) do
    %Appointment{}
    |> Appointment.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  A session the nutritionist books themselves from their calendar. It is
  confirmed straight away (`"accepted"`, unless `attrs` set a status) — they
  don't approve their own booking, and it never counts as a pending request
  (5-A) — and pushed to their Google Calendar like an accepted request.
  """
  def create_professional_appointment(attrs) do
    status_key = if Enum.any?(Map.keys(attrs), &is_binary/1), do: "status", else: :status

    attrs
    |> Map.put_new(status_key, "accepted")
    |> create_appointment()
    |> case do
      {:ok, %Appointment{status: "accepted"} = appointment} ->
        AppointmentCalendarSyncWorker.enqueue(:upsert, appointment.id)
        {:ok, appointment}

      other ->
        other
    end
  end

  def update_appointment(%Appointment{} = appointment, attrs) do
    appointment
    |> Appointment.changeset(attrs)
    |> clear_reminder_on_move()
    |> Repo.update()
    |> case do
      {:ok, updated} ->
        # Re-push an already-synced event so a reschedule/edit reaches Google.
        if updated.google_event_id, do: AppointmentCalendarSyncWorker.enqueue(:upsert, updated.id)
        if rescheduled?(appointment, updated), do: notify_rescheduled(updated)
        {:ok, updated}

      error ->
        error
    end
  end

  # A moved appointment gets a fresh 24-hour reminder for its new time.
  defp clear_reminder_on_move(%Ecto.Changeset{} = changeset) do
    if Ecto.Changeset.get_change(changeset, :scheduled_at),
      do:
        changeset
        |> Ecto.Changeset.put_change(:reminder_sent_at, nil)
        |> Ecto.Changeset.put_change(:note_reminder_sent_at, nil),
      else: changeset
  end

  @doc """
  Confirmed appointments with a platform client that start within the next
  `hours` hours and have not had their reminder yet. Read by
  `AppointmentReminderWorker`.
  """
  def appointments_due_reminder(hours \\ 24) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
    until = NaiveDateTime.add(now, hours * 3600, :second)

    Repo.all(
      from(a in Appointment,
        where:
          a.status == "accepted" and not is_nil(a.client_id) and is_nil(a.reminder_sent_at) and
            a.scheduled_at > ^now and a.scheduled_at <= ^until,
        order_by: [asc: a.scheduled_at]
      )
    )
  end

  @doc """
  Claims an appointment's reminder: stamps `reminder_sent_at` only if it is
  still unset, so two nodes (or a retried job) never remind twice. Returns
  `true` when this caller claimed it.
  """
  def claim_appointment_reminder(%Appointment{id: id}) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {count, _} =
      Repo.update_all(
        from(a in Appointment, where: a.id == ^id and is_nil(a.reminder_sent_at)),
        set: [reminder_sent_at: now]
      )

    count == 1
  end

  # A confirmed appointment with a platform client that now starts at another
  # time. (A request that is still pending is not on the client's calendar yet,
  # and an external client has no account to notify.)
  defp rescheduled?(%Appointment{} = before, %Appointment{} = updated) do
    updated.status == "accepted" and not is_nil(updated.client_id) and
      NaiveDateTime.compare(before.scheduled_at, updated.scheduled_at) != :eq
  end

  @doc """
  The `data` of an appointment notification: `scheduled_at` (UTC ISO-8601),
  `role` — which side of the appointment the recipient is (`"client"` |
  `"professional"`) — and `timezone`, the nutritionist's IANA zone the time is
  shown in (left out when they have not set one), merged with `extra`.
  """
  def appointment_notification_data(%Appointment{} = appointment, role, extra \\ %{})
      when role in ["client", "professional"] do
    base = %{
      "scheduled_at" => NaiveDateTime.to_iso8601(appointment.scheduled_at) <> "Z",
      "role" => role
    }

    base =
      case professional_timezone(appointment.professional_id) do
        nil -> base
        tz -> Map.put(base, "timezone", tz)
      end

    Map.merge(base, extra)
  end

  defp notify_rescheduled(%Appointment{} = appointment) do
    Mehungry.Notifications.emit(appointment.client_id, "appointment_rescheduled",
      actor_id: appointment.professional_id,
      subject_type: "appointment",
      subject_id: appointment.id,
      data:
        appointment_notification_data(appointment, "client", %{
          "professional_name" => professional_display_name(appointment.professional_id)
        })
    )

    AppointmentMailerWorker.enqueue("rescheduled", appointment.id, %{
      cta_url: Mehungry.AppLinks.site_url("/my-nutritionist")
    })

    :ok
  end

  def delete_appointment(%Appointment{} = appointment) do
    if appointment.google_event_id,
      do: AppointmentCalendarSyncWorker.enqueue(:delete, appointment.id)

    Repo.delete(appointment)
  end

  def change_appointment(%Appointment{} = appointment, attrs \\ %{}) do
    Appointment.changeset(appointment, attrs)
  end

  # ── Availability (recurring weekly) ─────────────────────────────────────────────

  def list_availabilities(professional_id) do
    Repo.all(
      from(a in ProfessionalAvailability,
        where: a.professional_id == ^professional_id,
        order_by: [asc: a.day_of_week, asc: a.start_time]
      )
    )
  end

  @doc """
  Replace a professional's entire weekly availability grid with `rows`
  (a list of maps with `day_of_week`, `start_time`, `end_time`). Returns
  `{:ok, count}` or `{:error, changeset}` on the first invalid row.
  """
  def replace_availabilities(professional_id, rows) do
    changesets =
      Enum.map(rows, fn row ->
        ProfessionalAvailability.changeset(
          %ProfessionalAvailability{},
          Map.put(row, :professional_id, professional_id)
        )
      end)

    case Enum.find(changesets, &(not &1.valid?)) do
      nil ->
        Repo.transaction(fn ->
          Repo.delete_all(
            from(a in ProfessionalAvailability, where: a.professional_id == ^professional_id)
          )

          Enum.each(changesets, &Repo.insert!/1)
          length(changesets)
        end)

      invalid ->
        {:error, invalid}
    end
  end

  # ── Days off (blocked dates) ─────────────────────────────────────────────────

  @doc "A nutritionist's days off that haven't ended before `from` (default today), soonest first."
  def list_blocked_dates(professional_id, from \\ Date.utc_today()) do
    Repo.all(
      from(b in BlockedDate,
        where: b.professional_id == ^professional_id and b.ends_on >= ^from,
        order_by: [asc: b.starts_on]
      )
    )
  end

  @doc """
  The professional's live sessions (requested or accepted) that overlap
  `starts`..`ends` (UTC), other than `except_id` — what a new, edited or moved
  session would clash with (6-E). A session without an end counts as an hour.
  Client preloaded.
  """
  def overlapping_appointments(professional_id, starts, ends, except_id \\ nil) do
    from(a in Appointment,
      where: a.professional_id == ^professional_id,
      where: a.status in ~w(requested accepted),
      where: a.scheduled_at < ^ends,
      where: fragment("coalesce(?, ? + interval '1 hour')", a.ends_at, a.scheduled_at) > ^starts,
      order_by: a.scheduled_at,
      preload: [:client]
    )
    |> then(fn q -> if except_id, do: where(q, [a], a.id != ^except_id), else: q end)
    |> Repo.all()
  end

  @doc """
  Confirmed sessions that fall on `from`..`to` (dates in `tz`) — what time off
  over those days would leave stranded (6-E). Client preloaded.
  """
  def appointments_on_days(professional_id, %Date{} = from, %Date{} = to, tz \\ "Etc/UTC") do
    starts = Mehungry.Time.to_utc(NaiveDateTime.new!(from, ~T[00:00:00]), tz)
    ends = Mehungry.Time.to_utc(NaiveDateTime.new!(Date.add(to, 1), ~T[00:00:00]), tz)

    from(a in Appointment,
      where: a.professional_id == ^professional_id,
      where: a.status == "accepted",
      where: a.scheduled_at >= ^starts and a.scheduled_at < ^ends,
      order_by: a.scheduled_at,
      preload: [:client]
    )
    |> Repo.all()
  end

  @doc "Add a day off or a range of days off. `ends_on` defaults to `starts_on`."
  def create_blocked_date(professional_id, attrs) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    %BlockedDate{}
    |> BlockedDate.changeset(Map.put(attrs, "professional_id", professional_id))
    |> Repo.insert()
  end

  def change_blocked_date(attrs \\ %{}), do: BlockedDate.changeset(%BlockedDate{}, attrs)

  @doc "Remove one of the nutritionist's own days off (scoped: nil when not theirs)."
  def delete_blocked_date(professional_id, id) do
    case Repo.get_by(BlockedDate, id: id, professional_id: professional_id) do
      nil -> {:error, :not_found}
      blocked -> Repo.delete(blocked)
    end
  end

  # The blocked dates inside [from, to] as a MapSet of Dates.
  defp blocked_date_set(professional_id, from_date, to_date) do
    Repo.all(
      from(b in BlockedDate,
        where:
          b.professional_id == ^professional_id and b.ends_on >= ^from_date and
            b.starts_on <= ^to_date,
        select: {b.starts_on, b.ends_on}
      )
    )
    |> Enum.flat_map(fn {first, last} -> Enum.to_list(Date.range(first, last)) end)
    |> MapSet.new()
  end

  @doc """
  What a visitor needs to decide to book (5-I), for the public profile and the
  directory cards: `%{from_cents, free_intro?, next_slot, tz}` — the lowest
  price of a paid session (a package counted per session; else the profile's
  consultation fee; nil when nothing is priced), whether a free intro is
  offered, and the first bookable slot in the next `days` (UTC, nil when none),
  with the nutritionist's timezone to show it in.
  """
  def booking_summary(professional_id, days \\ 21) do
    profile = get_professional_profile(professional_id)
    services = list_active_services(professional_id)

    per_session =
      for s <- services,
          s.kind != "intro",
          is_integer(s.price_cents) and s.price_cents > 0,
          do:
            if(s.kind == "package",
              do: div(s.price_cents, max(s.session_count || 1, 1)),
              else: s.price_cents
            )

    from_cents =
      case per_session do
        [] -> profile && profile.consultation_fee_cents
        prices -> Enum.min(prices)
      end

    today = Date.utc_today()

    %{
      from_cents: from_cents,
      free_intro?: Enum.any?(services, &(&1.kind == "intro")),
      next_slot: professional_id |> available_slots(today, Date.add(today, days)) |> List.first(),
      tz: Mehungry.Time.tz(profile)
    }
  end

  @doc """
  Bookable appointment slots for a professional between `from_date` and
  `to_date` (inclusive). Slices each weekly availability window (several a day
  are allowed — split shifts) into slots, drops slots in the past, slots that
  overlap a `requested`/`accepted` appointment or a Google busy time, and every
  date that is a public holiday or one of the nutritionist's days off
  (`BlockedDate`). Returns a sorted list of **UTC** `NaiveDateTime`s (second
  precision) — the availability windows are the professional's local
  wall-clock, converted to the canonical stored UTC.

  The slot length is the booked service's duration when `opts[:duration_minutes]`
  is given (see `service_duration/2`), else the profile's
  `appointment_slot_minutes`. Slots start every slot length from each window's
  start (or every `opts[:step_minutes]`) and must end inside the window.
  """
  def available_slots(professional_id, from_date, to_date, opts \\ []) do
    profile = get_professional_profile(professional_id)
    slot_minutes = slot_length(opts[:duration_minutes], profile)
    step_minutes = opts[:step_minutes] || slot_minutes
    tz = Mehungry.Time.tz(profile)
    blocked = blocked_date_set(professional_id, from_date, to_date)

    availabilities_by_dow =
      professional_id
      |> list_availabilities()
      |> Enum.group_by(& &1.day_of_week)

    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
    booked = booked_intervals(professional_id, from_date, to_date, slot_minutes)
    busy = busy_intervals(professional_id, from_date, to_date)

    Date.range(from_date, to_date)
    # No slots on public holidays (25 Dec, 1 Jan; Greek ones on Athens time).
    |> Enum.reject(&Mehungry.Professionals.Holidays.closed?(&1, tz))
    # …nor on the nutritionist's own days off.
    |> Enum.reject(&MapSet.member?(blocked, &1))
    |> Enum.flat_map(fn date ->
      dow = Date.day_of_week(date, :sunday) - 1

      availabilities_by_dow
      |> Map.get(dow, [])
      |> Enum.flat_map(&window_slots(date, &1, slot_minutes, step_minutes, tz))
    end)
    |> Enum.filter(fn slot ->
      NaiveDateTime.compare(slot, now) == :gt and
        not slot_overlaps?(slot, slot_minutes, booked) and
        not slot_overlaps?(slot, slot_minutes, busy)
    end)
    |> Enum.sort(NaiveDateTime)
  end

  defp slot_length(minutes, _profile) when is_integer(minutes) and minutes > 0, do: minutes
  defp slot_length(_minutes, profile), do: (profile && profile.appointment_slot_minutes) || 60

  @doc """
  How long an appointment for `service` lasts, in minutes: the service's own
  duration (the intro is 15), else the profile's `appointment_slot_minutes`,
  else 60. This is the slot length offered when that service is booked.
  """
  def service_duration(%ProfessionalService{duration_minutes: m}, _profile)
      when is_integer(m) and m > 0,
      do: m

  def service_duration(_service, profile), do: slot_length(nil, profile)

  # Cached Google busy intervals ({start_naive, end_naive}, UTC) within the
  # window, so a slot that overlaps the nutritionist's personal calendar is never
  # offered. Window padded ±1 day because UTC slots for a local date can fall on
  # the adjacent UTC date near midnight.
  defp busy_intervals(professional_id, from_date, to_date) do
    start_naive = NaiveDateTime.new!(Date.add(from_date, -1), ~T[00:00:00])
    end_naive = NaiveDateTime.new!(Date.add(to_date, 1), ~T[23:59:59])

    professional_id
    |> list_calendar_busy(start_naive, end_naive)
    |> Enum.map(fn b ->
      {DateTime.to_naive(b.starts_at), DateTime.to_naive(b.ends_at)}
    end)
  end

  # True when the candidate slot [slot_start, slot_start + slot_minutes) overlaps
  # any {start, end} interval in the list. Used for both existing appointments and
  # Google busy times so a slot is blocked whenever it *overlaps* a commitment —
  # not only when it shares its exact start (the old exact-equality check let an
  # off-grid or differently-sized appointment leave overlapping slots bookable).
  defp slot_overlaps?(slot_start, slot_minutes, intervals) do
    slot_end = NaiveDateTime.add(slot_start, slot_minutes * 60, :second)

    Enum.any?(intervals, fn {int_start, int_end} ->
      NaiveDateTime.compare(slot_start, int_end) == :lt and
        NaiveDateTime.compare(slot_end, int_start) == :gt
    end)
  end

  # Active appointments as {start, end} intervals. Padded ±1 day: stored
  # scheduled_at is UTC, so a slot for a local date near midnight can land on the
  # adjacent UTC date. A missing ends_at is coalesced to one slot after the start.
  defp booked_intervals(professional_id, from_date, to_date, slot_minutes) do
    start_dt = NaiveDateTime.new!(Date.add(from_date, -1), ~T[00:00:00])
    end_dt = NaiveDateTime.new!(Date.add(to_date, 1), ~T[23:59:59])

    Repo.all(
      from(a in Appointment,
        where:
          a.professional_id == ^professional_id and
            a.status in ["requested", "accepted"] and
            a.scheduled_at >= ^start_dt and a.scheduled_at <= ^end_dt,
        select: {a.scheduled_at, a.ends_at}
      )
    )
    |> Enum.map(fn {starts_at, ends_at} ->
      starts_at = NaiveDateTime.truncate(starts_at, :second)

      ends_at =
        if ends_at,
          do: NaiveDateTime.truncate(ends_at, :second),
          else: NaiveDateTime.add(starts_at, slot_minutes * 60, :second)

      {starts_at, ends_at}
    end)
  end

  # Slice a single availability window on `date` into slot-start datetimes. The
  # window's start/end are the professional's local wall-clock, so iterate in
  # local time and convert each kept start to the canonical UTC the rest of the
  # engine (booked set, busy intervals, storage) works in.
  defp window_slots(
         date,
         %ProfessionalAvailability{start_time: st, end_time: et},
         slot_minutes,
         step_minutes,
         tz
       ) do
    start_dt = NaiveDateTime.new!(date, st) |> NaiveDateTime.truncate(:second)
    end_dt = NaiveDateTime.new!(date, et) |> NaiveDateTime.truncate(:second)

    Stream.iterate(start_dt, &NaiveDateTime.add(&1, step_minutes * 60, :second))
    |> Stream.take_while(fn slot_start ->
      NaiveDateTime.compare(NaiveDateTime.add(slot_start, slot_minutes * 60, :second), end_dt) !=
        :gt
    end)
    |> Enum.map(&Mehungry.Time.to_utc(&1, tz))
  end

  # ── Google Calendar integration ─────────────────────────────────────────────────

  @doc "The connected Google Calendar account for a nutritionist, or nil."
  def get_google_account(professional_id) do
    Repo.get_by(GoogleAccount, professional_id: professional_id)
  end

  @doc "All connected Google Calendar accounts (for the busy-import sweep)."
  def list_google_accounts do
    Repo.all(GoogleAccount)
  end

  @doc """
  Whether `user` may connect Google Calendar (`config :mehungry,
  :google_calendar_sync`: `true` for everyone — the setting since Google
  verified the calendar scopes, 2026-12-19 — or `:owner_only` for the owner
  account alone).

  While owner-only, the accounts in `config :mehungry, :google_calendar_testers`
  (emails, `GOOGLE_CALENDAR_TESTERS` in production) may connect too — the test
  account Google's reviewers sign in with during verification.
  """
  def google_calendar_available?(user) do
    case Application.get_env(:mehungry, :google_calendar_sync, :owner_only) do
      true -> true
      :owner_only -> Mehungry.Accounts.admin?(user) or google_calendar_tester?(user)
      _ -> false
    end
  end

  defp google_calendar_tester?(%{email: email}) when is_binary(email) do
    String.downcase(email) in Application.get_env(:mehungry, :google_calendar_testers, [])
  end

  defp google_calendar_tester?(_user), do: false

  @doc "Whether a nutritionist has connected their Google Calendar."
  def google_calendar_connected?(professional_id) do
    not is_nil(get_google_account(professional_id))
  end

  @doc """
  Upsert a nutritionist's Google Calendar connection from an OAuth token
  response map (`"access_token"`, `"refresh_token"`, `"expires_in"`, `"scope"`).
  Preserves an existing `refresh_token` if Google omits one on reconsent.
  """
  def connect_google_calendar(professional_id, token_response) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    existing = get_google_account(professional_id)

    attrs =
      token_response
      |> GoogleAccount.token_attrs(now)
      |> Map.put("professional_id", professional_id)
      |> Map.put("connected_at", (existing && existing.connected_at) || now)

    (existing || %GoogleAccount{})
    |> GoogleAccount.changeset(attrs)
    |> Repo.insert_or_update()
  end

  @doc "Persist updated token/sync columns on a Google account."
  def update_google_account(%GoogleAccount{} = account, attrs) do
    account
    |> GoogleAccount.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Disconnect a nutritionist's Google Calendar — removes the stored tokens and
  their cached busy intervals. Accepted appointments fall back to the manual
  `meeting_url`.
  """
  def disconnect_google_calendar(professional_id) do
    Repo.transaction(fn ->
      Repo.delete_all(from(b in CalendarBusy, where: b.professional_id == ^professional_id))
      Repo.delete_all(from(g in GoogleAccount, where: g.professional_id == ^professional_id))
      :ok
    end)
  end

  @doc """
  Replace a professional's entire cached busy-interval set with `intervals`
  (a list of `%{starts_at, ends_at}` with UTC `DateTime`s). Returns
  `{:ok, count}`.
  """
  def replace_calendar_busy(professional_id, intervals) do
    rows =
      Enum.map(intervals, fn %{starts_at: s, ends_at: e} ->
        CalendarBusy.changeset(%CalendarBusy{}, %{
          professional_id: professional_id,
          starts_at: s,
          ends_at: e
        })
      end)

    Repo.transaction(fn ->
      Repo.delete_all(from(b in CalendarBusy, where: b.professional_id == ^professional_id))
      Enum.each(rows, &Repo.insert!/1)
      length(rows)
    end)
  end

  @doc """
  Cached Google busy intervals for a professional overlapping a datetime window
  (`NaiveDateTime`s, interpreted as UTC). Used by the slot engine and day view.
  """
  def list_calendar_busy(professional_id, from_naive, to_naive) do
    start_dt = to_utc(from_naive)
    end_dt = to_utc(to_naive)

    Repo.all(
      from(b in CalendarBusy,
        where:
          b.professional_id == ^professional_id and
            b.starts_at < ^end_dt and b.ends_at > ^start_dt,
        order_by: [asc: b.starts_at]
      )
    )
  end

  defp to_utc(%NaiveDateTime{} = naive), do: DateTime.from_naive!(naive, "Etc/UTC")
  defp to_utc(%DateTime{} = dt), do: dt

  @doc "Attach the pushed Google event id (and optionally meeting_url) to an appointment."
  def put_appointment_google_event(%Appointment{} = appointment, event_id, meeting_url \\ nil) do
    attrs = %{google_event_id: event_id}
    attrs = if meeting_url, do: Map.put(attrs, :meeting_url, meeting_url), else: attrs

    appointment
    |> Appointment.changeset(attrs)
    |> Repo.update()
  end

  # ── Booking (public request → nutritionist accept) ──────────────────────────────

  @doc """
  A logged-in visitor requests an appointment at `scheduled_at`. Validates the
  slot is actually open (in `available_slots/3`), then inserts a `requested`
  appointment. `opts` may carry `:title` and `:notes`.

  The appointment keeps the hours of the nutritionist's cancellation rule as it
  stands now (D-12). `opts[:expected_cancellation_policy]` is the key of the
  rule the caller showed the client: when the booking will be charged and the
  nutritionist's rule is a different one, nothing is booked and the result is
  `{:error, :cancellation_policy_changed}` — nobody pays under a rule they were
  not shown. A free or request-only booking is never refused for this.
  """
  def request_appointment(professional_id, client_id, %NaiveDateTime{} = scheduled_at, opts \\ []) do
    # A lapsed subscription can't take bookings (from the hub or the API either).
    if Mehungry.Subscriptions.lapsed_nutritionist?(professional_id),
      do: {:error, :not_found},
      else: do_request_appointment(professional_id, client_id, scheduled_at, opts)
  end

  defp do_request_appointment(professional_id, client_id, scheduled_at, opts) do
    scheduled_at = NaiveDateTime.truncate(scheduled_at, :second)
    profile = get_professional_profile(professional_id)
    service = load_bookable_service(professional_id, opts[:professional_service_id])
    # The appointment lasts as long as the booked service (P2-08).
    slot_minutes = service_duration(service, profile)
    ends_at = NaiveDateTime.add(scheduled_at, slot_minutes * 60, :second)

    rule = CancellationPolicy.for_profile(profile)

    cond do
      will_charge?(profile, service, opts) and
          cancellation_rule_differs?(rule, opts[:expected_cancellation_policy]) ->
        {:error, :cancellation_policy_changed}

      slot_open?(professional_id, scheduled_at, slot_minutes) ->
        attrs = %{
          professional_id: professional_id,
          client_id: client_id,
          professional_service_id: service && service.id,
          scheduled_at: scheduled_at,
          ends_at: ends_at,
          title: opts[:title] || (service && service.name) || "Consultation",
          notes: opts[:notes],
          modality: booking_modality(profile, opts[:modality]),
          status: "requested"
        }

        insert_requested_appointment(attrs, rule, profile, service, opts)

      true ->
        {:error, :slot_unavailable}
    end
  end

  defp cancellation_rule_differs?(rule, expected) when is_binary(expected),
    do: expected != rule.key

  defp cancellation_rule_differs?(_rule, _expected), do: false

  # Inserts the request with the cancellation rule's hours copied onto it,
  # then starts the payment (when one is due) or confirms it instantly.
  defp insert_requested_appointment(attrs, rule, profile, service, opts) do
    %{professional_id: professional_id, client_id: client_id} = attrs

    %Appointment{}
    |> Appointment.changeset(attrs)
    |> Appointment.put_cancellation_rule(rule)
    |> Repo.insert()
    |> case do
      # The partial unique index is the final arbiter against a concurrent
      # request that also passed `slot_open?` — surface it as slot_unavailable.
      {:error, %Ecto.Changeset{errors: errors} = changeset} ->
        if Keyword.has_key?(errors, :scheduled_at),
          do: {:error, :slot_unavailable},
          else: {:error, changeset}

      {:ok, appointment} ->
        appointment
        |> maybe_start_payment(profile, service, client_id, opts)
        |> maybe_confirm_instantly(profile, client_id)
        |> tap(fn _ -> broadcast_bookings_changed(professional_id) end)
    end
  end

  # ── A client moves their own appointment (outside review C-5) ──────────────────

  @client_reschedule_limit 2
  @client_reschedule_min_hours 24

  @doc """
  Whether the client may move this appointment themselves: `:ok`, or
  `{:error, reason}` —

    * `:not_reschedulable` — not a pending or confirmed appointment of a
      platform client, or the nutritionist takes no bookings any more;
    * `:too_late` — it starts in less than #{@client_reschedule_min_hours} hours (or has started);
    * `:reschedule_limit_reached` — already moved #{@client_reschedule_limit} times by the client;
    * `:card_payment` — it has an online payment. Declining or expiring a
      request has no refund for a captured payment, so such a session is moved
      by the nutritionist (`update_appointment/2`, no money moves).

  Cheapest checks first: only a future, active appointment costs a query (and
  none for the payment when `:payment` is preloaded).
  """
  def client_reschedule_check(%Appointment{} = appointment) do
    cond do
      appointment.status not in ["requested", "accepted"] or is_nil(appointment.client_id) ->
        {:error, :not_reschedulable}

      NaiveDateTime.diff(appointment.scheduled_at, now()) < @client_reschedule_min_hours * 3600 ->
        {:error, :too_late}

      (appointment.client_reschedule_count || 0) >= @client_reschedule_limit ->
        {:error, :reschedule_limit_reached}

      not is_nil(appointment_payment(appointment)) ->
        {:error, :card_payment}

      Mehungry.Subscriptions.lapsed_nutritionist?(appointment.professional_id) ->
        {:error, :not_reschedulable}

      true ->
        :ok
    end
  end

  defp appointment_payment(%Appointment{payment: %Ecto.Association.NotLoaded{}} = appointment),
    do: get_payment_for_appointment(appointment.id)

  defp appointment_payment(%Appointment{payment: payment}), do: payment

  @doc "Whether the client may move this appointment (see `client_reschedule_check/1`)."
  def client_reschedulable?(%Appointment{} = appointment),
    do: client_reschedule_check(appointment) == :ok

  @doc "How many more times the client may move this appointment."
  def client_reschedules_left(%Appointment{client_reschedule_count: count}),
    do: max(@client_reschedule_limit - (count || 0), 0)

  @doc "How long the appointment lasts, in minutes (its own length, else its service's)."
  def appointment_length_minutes(%Appointment{
        scheduled_at: starts,
        ends_at: %NaiveDateTime{} = ends
      }) do
    max(div(NaiveDateTime.diff(ends, starts), 60), 1)
  end

  def appointment_length_minutes(%Appointment{} = appointment) do
    appointment = Repo.preload(appointment, :service)
    service_duration(appointment.service, get_professional_profile(appointment.professional_id))
  end

  @doc """
  The free times the client can move this appointment to between `from_date`
  and `to_date` — `available_slots/4` for the appointment's own length. Its
  current time is never in the list (it is booked, by this appointment).
  """
  def client_reschedule_slots(%Appointment{} = appointment, from_date, to_date) do
    available_slots(appointment.professional_id, from_date, to_date,
      duration_minutes: appointment_length_minutes(appointment)
    )
  end

  @doc """
  The client moves their own upcoming appointment to `new_at` (UTC), under the
  rules of `client_reschedule_check/1`, to a time that is free for the
  appointment's length.

  A confirmed appointment goes back to `requested` — the nutritionist answers
  the new time, and the 48-hour answer window (`expire_unanswered_requests/1`)
  restarts — unless the client may book instantly, in which case it stays
  confirmed. A pending request stays pending. The old time is free at once.

  The nutritionist is told (notification + email); a still-confirmed move also
  sends the client a fresh invite. Returns `{:ok, appointment}` (payment and
  service preloaded), or `{:error, :not_found}` (not this client's),
  `{:error, :slot_unavailable}`, or a `client_reschedule_check/1` reason.
  """
  def reschedule_appointment_by_client(
        %Appointment{client_id: client_id} = appointment,
        client_id,
        %NaiveDateTime{} = new_at
      )
      when is_integer(client_id) do
    new_at = NaiveDateTime.truncate(new_at, :second)

    Repo.transaction(fn ->
      # Locked, so a double submit can't pass the limit twice.
      locked =
        Repo.one!(from(a in Appointment, where: a.id == ^appointment.id, lock: "FOR UPDATE"))

      with :ok <- client_reschedule_check(locked),
           :ok <- reschedule_target_open(locked, new_at),
           {:ok, updated} <- move_by_client(locked, new_at) do
        {locked.scheduled_at, updated}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, {previous_at, updated}} ->
        # Re-push an already-synced event; it is deleted only on decline/expiry.
        if updated.google_event_id, do: AppointmentCalendarSyncWorker.enqueue(:upsert, updated.id)
        notify_rescheduled_by_client(updated, previous_at)
        broadcast_bookings_changed(updated.professional_id)
        {:ok, Repo.preload(updated, [:payment, :service])}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def reschedule_appointment_by_client(%Appointment{}, _client_id, %NaiveDateTime{}),
    do: {:error, :not_found}

  # The same time is no move (and uses none up).
  defp reschedule_target_open(%Appointment{} = appointment, new_at) do
    if NaiveDateTime.compare(appointment.scheduled_at, new_at) != :eq and
         slot_open?(appointment.professional_id, new_at, appointment_length_minutes(appointment)),
       do: :ok,
       else: {:error, :slot_unavailable}
  end

  defp move_by_client(%Appointment{} = appointment, new_at) do
    appointment
    |> Appointment.changeset(%{
      scheduled_at: new_at,
      status: status_after_client_move(appointment)
    })
    |> Ecto.Changeset.put_change(
      :client_reschedule_count,
      (appointment.client_reschedule_count || 0) + 1
    )
    |> Ecto.Changeset.put_change(:client_rescheduled_at, now())
    |> Ecto.Changeset.put_change(:reminder_sent_at, nil)
    |> Ecto.Changeset.put_change(:note_reminder_sent_at, nil)
    |> Repo.update()
    |> case do
      {:ok, updated} ->
        {:ok, updated}

      # The partial unique index is the final arbiter against a concurrent booking.
      {:error, %Ecto.Changeset{errors: errors}} ->
        if Keyword.has_key?(errors, :scheduled_at),
          do: {:error, :slot_unavailable},
          else: {:error, :not_reschedulable}
    end
  end

  # A confirmed appointment stays confirmed only for a client who may book
  # instantly; a pending request never confirms itself by being moved.
  defp status_after_client_move(%Appointment{status: "accepted"} = appointment) do
    profile = get_professional_profile(appointment.professional_id)
    if instant_booking?(profile, appointment.client_id), do: "accepted", else: "requested"
  end

  defp status_after_client_move(%Appointment{}), do: "requested"

  @doc """
  Whether a move by the client would leave this appointment confirmed (it is
  confirmed and the client may book instantly) — else the nutritionist has to
  accept the new time.
  """
  def client_move_stays_confirmed?(%Appointment{} = appointment),
    do: status_after_client_move(appointment) == "accepted"

  defp notify_rescheduled_by_client(%Appointment{} = appointment, previous_at) do
    previous_iso = NaiveDateTime.to_iso8601(previous_at)

    Mehungry.Notifications.emit(appointment.professional_id, "appointment_rescheduled",
      actor_id: appointment.client_id,
      subject_type: "appointment",
      subject_id: appointment.id,
      data:
        appointment_notification_data(appointment, "professional", %{
          "previous_scheduled_at" => previous_iso <> "Z"
        })
    )

    client = Accounts.get_user!(appointment.client_id)

    AppointmentMailerWorker.enqueue("rescheduled_by_client", appointment.id, %{
      client_name: client.name || client.email,
      previous_at: previous_iso,
      cta_url: Mehungry.AppLinks.site_url("/nutritionist/appointments")
    })

    # Still confirmed (instant booking): the client gets a fresh invite.
    if appointment.status == "accepted" do
      AppointmentMailerWorker.enqueue("accepted", appointment.id, %{
        cta_url: Mehungry.AppLinks.site_url("/my-nutritionist")
      })
    end

    :ok
  end

  @doc """
  PubSub topic a nutritionist's open schedule listens on for bookings made by
  clients (`{:bookings_changed, professional_id}`), so a new request or an
  instant booking shows without a reload.
  """
  def bookings_topic(professional_id), do: "professional_bookings:#{professional_id}"

  def broadcast_bookings_changed(professional_id),
    do:
      Phoenix.PubSub.broadcast(
        Mehungry.PubSub,
        bookings_topic(professional_id),
        {:bookings_changed, professional_id}
      )

  # Instant booking (worklist Phase 4, 7): when the nutritionist allows it, a
  # returning client's booking that needs no payment is accepted at once —
  # the same acceptance as the nutritionist's own (Google push included).
  # A paid booking still waits for the card hold and the nutritionist.
  defp maybe_confirm_instantly({:ok, %Appointment{} = appointment}, profile, client_id) do
    if instant_booking?(profile, client_id) do
      case do_accept(appointment, []) do
        {:ok, accepted} -> {:ok, accepted}
        _ -> {:ok, appointment}
      end
    else
      {:ok, appointment}
    end
  end

  defp maybe_confirm_instantly(other, _profile, _client_id), do: other

  defp instant_booking?(
         %ProfessionalProfile{instant_booking_returning: true} = profile,
         client_id
       )
       when is_integer(client_id),
       do: returning_client?(profile.user_id, client_id)

  defp instant_booking?(_profile, _client_id), do: false

  @doc """
  Whether `client_id` is a returning client of the nutritionist: already their
  client (an assignment), or someone they have met before (an accepted
  appointment that has already started).
  """
  def returning_client?(professional_id, client_id) do
    now = NaiveDateTime.utc_now()

    Repo.exists?(
      from(a in TutorClientAssignment,
        where: a.professional_id == ^professional_id and a.client_id == ^client_id
      )
    ) or
      Repo.exists?(
        from(a in Appointment,
          where:
            a.professional_id == ^professional_id and a.client_id == ^client_id and
              a.status == "accepted" and a.scheduled_at < ^now
        )
      )
  end

  @doc """
  The modality a booking gets: the one the client asked for when the
  nutritionist offers it, else the only one they offer (online-only practices
  get "online"), else "in_person".
  """
  def booking_modality(profile, requested) do
    offered = offered_modalities(profile)
    if requested in offered, do: requested, else: hd(offered)
  end

  @doc "A nutritionist's office address with the city, for in-person invites; nil when unset."
  def office_address(nil), do: nil

  def office_address(professional_id) do
    case get_professional_profile(professional_id) do
      %ProfessionalProfile{office_address: address, city: city} when is_binary(address) ->
        [address, city] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq() |> Enum.join(", ")

      _ ->
        nil
    end
  end

  @doc "The modalities a nutritionist offers, in display order (never empty)."
  def offered_modalities(profile) do
    case [
           profile && profile.consults_in_person != false && "in_person",
           profile && profile.consults_online == true && "online"
         ]
         |> Enum.filter(& &1) do
      [] -> ["in_person"]
      offered -> offered
    end
  end

  # Only accept an offered (active) service that belongs to this professional;
  # nil otherwise — a hidden service or a switched-off intro can't be booked.
  defp load_bookable_service(_professional_id, nil), do: nil

  defp load_bookable_service(professional_id, service_id) do
    case get_service_for_professional(professional_id, service_id) do
      %ProfessionalService{active: true} = service -> service
      _ -> nil
    end
  end

  # When the profile is payable, the chosen service is paid (price > 0), the
  # flag is on, and the caller wired success/cancel URLs: create the payment
  # record + a manual-capture Checkout Session and hand back the redirect URL so
  # the caller can send the client to Stripe. A free intro / £0 service, a
  # non-payable profile, or the flag being off → request-only (`{:ok, appt}`).
  #
  # SHADOWED: while `:consultation_payments_enabled` is false the whole charge
  # flow is skipped and every booking is request-only.
  defp maybe_start_payment(appointment, profile, service, client_id, opts) do
    success_url = opts[:success_url]
    cancel_url = opts[:cancel_url]

    if will_charge?(profile, service, opts) do
      amount = service.price_cents
      currency = service.currency || "eur"
      fee = platform_fee_cents(amount)
      vat = fee_vat_cents(fee, profile)
      client = client_id && Repo.get(User, client_id)

      {:ok, _payment} =
        create_appointment_payment(%{
          appointment_id: appointment.id,
          professional_id: profile.user_id,
          client_id: client_id,
          professional_service_id: service.id,
          amount_cents: amount,
          currency: currency,
          platform_fee_cents: fee,
          fee_vat_cents: vat,
          stripe_account_id: profile.stripe_connect_account_id,
          status: "pending"
        })

      checkout_opts = [
        appointment_id: appointment.id,
        destination_account: profile.stripe_connect_account_id,
        customer_email: client && client.email,
        amount_cents: amount,
        currency: currency,
        application_fee_cents: fee,
        product_name: appointment.title,
        success_url: success_url,
        cancel_url: cancel_url
      ]

      case payment_client().create_consultation_checkout(checkout_opts) do
        {:ok, %{url: url, session_id: session_id}} ->
          update_appointment_payment(get_payment_for_appointment(appointment.id), %{
            stripe_checkout_session_id: session_id
          })

          {:ok, appointment, url}

        {:error, reason} ->
          {:error, {:payment_setup_failed, reason}}
      end
    else
      {:ok, appointment}
    end
  end

  # Whether this booking takes a card payment — the one condition shared by the
  # charge itself and the displayed-cancellation-rule guard (D-12).
  defp will_charge?(profile, service, opts) do
    consultation_payments_enabled?() and ProfessionalProfile.payable?(profile) and
      chargeable_service?(service) and is_binary(opts[:success_url]) and
      is_binary(opts[:cancel_url])
  end

  defp chargeable_service?(%ProfessionalService{kind: "intro"}), do: false

  defp chargeable_service?(%ProfessionalService{price_cents: cents})
       when is_integer(cents) and cents > 0,
       do: true

  defp chargeable_service?(_), do: false

  defp slot_open?(professional_id, scheduled_at, duration_minutes) do
    # scheduled_at is UTC; the local availability date that produced it can be the
    # UTC date ±1 (offset near midnight), so widen the regenerated range.
    date = NaiveDateTime.to_date(scheduled_at)

    professional_id
    # Accept any free start on the 15-minute grid where the service fits, not
    # only the starts the profile offered: a client (e.g. an older mobile build)
    # may have listed times for another length than the service it books.
    |> available_slots(Date.add(date, -1), Date.add(date, 1),
      duration_minutes: duration_minutes,
      step_minutes: 15
    )
    |> Enum.any?(&(NaiveDateTime.compare(&1, scheduled_at) == :eq))
  end

  @doc """
  Nutritionist accepts a requested appointment (optionally attaching a
  `:meeting_url`). If the booking was paid, the authorized card hold is
  **captured** first — acceptance only proceeds if capture succeeds, so an
  expired/failed hold can't be accepted. Returns `{:ok, appointment}` with
  professional+client preloaded so callers can notify.
  """
  def accept_appointment(%Appointment{} = appointment, opts \\ []) do
    case get_payment_for_appointment(appointment.id) do
      nil ->
        do_accept(appointment, opts)

      %AppointmentPayment{status: "paid"} ->
        # Already captured (e.g. a retry after a transient error) — just accept.
        do_accept(appointment, opts)

      %AppointmentPayment{status: "authorized"} = payment ->
        case payment_client().capture_payment_intent(payment.stripe_payment_intent_id) do
          {:ok, %{charge_id: charge_id}} ->
            mark_payment_paid(payment, charge_id)
            do_accept(appointment, opts)

          {:error, reason} ->
            {:error, {:capture_failed, reason}}
        end

      %AppointmentPayment{} ->
        {:error, :payment_not_authorized}
    end
  end

  defp do_accept(%Appointment{} = appointment, opts) do
    attrs = %{status: "accepted"}

    attrs =
      if opts[:meeting_url], do: Map.put(attrs, :meeting_url, opts[:meeting_url]), else: attrs

    appointment
    |> Appointment.status_changeset(attrs)
    |> Repo.update()
    |> case do
      {:ok, updated} ->
        # Push to the nutritionist's Google Calendar (best-effort, off-cycle).
        AppointmentCalendarSyncWorker.enqueue(:upsert, updated.id)
        {:ok, Repo.preload(updated, [:professional, :client])}

      error ->
        error
    end
  end

  @doc """
  Nutritionist declines a request. Any authorized card hold is released (the
  client is never charged).
  """
  def decline_appointment(%Appointment{} = appointment) do
    release_hold_if_authorized(appointment)

    appointment
    |> Appointment.status_changeset(%{status: "declined"})
    |> Repo.update()
    |> tap_calendar_delete()
  end

  # Remove the pushed Google event when an appointment is declined/cancelled.
  defp tap_calendar_delete({:ok, appointment} = result) do
    if appointment.google_event_id,
      do: AppointmentCalendarSyncWorker.enqueue(:delete, appointment.id)

    result
  end

  defp tap_calendar_delete(result), do: result

  @doc """
  Cancel an appointment. Money handling depends on state and timing (owner
  refund policy 2026-11-02):

    * an uncaptured hold (before acceptance) is released — no charge;
    * a captured payment (after acceptance) is refunded per the booking's own
      cancellation rule (`CancellationPolicy.for_appointment/1`, D-12 — the
      hours stored on the appointment when it was booked, else the platform
      rule 24h / 4h): the rule's first limit or more before the slot → refund
      of everything except our platform fee (owner decision 2026-12-12: Stripe
      keeps its processing fee on a refund, so a full refund was a loss);
      its second limit or more (but under the first) → 50% refund (capped at
      amount − fee); under the second limit → no refund.
  """
  def cancel_appointment(%Appointment{} = appointment) do
    money =
      case get_payment_for_appointment(appointment.id) do
        %AppointmentPayment{status: "authorized"} ->
          release_hold_if_authorized(appointment)
          :ok

        %AppointmentPayment{status: "paid"} = payment ->
          apply_cancellation_refund(appointment, payment)

        _ ->
          :ok
      end

    # A refund Stripe refused leaves the booking in place (`{:error,
    # :refund_failed}`) so the client can try again — never "cancelled" with the
    # money still taken and a refund promised on screen.
    with :ok <- money do
      appointment
      |> Appointment.status_changeset(%{status: "cancelled"})
      |> Repo.update()
      |> tap_calendar_delete()
      |> tap_notify_client_cancelled()
    end
  end

  # Tell the nutritionist (inbox + phone push; the web calendar lists unread
  # ones under "Needs you") — otherwise a client cancellation only shows up
  # when they happen to open that day on the calendar.
  defp tap_notify_client_cancelled({:ok, %Appointment{client_id: client_id} = appt} = result)
       when is_integer(client_id) do
    Mehungry.Notifications.emit(appt.professional_id, "appointment_cancelled",
      actor_id: client_id,
      subject_type: "appointment",
      subject_id: appt.id,
      data: appointment_notification_data(appt, "professional")
    )

    result
  end

  defp tap_notify_client_cancelled(result), do: result

  @doc """
  Nutritionist marks an appointment as a no-show (the client did not attend).

  Only an **accepted** session that has **already started** (`scheduled_at` not
  in the future, UTC) can be marked: a future one returns `{:error, :not_started}`,
  any other status `{:error, :not_accepted}`.

  It is a status change and nothing else: a card payment captured on acceptance
  is **not refunded** (no Stripe call, the `professional_payments` row stays
  `paid`), no email or notification is sent, and the Google Calendar event is
  left in place. `undo_no_show/1` reverses it.
  """
  def mark_no_show(%Appointment{status: "accepted", scheduled_at: at} = appointment) do
    if NaiveDateTime.compare(at, NaiveDateTime.utc_now()) == :gt do
      {:error, :not_started}
    else
      appointment
      |> Appointment.status_changeset(%{status: "no_show"})
      |> Repo.update()
    end
  end

  def mark_no_show(%Appointment{}), do: {:error, :not_accepted}

  @doc """
  Puts a no-show back to **accepted** (a mis-click). Nothing is sent and no
  money moves. `{:error, :not_no_show}` for any other status; `{:error,
  changeset}` when another active session has taken the same time since.
  """
  def undo_no_show(%Appointment{status: "no_show"} = appointment) do
    appointment
    |> Appointment.status_changeset(%{status: "accepted"})
    |> Repo.update()
  end

  def undo_no_show(%Appointment{}), do: {:error, :not_no_show}

  @doc """
  **Nutritionist-initiated** cancellation. Unlike a client cancellation (tiered),
  the client is **always fully refunded** — they are never penalised for the
  nutritionist calling it off. An uncaptured hold is released; a captured payment
  is fully refunded, but our platform fee is **not** returned to the nutritionist
  (they bear it — see `nutritionist_cancellation_fee_cents/1`).
  """
  def cancel_appointment_by_professional(%Appointment{} = appointment) do
    money =
      case get_payment_for_appointment(appointment.id) do
        %AppointmentPayment{status: "authorized"} ->
          release_hold_if_authorized(appointment)
          :ok

        %AppointmentPayment{status: "paid"} = payment ->
          refund_payment_full(payment)

        _ ->
          :ok
      end

    # Same as a client cancel: a failed refund keeps the appointment (and the
    # "you've been fully refunded" email) from going out.
    with :ok <- money do
      appointment
      |> Appointment.status_changeset(%{status: "cancelled"})
      |> Repo.update()
      |> tap_calendar_delete()
    end
  end

  @doc """
  What a **nutritionist** cancellation of this appointment would cost them (in
  cents): our platform fee on a captured payment, which is kept when the client
  is refunded in full. 0 when nothing has been captured (a hold is just released).
  """
  def nutritionist_cancellation_fee_cents(
        %Appointment{payment: %Ecto.Association.NotLoaded{}} = appointment
      ),
      do: cancellation_fee(get_payment_for_appointment(appointment.id))

  # A preloaded payment (nil when there is none) is used as it is.
  def nutritionist_cancellation_fee_cents(%Appointment{payment: payment}),
    do: cancellation_fee(payment)

  defp cancellation_fee(%AppointmentPayment{status: "paid", platform_fee_cents: fee}), do: fee
  defp cancellation_fee(_payment), do: 0

  @doc """
  What a **client** cancellation would refund right now (in cents), per the
  booking's rule — for showing the consequence before they confirm. An
  uncaptured hold is fully released (nothing was charged); a captured payment
  follows the booking's own cancellation rule (D-12): everything except our
  platform fee / half / none.
  """
  def client_cancellation_refund_cents(%Appointment{} = appointment) do
    case get_payment_for_appointment(appointment.id) do
      %AppointmentPayment{status: "authorized", amount_cents: amount} ->
        amount

      %AppointmentPayment{status: "paid"} = payment ->
        client_refund_cents(appointment, payment)

      _ ->
        0
    end
  end

  # The tiered client refund on a captured payment, per the booking's rule
  # (the hours stored on the appointment, else the platform rule). The platform
  # fee is never returned: Stripe keeps its processing fee on a refund and bills
  # it to the platform, so returning our fee would make every cancellation a
  # loss. The 50% tier is capped at `amount - fee` so the nutritionist never
  # ends up paying for a client's late cancellation on a tiny booking.
  defp client_refund_cents(appointment, %AppointmentPayment{} = payment) do
    CancellationPolicy.refund_cents(
      CancellationPolicy.for_appointment(appointment),
      payment.amount_cents,
      payment.platform_fee_cents,
      appointment.scheduled_at,
      NaiveDateTime.utc_now()
    )
  end

  @doc "The cancellation rule a nutritionist's profile offers now (D-12)."
  defdelegate cancellation_policy_for_profile(profile), to: CancellationPolicy, as: :for_profile

  @doc "The cancellation rule a booking was made under (D-12)."
  defdelegate cancellation_policy_for_appointment(appointment),
    to: CancellationPolicy,
    as: :for_appointment

  # ── Consultation Payments ───────────────────────────────────────────────────

  @doc """
  Our platform commission (in cents) for a booking amount: 5% plus a fixed
  €0.50 (`:platform_fee_bps` + `:platform_fee_fixed_cents`), never more than the
  amount itself. The fixed part exists because Stripe's own processing fee
  (€0.25 + 1.5% on EEA cards) is billed to the platform on these destination
  charges, so a bare 5% loses money on small bookings.
  """
  def platform_fee_cents(amount_cents) when is_integer(amount_cents) do
    fee = round(amount_cents * platform_fee_bps() / 10_000) + platform_fee_fixed_cents()
    min(fee, amount_cents)
  end

  @doc """
  The VAT slice *contained within* our VAT-inclusive platform fee (owner
  decision 2026-11-02, build-plan §4.4). Domestic (Greek) default:
  `fee - round(fee / 1.24)`. Jurisdiction is not yet modelled, so this is
  best-effort — other-EU reverse-charge accounts should be 0; refine when the
  nutritionist's country is captured on the profile.
  """
  def fee_vat_cents(fee_cents, _profile \\ nil) when is_integer(fee_cents) do
    rate_bps = platform_fee_vat_bps()
    net = round(fee_cents * 10_000 / (10_000 + rate_bps))
    fee_cents - net
  end

  def create_appointment_payment(attrs) do
    %AppointmentPayment{}
    |> AppointmentPayment.changeset(attrs)
    |> Repo.insert()
  end

  def update_appointment_payment(%AppointmentPayment{} = payment, attrs) do
    payment
    |> AppointmentPayment.changeset(attrs)
    |> Repo.update()
  end

  def get_payment_for_appointment(appointment_id) do
    Repo.get_by(AppointmentPayment, appointment_id: appointment_id)
  end

  def get_payment_by_session(session_id) do
    Repo.get_by(AppointmentPayment, stripe_checkout_session_id: session_id)
  end

  def get_payment_by_intent(payment_intent_id) do
    Repo.get_by(AppointmentPayment, stripe_payment_intent_id: payment_intent_id)
  end

  @doc "Webhook: Checkout completed — the card is authorized (held)."
  def mark_payment_authorized(session_id, payment_intent_id) do
    case get_payment_by_session(session_id) do
      nil ->
        {:error, :not_found}

      payment ->
        update_appointment_payment(payment, %{
          status: "authorized",
          stripe_payment_intent_id: payment_intent_id,
          authorized_at: now()
        })
    end
  end

  @doc "Webhook: the client abandoned Checkout — drop the pending payment."
  def expire_payment_session(session_id) do
    case get_payment_by_session(session_id) do
      nil -> {:error, :not_found}
      payment -> update_appointment_payment(payment, %{status: "canceled", canceled_at: now()})
    end
  end

  def mark_payment_canceled_by_intent(payment_intent_id) do
    case get_payment_by_intent(payment_intent_id) do
      nil -> {:error, :not_found}
      payment -> mark_payment_canceled(payment)
    end
  end

  def mark_payment_failed(payment_intent_id, reason) do
    case get_payment_by_intent(payment_intent_id) do
      nil ->
        {:error, :not_found}

      payment ->
        update_appointment_payment(payment, %{status: "failed", failure_reason: reason})
    end
  end

  @doc "Webhook: a refund landed — record full or partial."
  def mark_payment_refunded(payment_intent_id, refunded_amount, total_amount) do
    case get_payment_by_intent(payment_intent_id) do
      nil ->
        {:error, :not_found}

      payment ->
        status = if refunded_amount >= total_amount, do: "refunded", else: "partially_refunded"

        update_appointment_payment(payment, %{
          status: status,
          refunded_amount_cents: refunded_amount,
          refunded_at: now()
        })
    end
  end

  @doc "Webhook: a dispute/chargeback was opened — flag the ledger row (we are liable)."
  def record_payment_dispute(%{"charge" => charge_id}) when is_binary(charge_id) do
    case Repo.get_by(AppointmentPayment, stripe_charge_id: charge_id) do
      nil -> {:error, :not_found}
      payment -> update_appointment_payment(payment, %{status: "disputed", disputed_at: now()})
    end
  end

  def record_payment_dispute(_), do: {:error, :not_found}

  @doc """
  Webhook: the nutritionist disconnected their Stripe account — clear the stored
  account id and mark them no longer chargeable.
  """
  def clear_stripe_connection(account_id) when is_binary(account_id) do
    case get_profile_by_stripe_account(account_id) do
      nil ->
        {:error, :not_found}

      profile ->
        update_professional_stripe(profile, %{
          stripe_connect_account_id: nil,
          stripe_charges_enabled: false
        })
    end
  end

  def mark_payment_paid(%AppointmentPayment{} = payment, charge_id) do
    result =
      update_appointment_payment(payment, %{
        status: "paid",
        stripe_charge_id: charge_id,
        captured_at: now()
      })

    # A captured package booking opens the client's package (C-4). Best effort:
    # it never changes what the capture returns.
    with {:ok, _paid} <- result,
         do: ClientPackages.open_for_appointment_safely(payment.appointment_id)

    result
  end

  def mark_payment_canceled(%AppointmentPayment{} = payment) do
    update_appointment_payment(payment, %{status: "canceled", canceled_at: now()})
  end

  def mark_payment_refunded_full(%AppointmentPayment{} = payment) do
    update_appointment_payment(payment, %{
      status: "refunded",
      refunded_amount_cents: payment.amount_cents,
      refunded_at: now()
    })
  end

  defp mark_payment_partially_refunded(%AppointmentPayment{} = payment, amount) do
    update_appointment_payment(payment, %{
      status: "partially_refunded",
      refunded_amount_cents: amount,
      refunded_at: now()
    })
  end

  # Tiered client-cancellation refund on a captured booking (see cancel_appointment):
  # a partial refund of everything but our fee or of half, per the booking's
  # rule, our fee kept in both. Stripe reverses the nutritionist's transfer in proportion,
  # which works out exact because a destination charge transfers the full amount
  # and takes our fee back as a separate application fee.
  defp apply_cancellation_refund(%Appointment{} = appointment, %AppointmentPayment{} = payment) do
    case client_refund_cents(appointment, payment) do
      0 -> :ok
      amount -> refund_payment_partial(payment, amount)
    end
  end

  defp release_hold_if_authorized(%Appointment{} = appointment) do
    case get_payment_for_appointment(appointment.id) do
      %AppointmentPayment{status: "authorized", stripe_payment_intent_id: pi} = payment
      when is_binary(pi) ->
        payment_client().cancel_payment_intent(pi)
        mark_payment_canceled(payment)

      _ ->
        :ok
    end
  end

  # Nutritionist-initiated: the client gets everything back, but our fee is not
  # returned to the nutritionist (`refund_application_fee: false`) — Stripe has
  # already billed us its processing fee and keeps it on a refund, so the
  # nutritionist who called the session off bears that cost, not the platform.
  defp refund_payment_full(%AppointmentPayment{stripe_payment_intent_id: pi} = payment)
       when is_binary(pi) do
    case payment_client().refund_payment(pi, refund_application_fee: false) do
      {:ok, _} ->
        mark_payment_refunded_full(payment)
        :ok

      {:error, reason} ->
        Logger.error("Consultation refund failed for #{pi}: #{inspect(reason)}")
        {:error, :refund_failed}
    end
  end

  defp refund_payment_full(_), do: :ok

  # Refund part of the gross; Stripe reverses the transfer proportionally, and we
  # keep our commission (refund_application_fee stays false for partials in
  # StripeHandler.refund_payment/2).
  defp refund_payment_partial(%AppointmentPayment{stripe_payment_intent_id: pi} = payment, amount)
       when is_binary(pi) do
    case payment_client().refund_payment(pi, amount_cents: amount, refund_application_fee: false) do
      {:ok, _} ->
        mark_payment_partially_refunded(payment, amount)
        :ok

      {:error, reason} ->
        Logger.error("Consultation refund failed for #{pi}: #{inspect(reason)}")
        {:error, :refund_failed}
    end
  end

  defp refund_payment_partial(_payment, _amount), do: :ok

  # ── Analytics (Earnings & pipeline) ─────────────────────────────────────────────
  #
  # All aggregation happens in SQL (GROUP BY / sum); the only rows loaded are one
  # page of the per-payment list (`list_payments/3`) or a capped CSV export. Net earned is always the single shared formula
  # `amount_cents - platform_fee_cents - refunded_amount_cents` over rows the
  # nutritionist actually keeps money on (`paid` + `partially_refunded`), matching
  # `AppointmentPayment.net_cents/1`, plus fully `refunded` rows — since
  # 2026-12-12 our fee is never returned on a refund, so a booking the
  # nutritionist cancelled shows as minus the fee they paid. A `date_range` is `:all` or a
  # `{start_ndt, end_ndt}` NaiveDateTime tuple, applied on `captured_at`
  # (coalescing to `inserted_at` for safety). See
  # docs/features/professionals/analytics.md.

  @earning_statuses ~w(paid partially_refunded)

  @doc "Sum of captured earnings for a nutritionist, net of our fee + refunds, in cents."
  def professional_net_earnings_cents(professional_user_id),
    do: net_earnings_cents(professional_user_id, :all)

  @doc """
  Net earnings (cents) within an optional date range: Stripe captures (after
  our fee and refunds) plus payments taken at the practice (6-F).
  """
  def net_earnings_cents(professional_user_id, date_range \\ :all) do
    from(r in subquery(earning_rows(professional_user_id)),
      select: coalesce(sum(r.net), 0)
    )
    |> subquery_range(date_range)
    |> Repo.one()
  end

  # One row per earning, whatever the source (6-F): a kept Stripe payment (net of
  # fee and refunds, dated at capture) or a payment recorded at the practice
  # (its amount, dated when recorded). `client_key` tells clients apart for
  # new-vs-returning, an external (no account) client by name.
  #
  # The scope is `{:professional, id}` (everything a nutritionist earned) or
  # `{:client, id}` (everything a client paid, to any nutritionist). The other
  # columns describe the row for the per-payment list (C-2); every literal is a
  # typed fragment so both halves of the union agree on column types.
  defp earning_rows(professional_user_id) when is_integer(professional_user_id),
    do: earning_rows({:professional, professional_user_id})

  defp earning_rows({scope, id}) when scope in [:professional, :client] do
    stripe =
      from(p in AppointmentPayment,
        where: p.status in @earning_statuses or p.status == "refunded",
        select: %{
          net: p.amount_cents - p.platform_fee_cents - p.refunded_amount_cents,
          ts: coalesce(p.captured_at, p.inserted_at),
          service_id: p.professional_service_id,
          client_key: fragment("?::text", p.client_id),
          appointment_id: p.appointment_id,
          row_id: p.id,
          source: fragment("'online'::text"),
          gross: fragment("?::bigint", p.amount_cents),
          fee: fragment("?::bigint", p.platform_fee_cents),
          refunded: fragment("?::bigint", p.refunded_amount_cents),
          status: fragment("?::text", p.status),
          method: fragment("'online'::text"),
          currency: fragment("?::text", p.currency),
          client_id: p.client_id,
          professional_id: p.professional_id,
          external_client_name: fragment("NULL::text")
        }
      )

    practice =
      from(a in Appointment,
        where: not is_nil(a.practice_paid_at) and a.practice_amount_cents > 0,
        select: %{
          net: a.practice_amount_cents,
          ts: a.practice_paid_at,
          service_id: a.professional_service_id,
          client_key:
            fragment(
              "coalesce(?::text, 'ext:' || coalesce(?, ''))",
              a.client_id,
              a.external_client_name
            ),
          appointment_id: a.id,
          row_id: a.id,
          source: fragment("'practice'::text"),
          gross: fragment("?::bigint", a.practice_amount_cents),
          fee: fragment("0::bigint"),
          refunded: fragment("0::bigint"),
          status: fragment("'paid'::text"),
          method: fragment("?::text", a.practice_payment_method),
          currency: fragment("'eur'::text"),
          client_id: a.client_id,
          professional_id: a.professional_id,
          external_client_name: fragment("?::text", a.external_client_name)
        }
      )

    {stripe, practice} =
      case scope do
        :professional ->
          {where(stripe, [p], p.professional_id == ^id),
           where(practice, [a], a.professional_id == ^id)}

        :client ->
          {where(stripe, [p], p.client_id == ^id), where(practice, [a], a.client_id == ^id)}
      end

    union_all(stripe, ^practice)
  end

  @doc "The most payments one CSV export holds (C-3)."
  def payment_export_cap, do: 10_000

  @doc """
  The payments behind "Net earned", one row each, newest first (C-2): kept and
  refunded online payments, and payments recorded at the practice. Exactly the
  rows `net_earnings_cents/2` adds up, so the list and the total always agree.

  `date_range` is `:all` or `{start_ndt, end_ndt}` (UTC) on the payment time —
  capture for an online payment, the moment it was recorded for a practice one
  (`session_at` carries the session itself). Options: `:limit` (25), `:offset`
  (0); `:client_id` keeps one client's payments, and `:before` — a
  `{ts, row_id, source}` of a row already listed — keeps the rows after it in
  this order (both for the client timeline, D-10). Rows are plain maps;
  `client` / `service` are nil when deleted.
  """
  def list_payments(professional_user_id, date_range \\ :all, opts \\ []) do
    limit = Keyword.get(opts, :limit, 25)
    offset = Keyword.get(opts, :offset, 0)

    rows =
      {:professional, professional_user_id}
      |> earning_rows()
      |> subquery()
      |> payments_of_client(Keyword.get(opts, :client_id))
      |> payments_before(Keyword.get(opts, :before))

    from(r in rows,
      left_join: s in ProfessionalService,
      on: s.id == r.service_id,
      left_join: u in User,
      on: u.id == r.client_id,
      left_join: a in Appointment,
      on: a.id == r.appointment_id,
      order_by: [desc: r.ts, desc: r.row_id, asc: r.source],
      limit: ^limit,
      offset: ^offset,
      select: %{
        row_id: r.row_id,
        ts: r.ts,
        session_at: a.scheduled_at,
        appointment_id: r.appointment_id,
        source: r.source,
        method: r.method,
        status: r.status,
        currency: r.currency,
        gross_cents: r.gross,
        fee_cents: r.fee,
        refunded_cents: r.refunded,
        net_cents: r.net,
        service_id: s.id,
        service_name: s.name,
        service_kind: s.kind,
        client_id: u.id,
        client_name: u.name,
        client_email: u.email,
        external_client_name: r.external_client_name
      }
    )
    |> subquery_range(date_range)
    |> Repo.all()
    |> Enum.map(fn row ->
      %{
        id: "#{row.source}-#{row.row_id}",
        ts: row.ts,
        session_at: row.session_at,
        appointment_id: row.appointment_id,
        source: row.source,
        method: row.method,
        status: row.status,
        currency: row.currency,
        gross_cents: row.gross_cents,
        fee_cents: row.fee_cents,
        refunded_cents: row.refunded_cents,
        net_cents: row.net_cents,
        service: payment_service(row),
        client:
          row.client_id &&
            %{id: row.client_id, name: row.client_name, email: row.client_email},
        external_client_name: row.external_client_name
      }
    end)
  end

  defp payments_of_client(rows, nil), do: from(r in rows)
  defp payments_of_client(rows, client_id), do: from(r in rows, where: r.client_id == ^client_id)

  # Exclusive, in the list's own order (`ts desc, row_id desc, source asc`).
  defp payments_before(query, {ts, row_id, source}) do
    where(
      query,
      [r],
      r.ts < ^ts or
        (r.ts == ^ts and
           (r.row_id < ^row_id or (r.row_id == ^row_id and r.source > ^source)))
    )
  end

  defp payments_before(query, _none), do: query

  @doc """
  What a client has paid, to any nutritionist, newest first (C-2): online
  payments and payments their nutritionist recorded at the practice. Never the
  platform fee or the nutritionist's net — those are the nutritionist's own
  figures. Options: `:limit` (10), `:offset` (0).
  """
  def list_client_payments(client_user_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 10)
    offset = Keyword.get(opts, :offset, 0)

    from(r in subquery(earning_rows({:client, client_user_id})),
      left_join: s in ProfessionalService,
      on: s.id == r.service_id,
      left_join: a in Appointment,
      on: a.id == r.appointment_id,
      order_by: [desc: r.ts, desc: r.row_id, asc: r.source],
      limit: ^limit,
      offset: ^offset,
      select: %{
        row_id: r.row_id,
        ts: r.ts,
        session_at: a.scheduled_at,
        source: r.source,
        method: r.method,
        status: r.status,
        currency: r.currency,
        gross_cents: r.gross,
        refunded_cents: r.refunded,
        professional_id: r.professional_id,
        service_id: s.id,
        service_name: s.name,
        service_kind: s.kind
      }
    )
    |> Repo.all()
    |> Enum.map(fn row ->
      %{
        id: "#{row.source}-#{row.row_id}",
        ts: row.ts,
        session_at: row.session_at,
        source: row.source,
        method: row.method,
        status: row.status,
        currency: row.currency,
        gross_cents: row.gross_cents,
        refunded_cents: row.refunded_cents,
        professional_id: row.professional_id,
        service: payment_service(row)
      }
    end)
  end

  defp payment_service(%{service_id: nil}), do: nil
  defp payment_service(%{service_name: name, service_kind: kind}), do: %{name: name, kind: kind}

  @doc "Gross value of authorized-but-uncaptured holds (money in flight), in cents."
  def in_flight_cents(professional_user_id) do
    from(p in AppointmentPayment,
      where: p.professional_id == ^professional_user_id and p.status == "authorized",
      select: coalesce(sum(p.amount_cents), 0)
    )
    |> Repo.one()
  end

  @doc "Count of pending (status `requested`) appointment requests awaiting accept/decline."
  def count_pending_requests(professional_user_id) do
    from(a in Appointment,
      where: a.professional_id == ^professional_user_id and a.status == "requested",
      select: count(a.id)
    )
    |> Repo.one()
  end

  @doc """
  Net captured earnings (cents) grouped by period (`:week`, `:month`, `:day`) for
  the revenue-over-time chart. Returns `[%{period: NaiveDateTime, net_cents: int}]`
  ordered ascending. Buckets are cut on the wall clock of `tz` (an IANA name,
  the practice timezone; UTC by default), so a payment late on the 30th UTC
  that is already the 1st at the practice lands on the 1st.
  """
  def revenue_per_period(
        professional_user_id,
        date_range \\ :all,
        granularity \\ :week,
        tz \\ "Etc/UTC"
      ) do
    trunc = to_string(granularity)

    from(r in subquery(earning_rows(professional_user_id)),
      group_by: selected_as(:period),
      order_by: selected_as(:period),
      select: %{
        period:
          selected_as(
            fragment(
              "date_trunc(?, (? AT TIME ZONE 'UTC') AT TIME ZONE ?::text)",
              ^trunc,
              r.ts,
              ^tz
            ),
            :period
          ),
        net_cents: coalesce(sum(r.net), 0)
      }
    )
    |> subquery_range(date_range)
    |> Repo.all()
  end

  @doc """
  Count of `accepted` appointments grouped by ISO week over the last `weeks`
  weeks. Returns `[%{period: NaiveDateTime, count: int}]` ordered ascending.
  """
  def appointments_per_week(professional_user_id, weeks \\ 8) do
    since = NaiveDateTime.add(now(), -weeks * 7 * 24 * 3600, :second)

    from(a in Appointment,
      where:
        a.professional_id == ^professional_user_id and a.status == "accepted" and
          a.scheduled_at >= ^since,
      group_by: fragment("date_trunc('week', ?)", a.scheduled_at),
      order_by: fragment("date_trunc('week', ?)", a.scheduled_at),
      select: %{period: fragment("date_trunc('week', ?)", a.scheduled_at), count: count(a.id)}
    )
    |> Repo.all()
  end

  @doc """
  Net captured earnings (cents) grouped by the service sold. Returns
  `[%{service_id, name, kind, net_cents}]` ordered by net descending. Top-N
  folding into "Other" is a display concern handled in the LiveView.
  """
  def revenue_by_service(professional_user_id, date_range \\ :all) do
    from(r in subquery(earning_rows(professional_user_id)),
      left_join: s in ProfessionalService,
      on: s.id == r.service_id,
      group_by: [s.id, s.name, s.kind],
      order_by: [desc: coalesce(sum(r.net), 0)],
      select: %{service_id: s.id, name: s.name, kind: s.kind, net_cents: coalesce(sum(r.net), 0)}
    )
    |> subquery_range(date_range)
    |> Repo.all()
  end

  @doc """
  Money breakdown by outcome within a range — the leakage view. Returns a single
  map `%{captured_cents, no_show_cents, refunded_cents, released_cents}`:

    * `captured_cents`   — net kept on completed (accepted) consultations,
      card payments and payments recorded at the practice
    * `no_show_cents`    — net retained despite the client not showing (a card
      payment, or a payment recorded at the practice, on a `no_show` session)
    * `refunded_cents`   — total refunded back to clients (full + partial)
    * `released_cents`   — gross of authorized holds that were released (€0 earned)
  """
  def revenue_by_outcome(professional_user_id, date_range \\ :all) do
    stripe_outcome =
      from(p in AppointmentPayment,
        left_join: a in Appointment,
        on: a.id == p.appointment_id,
        where: p.professional_id == ^professional_user_id,
        select: %{
          captured_cents:
            coalesce(
              sum(
                fragment(
                  "CASE WHEN ? IN ('paid','partially_refunded') AND (? = 'accepted' OR ? IS NULL) THEN ? - ? - ? ELSE 0 END",
                  p.status,
                  a.status,
                  a.status,
                  p.amount_cents,
                  p.platform_fee_cents,
                  p.refunded_amount_cents
                )
              ),
              0
            ),
          no_show_cents:
            coalesce(
              sum(
                fragment(
                  "CASE WHEN ? IN ('paid','partially_refunded') AND ? = 'no_show' THEN ? - ? - ? ELSE 0 END",
                  p.status,
                  a.status,
                  p.amount_cents,
                  p.platform_fee_cents,
                  p.refunded_amount_cents
                )
              ),
              0
            ),
          refunded_cents:
            coalesce(
              sum(
                fragment(
                  "CASE WHEN ? IN ('refunded','partially_refunded') THEN ? ELSE 0 END",
                  p.status,
                  p.refunded_amount_cents
                )
              ),
              0
            ),
          released_cents:
            coalesce(
              sum(
                fragment(
                  "CASE WHEN ? = 'canceled' AND ? IS NOT NULL THEN ? ELSE 0 END",
                  p.status,
                  p.authorized_at,
                  p.amount_cents
                )
              ),
              0
            )
        }
      )
      |> payment_range(date_range)
      |> Repo.one()

    # Payments taken at the practice (6-F): a completed consultation, or — when
    # the session was then marked a no-show — money kept despite the no-show.
    practice =
      from(r in subquery(earning_rows(professional_user_id)),
        join: a in Appointment,
        on: a.id == r.appointment_id and not is_nil(a.practice_paid_at),
        select: %{
          captured:
            coalesce(
              sum(fragment("CASE WHEN ? = 'no_show' THEN 0 ELSE ? END", a.status, r.net)),
              0
            ),
          no_show:
            coalesce(
              sum(fragment("CASE WHEN ? = 'no_show' THEN ? ELSE 0 END", a.status, r.net)),
              0
            )
        }
      )
      |> subquery_range(date_range)
      |> Repo.one()

    stripe_outcome
    |> Map.update!(:captured_cents, &(&1 + practice.captured))
    |> Map.update!(:no_show_cents, &(&1 + practice.no_show))
  end

  @doc """
  Net captured earnings (cents) split into first-time vs repeat clients. A
  payment is "new" when it is the client's **lifetime-first** captured payment
  with this nutritionist, else "returning" — classified by capture order, then
  summed only over payments inside `date_range`. Returns
  `%{new_cents, returning_cents}`.
  """
  def revenue_new_vs_returning(professional_user_id, date_range \\ :all) do
    # Only rows that brought money in say who is a new client: a booking the
    # client cancelled (net 0) or the nutritionist cancelled (net −fee) must not
    # make the client's next real session count as "returning".
    ranked =
      from(r in subquery(earning_rows(professional_user_id)),
        where: r.net > 0,
        select: %{
          net: r.net,
          ts: r.ts,
          rn: over(row_number(), partition_by: r.client_key, order_by: r.ts)
        }
      )

    from(r in subquery(ranked),
      select: %{
        new_cents: coalesce(sum(fragment("CASE WHEN ? = 1 THEN ? ELSE 0 END", r.rn, r.net)), 0),
        returning_cents:
          coalesce(sum(fragment("CASE WHEN ? > 1 THEN ? ELSE 0 END", r.rn, r.net)), 0)
      }
    )
    |> subquery_range(date_range)
    |> Repo.one()
  end

  # Apply a `{start, end}` range on a payment query's capture timestamp (`:all` = no filter).
  defp payment_range(query, :all), do: query

  defp payment_range(query, {start_ndt, end_ndt}) do
    where(
      query,
      [p],
      coalesce(p.captured_at, p.inserted_at) >= ^start_ndt and
        coalesce(p.captured_at, p.inserted_at) <= ^end_ndt
    )
  end

  # Same, but on the pre-ranked subquery's materialized `ts` column.
  defp subquery_range(query, :all), do: query

  defp subquery_range(query, {start_ndt, end_ndt}) do
    where(query, [r], r.ts >= ^start_ndt and r.ts <= ^end_ndt)
  end

  @doc """
  Open a one-time login link to the nutritionist's Stripe Express payouts
  dashboard. Returns `{:ok, url}` or `{:error, reason}`.
  """
  def payouts_dashboard_url(%ProfessionalProfile{stripe_connect_account_id: account_id})
      when is_binary(account_id) do
    payment_client().create_login_link(account_id)
  end

  def payouts_dashboard_url(_), do: {:error, :not_connected}

  @request_response_hours 48

  @doc """
  Booking requests the nutritionist never answered expire (P1-11): still
  `requested` after #{@request_response_hours} hours (counted from the client's last move of it,
  C-5, when there is one), or whose time has already passed. Each is declined (`decline_appointment/1`, which also releases a card
  hold), and the client is told — a notification plus an email saying it lapsed
  unanswered, with a link to pick another time. Returns the expired appointments.
  Run hourly by `AppointmentRequestExpiryWorker`; idempotent.
  """
  def expire_unanswered_requests(older_than_hours \\ @request_response_hours) do
    now = now()
    cutoff = NaiveDateTime.add(now, -older_than_hours * 3600, :second)

    from(a in Appointment,
      where: a.status == "requested",
      # A request the client moved (C-5) is counted from the move.
      where: coalesce(a.client_rescheduled_at, a.inserted_at) < ^cutoff or a.scheduled_at <= ^now
    )
    |> Repo.all()
    |> Enum.flat_map(fn appointment ->
      case decline_appointment(appointment) do
        {:ok, expired} ->
          notify_request_expired(expired)
          [expired]

        _ ->
          []
      end
    end)
  end

  defp notify_request_expired(%Appointment{client_id: nil}), do: :ok

  defp notify_request_expired(%Appointment{} = appointment) do
    Mehungry.Notifications.emit(appointment.client_id, "appointment_request_expired",
      actor_id: appointment.professional_id,
      subject_type: "appointment",
      subject_id: appointment.id,
      data:
        appointment_notification_data(appointment, "client", %{
          "professional_name" => professional_display_name(appointment.professional_id)
        })
    )

    AppointmentMailerWorker.enqueue("expired", appointment.id, %{
      cta_url: rebook_url(appointment.professional_id)
    })

    :ok
  end

  # Where a client picks another time: the nutritionist's public page while it
  # is listed, else their "My nutritionist" hub.
  defp rebook_url(professional_id) do
    case Repo.one(
           from(p in listable(ProfessionalProfile),
             where: p.user_id == ^professional_id,
             select: p.slug
           )
         ) do
      slug when is_binary(slug) -> Mehungry.AppLinks.site_url("/nutritionists/#{slug}")
      _ -> Mehungry.AppLinks.site_url("/my-nutritionist")
    end
  end

  @doc """
  Asks a client to fill in their food preferences (allergens, fasting, foods
  they love): an in-app notification, no email. Only for a current client.
  """
  def request_food_preferences(professional_id, client_id) do
    if get_assignment(professional_id, client_id) do
      Mehungry.Notifications.emit(client_id, "food_preferences_requested",
        actor_id: professional_id,
        subject_type: "food_preferences",
        subject_id: professional_id,
        data: %{"professional_name" => professional_display_name(professional_id)}
      )
    else
      {:error, :not_client}
    end
  end

  @doc """
  Asks a current client for their health-data consent (5-B): an in-app
  notification (`consent_requested`) and an email. `{:error, :not_client}` for
  anyone else; `{:error, :already_granted}` when they have already given it;
  `{:error, :no_login}` for a client the nutritionist created who has no login yet.
  """
  def request_clinical_consent(professional_id, client_id) do
    cond do
      is_nil(get_assignment(professional_id, client_id)) ->
        {:error, :not_client}

      clinical_consent_granted?(client_id) ->
        {:error, :already_granted}

      Mehungry.Accounts.managed_unclaimed?(Mehungry.Accounts.get_user!(client_id)) ->
        {:error, :no_login}

      # One request a day: each one is a notification and an email to the client.
      consent_requested_recently?(professional_id, client_id) ->
        {:error, :recently_requested}

      true ->
        Mehungry.Notifications.emit(client_id, "consent_requested",
          actor_id: professional_id,
          subject_type: "clinical_consent",
          subject_id: professional_id,
          data: %{"professional_name" => professional_display_name(professional_id)}
        )

        ClientConnectionMailerWorker.enqueue_consent(professional_id, client_id)
    end
  end

  defp consent_requested_recently?(professional_id, client_id) do
    since =
      NaiveDateTime.utc_now() |> NaiveDateTime.add(-86_400) |> NaiveDateTime.truncate(:second)

    Repo.exists?(
      from(n in Mehungry.Notifications.Notification,
        where:
          n.recipient_id == ^client_id and n.type == "consent_requested" and
            n.subject_id == ^professional_id and n.inserted_at >= ^since
      )
    )
  end

  @doc """
  Ask a client to fill in this nutritionist's questionnaire ("Send
  questionnaire"): a notification for their app plus an email with the link.
  """
  def request_questionnaire(professional_id, client_id) do
    Mehungry.Notifications.emit(client_id, "questionnaire_requested",
      actor_id: professional_id,
      subject_type: "questionnaire",
      subject_id: professional_id,
      data: %{"professional_name" => professional_display_name(professional_id)}
    )

    ClientConnectionMailerWorker.enqueue_questionnaire(professional_id, client_id)
  end

  @doc """
  Appointments still `requested` whose authorized hold is about to expire
  (Stripe voids uncaptured holds after ~7 days) — used by the expiry worker to
  auto-decline and release them before Stripe does it silently.
  """
  def expiring_authorized_appointments(older_than_hours \\ 144) do
    cutoff = NaiveDateTime.add(now(), -older_than_hours * 3600, :second)

    from(a in Appointment,
      join: p in AppointmentPayment,
      on: p.appointment_id == a.id,
      where: a.status == "requested" and p.status == "authorized" and p.authorized_at < ^cutoff,
      preload: [:professional, :client]
    )
    |> Repo.all()
  end

  @doc """
  Whether the built-out Stripe consultation-charging flow is live. SHADOWED off
  by default (`:consultation_payments_enabled`): while false, booking is
  request-only and service prices are display-only (money wired directly between
  client and nutritionist outside M3Hungry).
  """
  def consultation_payments_enabled?,
    do: Application.get_env(:mehungry, :consultation_payments_enabled, false)

  defp platform_fee_bps, do: Application.get_env(:mehungry, :platform_fee_bps, 500)

  defp platform_fee_fixed_cents,
    do: Application.get_env(:mehungry, :platform_fee_fixed_cents, 50)

  defp platform_fee_vat_bps, do: Application.get_env(:mehungry, :platform_fee_vat_bps, 2400)

  @doc "The platform rule's first limit, in hours: the `standard` cancellation rule (config)."
  defdelegate free_cancel_hours, to: CancellationPolicy, as: :platform_full_hours

  @doc "The platform rule's second limit, in hours: the `standard` cancellation rule (config)."
  defdelegate partial_refund_hours, to: CancellationPolicy, as: :platform_half_hours

  # Indirection so tests can stub the money-moving Stripe calls.
  defp payment_client, do: Application.get_env(:mehungry, :stripe_payment_client, StripeHandler)

  defp now, do: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

  # ── Meal Plan Ratings ──────────────────────────────────────────────────────────

  def upsert_meal_plan_rating(attrs) do
    %MealPlanRating{}
    |> MealPlanRating.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace, [:score, :comment, :updated_at]},
      conflict_target: [:user_id, :rated_for_date, :rating_type],
      conflict_target_name: :meal_plan_ratings_user_date_type_unique
    )
  end

  def get_rating_for_date(user_id, date, rating_type) do
    Repo.get_by(MealPlanRating, user_id: user_id, rated_for_date: date, rating_type: rating_type)
  end

  def get_rating_for_daily(user_id, daily_meal_plan_id) do
    Repo.get_by(MealPlanRating, user_id: user_id, daily_meal_plan_id: daily_meal_plan_id)
  end

  def get_rating_for_meal_plan(user_id, meal_plan_id) do
    Repo.get_by(MealPlanRating, user_id: user_id, meal_plan_id: meal_plan_id)
  end

  def list_ratings_for_client(client_id) do
    Repo.all(
      from(r in MealPlanRating,
        where: r.user_id == ^client_id,
        order_by: [desc: r.inserted_at],
        preload: [:daily_meal_plan, :meal_plan]
      )
    )
  end

  def change_meal_plan_rating(%MealPlanRating{} = rating, attrs \\ %{}) do
    MealPlanRating.changeset(rating, attrs)
  end

  # ── Articles ───────────────────────────────────────────────────────────────────

  @article_full_preload [
    paragraphs: [references: [:study, :species, :compound, :condition]]
  ]

  @doc "All articles authored by a profile (newest first), for the author's list view."
  def list_articles_for_profile(profile_id) do
    Repo.all(
      from(a in Article,
        where: a.professional_profile_id == ^profile_id,
        order_by: [desc: a.updated_at]
      )
    )
  end

  @doc "Published articles for a profile (newest published first), for the public profile."
  def list_published_articles_for_profile(profile_id) do
    Repo.all(
      from(a in Article,
        where: a.professional_profile_id == ^profile_id and a.status == "published",
        order_by: [desc: a.published_at]
      )
    )
  end

  @doc "Fetch an article by id with paragraphs + references (+ entities) preloaded."
  def get_article!(id) do
    Article
    |> Repo.get!(id)
    |> Repo.preload(@article_full_preload)
  end

  def get_article(id) do
    case Repo.get(Article, id) do
      nil -> nil
      article -> Repo.preload(article, @article_full_preload)
    end
  end

  @doc """
  Fetch a **published** article by its slug, fully preloaded (paragraphs +
  references + entities + author profile/user), or `nil`. Drafts never resolve.
  """
  def get_published_article_by_slug(slug) do
    # Public only while its author's profile is (published, on Pro).
    Article
    |> join(:inner, [a], p in subquery(listable(ProfessionalProfile)),
      on: p.id == a.professional_profile_id
    )
    |> where([a], a.slug == ^slug and a.status == "published")
    |> preload(^([professional_profile: :user] ++ @article_full_preload))
    |> Repo.one()
  end

  def create_article(attrs) do
    %Article{}
    |> Article.create_changeset(attrs)
    |> ensure_unique_article_slug(nil)
    |> Repo.insert()
  end

  def update_article(%Article{} = article, attrs) do
    article
    |> Article.changeset(attrs)
    |> maybe_reslug(article)
    |> ensure_unique_article_slug(article.id)
    |> Repo.update()
  end

  # While an article is still a draft its slug tracks the title (so the placeholder
  # "untitled-article" slug is replaced once a real title is set). Once published,
  # the slug is frozen so the public URL stays stable.
  defp maybe_reslug(changeset, %Article{status: "draft"}) do
    case Ecto.Changeset.get_change(changeset, :title) do
      nil ->
        changeset

      title ->
        Ecto.Changeset.put_change(changeset, :slug, ProfessionalProfile.slugify(title, "article"))
    end
  end

  defp maybe_reslug(changeset, _article), do: changeset

  def delete_article(%Article{} = article), do: Repo.delete(article)

  def change_article(%Article{} = article, attrs \\ %{}), do: Article.changeset(article, attrs)

  @doc "Publish an article (sets status + published_at, keeping an existing published_at stable)."
  def publish_article(%Article{} = article) do
    published_at = article.published_at || DateTime.truncate(DateTime.utc_now(), :second)

    article
    |> Article.changeset(%{status: "published", published_at: published_at})
    |> Repo.update()
  end

  @doc "Return an article to draft (hides it from the public profile; keeps published_at)."
  def unpublish_article(%Article{} = article) do
    article
    |> Article.changeset(%{status: "draft"})
    |> Repo.update()
  end

  # Disambiguate a freshly-generated article slug against existing articles.
  defp ensure_unique_article_slug(changeset, self_id) do
    case Ecto.Changeset.get_change(changeset, :slug) do
      nil -> changeset
      base -> Ecto.Changeset.put_change(changeset, :slug, unique_article_slug(base, self_id, 0))
    end
  end

  defp unique_article_slug(base, self_id, n) do
    candidate = if n == 0, do: base, else: "#{base}-#{n}"

    query = from(a in Article, where: a.slug == ^candidate)
    query = if self_id, do: from(a in query, where: a.id != ^self_id), else: query

    if Repo.exists?(query), do: unique_article_slug(base, self_id, n + 1), else: candidate
  end

  # ── Article paragraphs ──────────────────────────────────────────────────────────

  @doc "Create a paragraph, appended after the article's current last paragraph."
  def create_paragraph(article_id, attrs \\ %{}) do
    next_position =
      Repo.one(
        from(p in ArticleParagraph,
          where: p.article_id == ^article_id,
          select: coalesce(max(p.position), -1)
        )
      ) + 1

    %ArticleParagraph{}
    |> ArticleParagraph.changeset(
      attrs
      |> Map.put("article_id", article_id)
      |> Map.put_new("position", next_position)
    )
    |> Repo.insert()
  end

  def get_paragraph!(id) do
    ArticleParagraph
    |> Repo.get!(id)
    |> Repo.preload(references: [:study, :species, :compound, :condition])
  end

  def update_paragraph(%ArticleParagraph{} = paragraph, attrs) do
    paragraph
    |> ArticleParagraph.changeset(attrs)
    |> Repo.update()
  end

  def delete_paragraph(%ArticleParagraph{} = paragraph), do: Repo.delete(paragraph)

  @doc "Set `position` on each paragraph to its index in `ordered_ids`."
  def reorder_paragraphs(article_id, ordered_ids) do
    Repo.transaction(fn ->
      ordered_ids
      |> Enum.with_index()
      |> Enum.each(fn {id, index} ->
        Repo.update_all(
          from(p in ArticleParagraph, where: p.id == ^id and p.article_id == ^article_id),
          set: [position: index]
        )
      end)
    end)
  end

  # ── Article references ──────────────────────────────────────────────────────────

  @doc "Attach a reference to a paragraph. `attrs` carries reference_type + the typed FK."
  def add_reference(paragraph, attrs) when is_map(attrs) do
    attrs =
      attrs
      |> Map.put("article_id", paragraph.article_id)
      |> Map.put("paragraph_id", paragraph.id)

    %ArticleReference{}
    |> ArticleReference.changeset(attrs)
    |> Repo.insert()
  end

  def delete_reference(%ArticleReference{} = reference), do: Repo.delete(reference)

  def get_reference!(id), do: Repo.get!(ArticleReference, id)

  def list_references_for_paragraph(paragraph_id) do
    Repo.all(
      from(r in ArticleReference,
        where: r.paragraph_id == ^paragraph_id,
        preload: [:study, :species, :compound, :condition]
      )
    )
  end

  # ── Client records (ProfessionalClient) ─────────────────────────────────────────

  @doc "Lists a professional's client records, most recently created first."
  def list_client_records(professional_id) do
    Repo.all(
      from(c in ProfessionalClient,
        where: c.professional_id == ^professional_id,
        order_by: [desc: c.inserted_at]
      )
    )
  end

  @doc "Fetches one client record, scoped to the owning professional. Raises if not found."
  def get_client_record!(professional_id, id) do
    Repo.get_by!(ProfessionalClient, id: id, professional_id: professional_id)
  end

  @doc """
  The professional's client record for a given platform user, or nil. Returns the
  most recently created one if several exist (e.g. repeated CSV imports).
  """
  def get_client_record_by_user(professional_id, user_id) do
    Repo.one(
      from(c in ProfessionalClient,
        where: c.professional_id == ^professional_id and c.user_id == ^user_id,
        order_by: [desc: c.inserted_at],
        limit: 1
      )
    )
  end

  @doc """
  The merged, precedence-applied client brief an AI meal-plan draft is tailored
  to (nutritionist drafting for a client): where the client's own profile and the
  nutritionist's file overlap, the nutritionist's value wins (clinician TDEE over
  profile calorie target; avoid list unions both). See
  `Mehungry.Professionals.ClientMealContext`.
  """
  defdelegate resolve_client_meal_context(professional_id, client_id),
    to: Mehungry.Professionals.ClientMealContext,
    as: :resolve

  @doc "A nutritionist's own limits / notes on a client's food preferences."
  defdelegate list_client_food_notes(professional_client_id),
    to: Mehungry.Professionals.ClientFoodNotes,
    as: :list_notes

  defdelegate add_client_food_note(professional_id, client_user_id, attrs),
    to: Mehungry.Professionals.ClientFoodNotes,
    as: :add_note

  defdelegate delete_client_food_note(professional_id, note_id),
    to: Mehungry.Professionals.ClientFoodNotes,
    as: :delete_note

  @doc """
  The daily calorie target a nutritionist plans this client to: the prescribed
  `ClientIntake.target_kcal` when set, else the intake TDEE, else the client's own
  profile target. See `Mehungry.Professionals.ClientMealContext.calorie_target/2`.
  """
  defdelegate client_calorie_target(professional_id, client_id),
    to: Mehungry.Professionals.ClientMealContext,
    as: :calorie_target

  @doc "The calorie range a plan for this client must land in (`CalorieBand`), or nil."
  defdelegate client_calorie_band(professional_id, client_id),
    to: Mehungry.Professionals.ClientMealContext,
    as: :calorie_band

  @doc """
  The macro targets the nutritionist set for this client — % of energy and grams
  at the aim of the calorie range (`MacroTargets.daily/2`) — or nil.
  """
  defdelegate client_macro_targets(professional_id, client_id),
    to: Mehungry.Professionals.ClientMealContext,
    as: :macro_targets

  @doc "The target the client's current nutritionist prescribed, or nil."
  defdelegate prescribed_calorie_target(client_id),
    to: Mehungry.Professionals.ClientMealContext

  @doc """
  The target the client's own surfaces show: the nutritionist's prescription
  overrules (never overwrites) the client's self-set target while they work
  together. `%{kcal:, source: :nutritionist | :self | nil}`.
  """
  defdelegate effective_calorie_target(client_id, own_target),
    to: Mehungry.Professionals.ClientMealContext

  @doc """
  The nutritionist's own client list for the CSV download (outside review C-7):
  one row per current or past client. See `Mehungry.Professionals.ClientExport.roster/2`.
  """
  defdelegate client_roster_export(professional_id, language \\ nil),
    to: Mehungry.Professionals.ClientExport,
    as: :roster

  @doc """
  One client file's visits for the CSV download (C-7), for the file's owner
  only: `{:ok, map} | :error`. See `Mehungry.Professionals.ClientExport.visits/3`.
  """
  defdelegate client_visits_export(professional_id, record_id, today \\ Date.utc_today()),
    to: Mehungry.Professionals.ClientExport,
    as: :visits

  # ── Package balances (outside review C-4) ──────────────────────────────────
  # See `Mehungry.Professionals.ClientPackages`.

  @doc "The client's live packages with this nutritionist: sessions used, booked, left."
  defdelegate client_package_balances(professional_id, client_id),
    to: ClientPackages,
    as: :balances

  @doc "All of a client's live packages, across nutritionists (the client's own page)."
  defdelegate list_client_packages_for_client(client_id),
    to: ClientPackages,
    as: :list_for_client

  @doc "What the session dialog shows about packages for an appointment."
  defdelegate appointment_package(appointment), to: ClientPackages, as: :for_appointment

  @doc "Adds a package to a client by hand; the nutritionist's own service and client only."
  defdelegate add_client_package(professional_id, client_id, attrs),
    to: ClientPackages,
    as: :add

  @doc "Removes one of the nutritionist's packages; sessions counted against it are released."
  defdelegate remove_client_package(professional_id, package_id),
    to: ClientPackages,
    as: :remove

  @doc "Counts a confirmed, unpaid session against the client's package."
  defdelegate draw_from_package(professional_id, appointment_id),
    to: ClientPackages,
    as: :draw

  @doc "Takes a session off its package."
  defdelegate remove_from_package(professional_id, appointment_id),
    to: ClientPackages,
    as: :undraw

  @doc "Whether the session paid for a package that other sessions are counted against."
  defdelegate package_purchase_with_draws?(appointment),
    to: ClientPackages,
    as: :purchase_with_draws?

  @doc """
  One merged, read-only page of what happened with a client, newest first
  (D-10): `%{entries:, more?:, next_cursor:}`. See `Professionals.ClientTimeline`.
  """
  defdelegate client_timeline(professional_id, client_id, opts \\ []),
    to: Mehungry.Professionals.ClientTimeline,
    as: :list

  # ── Access log (outside review D-8) ────────────────────────────────────────
  # See `Mehungry.Professionals.AccessLog`.

  @doc """
  Records that an account opened, changed or exported the file `professional_id`
  keeps about `client_id`. Call it only after the caller's own ownership check.
  Always `:ok`.
  """
  defdelegate log_client_access(professional_id, client_id, action, opts \\ []),
    to: AccessLog,
    as: :log

  @doc "`log_client_access/4` for a file (a `%ProfessionalClient{}` or its id)."
  defdelegate log_client_record_access(record_or_id, action, opts \\ []),
    to: AccessLog,
    as: :log_record

  @doc "A page of a client file's access log, newest first: `%{entries:, more?:, next_cursor:}`."
  defdelegate client_access_log(professional_id, client_id, opts \\ []),
    to: AccessLog,
    as: :list

  # ── Documents on a client file (outside review D-1) ─────────────────────────
  # See `Mehungry.Professionals.ClientAttachments`.

  @doc "The documents of one of the nutritionist's files, newest document date first."
  defdelegate list_client_attachments(professional_id, record_id),
    to: ClientAttachments,
    as: :list

  @doc "One of the nutritionist's documents, or nil."
  defdelegate get_client_attachment(professional_id, id), to: ClientAttachments, as: :get

  @doc "Adds a document to a current client's file."
  defdelegate create_client_attachment(professional_id, record, attrs),
    to: ClientAttachments,
    as: :create

  @doc "A 10-minute link to one of the nutritionist's documents (logged)."
  defdelegate client_attachment_url(professional_id, id),
    to: ClientAttachments,
    as: :signed_url

  @doc "Deletes one of the nutritionist's documents, of a current client."
  defdelegate delete_client_attachment(professional_id, id), to: ClientAttachments, as: :delete

  @doc "The kinds of document."
  defdelegate client_attachment_kinds, to: ClientAttachments, as: :kinds

  # ── Lab values (outside review D-2) ─────────────────────────────────────────
  # See `Mehungry.Professionals.ClientLabs`.

  @doc "The lab values of one of the nutritionist's files, newest first."
  defdelegate list_client_lab_values(professional_id, record_id), to: ClientLabs, as: :list

  @doc "Adds the lab values typed for one date to a current client's file."
  defdelegate create_client_lab_values(professional_id, record, params),
    to: ClientLabs,
    as: :create_many

  @doc "Deletes one of the nutritionist's lab values, of a current client."
  defdelegate delete_client_lab_value(professional_id, id), to: ClientLabs, as: :delete

  @doc "The lab markers, in display order."
  defdelegate client_lab_markers, to: ClientLabs, as: :markers

  @doc "Whether the usual adult ranges apply to the file (an adult, not pregnant)."
  defdelegate client_lab_adult_ranges?(record_id), to: ClientLabs, as: :adult_ranges?

  @doc """
  One client file's lab values for the CSV download, for the file's owner only:
  `{:ok, %{record, values}} | :error`.
  """
  defdelegate client_labs_export(professional_id, record_id),
    to: Mehungry.Professionals.ClientExport,
    as: :labs

  # ── What the nutritionist sees of the client's calendar (D-3/D-7 follow-up) ──

  @doc """
  `%{consent?, opts}`: the client's whole calendar with health-data consent,
  else only the meals this nutritionist planned and the client never changed
  (`Mehungry.Professionals.ClientCalendarAccess.scope/2`).
  """
  defdelegate client_calendar_scope(professional_id, client_id),
    to: Mehungry.Professionals.ClientCalendarAccess,
    as: :scope

  @doc """
  The client's meals in a date range as the nutritionist may see them
  (`ClientCalendarAccess.meals/5`): `%{consent?, opts, meals}`.
  """
  defdelegate client_calendar_meals(professional_id, client_id, from, to, shape \\ :calendar),
    to: Mehungry.Professionals.ClientCalendarAccess,
    as: :meals

  @doc "Whether a meal is inside a `client_calendar_scope/2` (`ClientCalendarAccess.visible?/2`)."
  defdelegate client_meal_visible?(scope, meal),
    to: Mehungry.Professionals.ClientCalendarAccess,
    as: :visible?

  # ── Planned meals marked eaten (outside review D-3) ─────────────────────────

  @doc """
  Per week, how many of the meals the nutritionist planned the client marked
  as eaten in the app (`Mehungry.Professionals.PlanAdherence`) — only with the
  client's health-data consent, else `{:consent_required, %{any_planned?}}`.
  """
  defdelegate plan_adherence(professional_id, client_id, today, weeks \\ 8),
    to: Mehungry.Professionals.PlanAdherence,
    as: :weekly

  # ── Client swaps from the exchange lists (outside review D-11) ─────────────

  @doc """
  The client's current nutritionist and the foods that can be swapped on their
  calendar (`Mehungry.Professionals.ClientSwaps.swappable/1`).
  """
  defdelegate exchange_swappable_ids(client_id),
    to: Mehungry.Professionals.ClientSwaps,
    as: :swappable

  @doc "The equivalents a client may swap a planned food for (`ClientSwaps.options/3`)."
  defdelegate exchange_swap_options(client_id, ingredient_user_meal_id, locale \\ "en"),
    to: Mehungry.Professionals.ClientSwaps,
    as: :options

  @doc "Swaps a planned food for an allowed equivalent, or back (`ClientSwaps.swap/3`)."
  defdelegate swap_planned_food(client_id, ingredient_user_meal_id, ingredient_id),
    to: Mehungry.Professionals.ClientSwaps,
    as: :swap

  # Follow-up reminders (outside review D-7) — `Mehungry.Professionals.FollowUpReminders`.
  defdelegate sessions_due_note_reminder(now), to: Mehungry.Professionals.FollowUpReminders

  defdelegate claim_note_reminder(appointment, now \\ nil),
    to: Mehungry.Professionals.FollowUpReminders

  defdelegate clients_due_logging_nudge(now), to: Mehungry.Professionals.FollowUpReminders

  defdelegate claim_logging_nudge(assignment, now \\ nil),
    to: Mehungry.Professionals.FollowUpReminders

  defdelegate professionals_due_quiet_digest(now), to: Mehungry.Professionals.FollowUpReminders

  defdelegate claim_quiet_digest(profile, month_start, now \\ nil),
    to: Mehungry.Professionals.FollowUpReminders

  # Writes a change to a client file and logs it — only when something was
  # actually written (a save that changes nothing leaves no line).
  defp update_file_logged(%Ecto.Changeset{} = changeset, action) do
    changed? = changeset.changes != %{}

    changeset
    |> Repo.update()
    |> log_file_change(action, changed?)
  end

  defp log_file_change(result, action, log? \\ true, opts \\ [])

  defp log_file_change({:ok, %ProfessionalClient{} = record} = result, action, true, opts) do
    AccessLog.log_record(record, action, opts)
    result
  end

  defp log_file_change({:ok, %{professional_client_id: id}} = result, action, true, opts) do
    AccessLog.log_record(id, action, opts)
    result
  end

  defp log_file_change(result, _action, _log?, _opts), do: result

  # A visit's line carries the visit's date, nothing else.
  defp log_visit({:ok, %ConsultationNote{} = note} = result, action, true) do
    AccessLog.log_record(note.professional_client_id, action, details: %{"on" => note.visit_date})

    result
  end

  defp log_visit(result, _action, _log?), do: result

  @doc """
  Maps every platform user the professional has a client record for to that
  record — `%{user_id => %ProfessionalClient{}}` (one file per client since
  6-N; the newest wins if old data ever had two, matching `get_client_record_by_user/2`).
  Batched so a client roster can show per-client file status without N+1 queries.
  """
  @doc """
  The full names a nutritionist entered on their client files, `%{user_id =>
  full_name}` (worklist 5-D: the name the nutritionist uses for a client wins
  over the account's username). Blank names are left out.
  """
  def client_full_names(professional_id) do
    from(c in ProfessionalClient,
      where: c.professional_id == ^professional_id,
      where: not is_nil(c.full_name) and c.full_name != "",
      order_by: [asc: c.inserted_at, asc: c.id],
      select: {c.user_id, c.full_name}
    )
    |> Repo.all()
    |> Map.new()
  end

  def records_by_user_id(professional_id) do
    from(c in ProfessionalClient,
      where: c.professional_id == ^professional_id,
      order_by: [desc: c.inserted_at, desc: c.id]
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn record, acc -> Map.put_new(acc, record.user_id, record) end)
  end

  @doc """
  What the client roster shows per client (worklist P2-03), loaded in four
  queries for the whole practice. Keyed by the client's user id:

    * `:conditions` — names of the conditions linked to the client's file(s);
    * `:last_visit` — the latest visit date not in the future;
    * `:next_appointment` — the soonest upcoming requested or accepted
      appointment (`%{at: NaiveDateTime (UTC), status: "requested" | "accepted"}`);
    * `:weights` — recorded weights (intakes and visits) in date order;
    * `:goal_type` — the latest intake's weight goal ("lose" / "maintain" /
      "gain"), which colours the weight change (7-I).

  Clients with nothing recorded are absent; read with `Map.get(overview, id, %{})`.
  """
  def roster_overview(professional_id, language \\ nil) do
    today = Date.utc_today()
    now = NaiveDateTime.utc_now()

    # Condition names in `language` where translated (5-C).
    rows =
      from(cc in ClientCondition,
        join: pc in ProfessionalClient,
        on: pc.id == cc.professional_client_id,
        join: c in Condition,
        on: c.id == cc.condition_id,
        where: pc.professional_id == ^professional_id,
        distinct: true,
        order_by: [asc: c.name],
        select: {pc.user_id, c}
      )
      |> Repo.all()

    named =
      rows
      |> Enum.map(&elem(&1, 1))
      |> Enum.uniq_by(& &1.id)
      |> Mehungry.Health.localize_conditions(language)
      |> Map.new(&{&1.id, &1.name})

    conditions = Enum.group_by(rows, &elem(&1, 0), fn {_, c} -> Map.get(named, c.id, c.name) end)

    last_visits =
      from(n in ConsultationNote,
        join: pc in ProfessionalClient,
        on: pc.id == n.professional_client_id,
        where: pc.professional_id == ^professional_id and n.visit_date <= ^today,
        group_by: pc.user_id,
        select: {pc.user_id, max(n.visit_date)}
      )
      |> Repo.all()
      |> Map.new()

    next_appointments =
      from(a in Appointment,
        where: a.professional_id == ^professional_id and not is_nil(a.client_id),
        where: a.status in ["requested", "accepted"] and a.scheduled_at >= ^now,
        order_by: [asc: a.scheduled_at],
        select: {a.client_id, %{at: a.scheduled_at, status: a.status}}
      )
      |> Repo.all()
      |> Enum.reduce(%{}, fn {id, appt}, acc -> Map.put_new(acc, id, appt) end)

    visit_weights =
      from(n in ConsultationNote,
        join: pc in ProfessionalClient,
        on: pc.id == n.professional_client_id,
        where: pc.professional_id == ^professional_id and not is_nil(n.weight_kg),
        where: not is_nil(n.visit_date),
        select: {pc.user_id, n.visit_date, n.weight_kg}
      )
      |> Repo.all()

    intake_weights =
      from(i in ClientIntake,
        join: pc in ProfessionalClient,
        on: pc.id == i.professional_client_id,
        where: pc.professional_id == ^professional_id and not is_nil(i.weight_kg),
        where: not is_nil(i.assessed_on),
        select: {pc.user_id, i.assessed_on, i.weight_kg}
      )
      |> Repo.all()

    weights =
      (intake_weights ++ visit_weights)
      |> Enum.group_by(&elem(&1, 0), fn {_id, date, kg} -> {date, kg} end)
      |> Map.new(fn {id, points} ->
        {id, points |> Enum.sort_by(&elem(&1, 0), Date) |> Enum.map(&elem(&1, 1))}
      end)

    goal_types =
      from(i in ClientIntake,
        join: pc in ProfessionalClient,
        on: pc.id == i.professional_client_id,
        where: pc.professional_id == ^professional_id and not is_nil(i.goal_type),
        order_by: [desc: i.assessed_on, desc: i.id],
        select: {pc.user_id, i.goal_type}
      )
      |> Repo.all()
      |> Enum.reduce(%{}, fn {id, goal}, acc -> Map.put_new(acc, id, goal) end)

    [
      {:conditions, conditions},
      {:last_visit, last_visits},
      {:next_appointment, next_appointments},
      {:weights, weights},
      {:goal_type, goal_types}
    ]
    |> Enum.reduce(%{}, fn {key, by_user}, acc ->
      Enum.reduce(by_user, acc, fn {user_id, value}, acc ->
        Map.update(acc, user_id, %{key => value}, &Map.put(&1, key, value))
      end)
    end)
  end

  @doc """
  Creates a client file. `opts[:actor_id]` is the account that caused it, for
  the access log (default: the nutritionist).
  """
  def create_client_record(attrs, opts \\ []) do
    %ProfessionalClient{}
    |> ProfessionalClient.create_changeset(attrs)
    |> Repo.insert()
    |> log_file_change("file_created", true, Keyword.take(opts, [:actor_id]))
  end

  @doc """
  Returns the professional's client record for `user` (a `%Accounts.User{}`),
  lazily creating a minimal one (name/email seeded from the user) if none exists.
  The single lazy-create used wherever a clinical file must exist before writing
  to it (client detail, appointment measurement logging). When the client's own
  action creates it (their questionnaire), pass `actor_id:` for the access log.
  """
  def ensure_client_record(professional_id, %Mehungry.Accounts.User{} = user, opts \\ []) do
    case get_client_record_by_user(professional_id, user.id) do
      nil ->
        # A login-less managed account carries an internal stand-in address;
        # it is not the client's, so it never goes into their file.
        email = if Mehungry.Accounts.placeholder_email?(user.email), do: nil, else: user.email

        %{
          professional_id: professional_id,
          user_id: user.id,
          full_name: user.name || email || "Client",
          email: email
        }
        |> create_client_record(opts)
        |> case do
          # Two requests created it at once: the other one won (6-N).
          {:error,
           %Ecto.Changeset{errors: [{:professional_id, {_, [constraint: :unique] ++ _}} | _]}} ->
            {:ok, get_client_record_by_user(professional_id, user.id)}

          result ->
            result
        end

      record ->
        {:ok, record}
    end
  end

  @doc """
  Whether `user_id` may fill `professional_id`'s client questionnaire, and the
  client file their answers belong to.

    * `{:ok, record}` — the nutritionist already keeps a file for them;
    * `{:ok, nil}` — they are this nutritionist's client but no file exists yet
      (a new client can answer before the first session; the file is created on
      their first save with `ensure_client_record/2`);
    * `{:error, :not_found}` — no file and no connection.

  Shared by the web page and the REST endpoint.
  """
  def questionnaire_access(professional_id, user_id) do
    case get_client_record_by_user(professional_id, user_id) do
      %ProfessionalClient{} = record ->
        {:ok, record}

      nil ->
        if get_assignment(professional_id, user_id), do: {:ok, nil}, else: {:error, :not_found}
    end
  end

  @doc """
  The nutritionist's questionnaire as `user_id` sees it: `%{professional_id:,
  total:, answered:}` (how many questions are asked, how many this person has
  answered), or `nil` when the nutritionist asks none. Shared by the client's
  hub and the emails that ask them to fill it in.
  """
  def questionnaire_status(professional_id, user_id) do
    # Only what the client is asked: clinician-only questions don't count (5-F).
    case Mehungry.Onboarding.list_client_questions(professional_id) do
      [] ->
        nil

      questions ->
        # Only the questions the client is asked, and only answers that hold
        # something: the form saves every field, so "26 of 26" was shown with
        # 4 of 23 text fields filled (9-E).
        ids = MapSet.new(questions, & &1.id)

        answered =
          case get_client_record_by_user(professional_id, user_id) do
            nil ->
              0

            record ->
              "professional_client"
              |> Mehungry.Onboarding.get_answers(record.id)
              |> Enum.count(fn {qid, a} ->
                MapSet.member?(ids, qid) and Mehungry.Onboarding.answered?(a)
              end)
          end

        %{professional_id: professional_id, total: length(questions), answered: answered}
    end
  end

  @doc """
  Whether, and how, to ask `user_id` to fill in `professional_id`'s
  questionnaire — used by the booking-accepted email and the "Send
  questionnaire" action, never for someone who has already started it:

    * `:answer` — they are this nutritionist's client: send them straight to it;
    * `:accept_invitation_first` — invited but not yet accepted: the hub shows
      the invitation, then the questionnaire;
    * `nil` — nothing to ask (no questions, already answering, or no link).
  """
  def questionnaire_request(professional_id, user_id) do
    with %{answered: 0} <- questionnaire_status(professional_id, user_id) do
      cond do
        get_assignment(professional_id, user_id) ->
          :answer

        Enum.any?(
          list_pending_invitations_for_client(user_id),
          &(&1.professional_id == professional_id)
        ) ->
          :accept_invitation_first

        true ->
          nil
      end
    else
      _ -> nil
    end
  end

  @doc """
  Whether `client_id`, now connected to `professional_id`, should be taken to
  the questionnaire (D-6): the nutritionist sent it with the invitation and the
  client has not answered anything yet. False for any other pair.
  """
  def questionnaire_after_connect?(professional_id, client_id) do
    not is_nil(invitation_questionnaire_stamp(professional_id, client_id)) and
      questionnaire_request(professional_id, client_id) == :answer
  end

  @doc """
  Where the questionnaire stands for a client, for the nutritionist's file:
  `%{state:, answered:, total:, sent_at:}`, or `nil` when the nutritionist asks
  no questions. `state` is `:all_answered`, `:started` (some answers),
  `:sent` (asked, nothing answered) or `:not_sent`. `sent_at` (a UTC
  `DateTime` or nil) is the latest of the invitation that carried the
  questionnaire and the last "Send questionnaire".
  """
  def questionnaire_progress(professional_id, client_id) do
    case questionnaire_status(professional_id, client_id) do
      nil ->
        nil

      %{answered: answered, total: total} ->
        sent_at =
          [
            invitation_questionnaire_stamp(professional_id, client_id),
            last_questionnaire_request_at(professional_id, client_id)
          ]
          |> Enum.reject(&is_nil/1)
          |> Enum.max(DateTime, fn -> nil end)

        state =
          cond do
            answered >= total -> :all_answered
            answered > 0 -> :started
            sent_at -> :sent
            true -> :not_sent
          end

        %{state: state, answered: answered, total: total, sent_at: sent_at}
    end
  end

  # The newest questionnaire stamp on either kind of invitation for this pair.
  defp invitation_questionnaire_stamp(professional_id, client_id) do
    tutor =
      Repo.one(
        from(i in TutorInvitation,
          where: i.professional_id == ^professional_id and i.client_id == ^client_id,
          select: i.questionnaire_requested_at
        )
      )

    join =
      Repo.one(
        from(j in ClientJoinInvitation,
          where: j.professional_id == ^professional_id and j.client_id == ^client_id,
          select: j.questionnaire_requested_at
        )
      )

    [tutor, join] |> Enum.reject(&is_nil/1) |> Enum.max(DateTime, fn -> nil end)
  end

  defp last_questionnaire_request_at(professional_id, client_id) do
    case Repo.one(
           from(n in Mehungry.Notifications.Notification,
             where:
               n.recipient_id == ^client_id and n.type == "questionnaire_requested" and
                 n.subject_id == ^professional_id,
             select: max(n.inserted_at)
           )
         ) do
      %NaiveDateTime{} = at -> DateTime.from_naive!(at, "Etc/UTC")
      %DateTime{} = at -> at
      nil -> nil
    end
  end

  def update_client_record(%ProfessionalClient{} = client, attrs) do
    client
    |> ProfessionalClient.changeset(attrs)
    |> update_file_logged("details_edited")
  end

  def delete_client_record(%ProfessionalClient{} = client) do
    # Its documents' rows go with the file (FK cascade); their objects are
    # removed once the file is gone (D-1).
    document_keys = ClientAttachments.storage_keys_for_record(client.id)

    with {:ok, _deleted} = result <- Repo.delete(client) do
      ClientAttachments.delete_objects(document_keys)
      # The file is gone: the line keeps the pair, not the file's id.
      AccessLog.log_record(client, "file_deleted", record_id: nil)
      result
    end
  end

  def change_client_record(%ProfessionalClient{} = client, attrs \\ %{}) do
    ProfessionalClient.changeset(client, attrs)
  end

  # ── Client conditions (structured client↔condition link) ────────────────────────

  @doc """
  The existing `Health.Condition`s linked to a client record, ordered by name.
  """
  def list_client_conditions(professional_client_id) do
    Repo.all(
      from(c in Condition,
        join: cc in ClientCondition,
        on: cc.condition_id == c.id,
        where: cc.professional_client_id == ^professional_client_id,
        order_by: [asc: c.name]
      )
    )
  end

  @doc """
  Links an existing condition to a client record. Idempotent — linking the same
  condition twice is a no-op (the unique pair constraint is ignored). Only an
  existing `Health.Condition` can be linked; this never creates a condition.
  """
  def add_client_condition(professional_client_id, condition_id) do
    %ClientCondition{}
    |> ClientCondition.changeset(%{
      professional_client_id: professional_client_id,
      condition_id: condition_id
    })
    |> Repo.insert(
      on_conflict: :nothing,
      conflict_target: [:professional_client_id, :condition_id]
    )
    |> case do
      # Linking a condition that is already linked writes nothing (no id).
      {:ok, %ClientCondition{id: id}} = result when not is_nil(id) ->
        log_file_change(result, "conditions_changed")

      result ->
        result
    end
  end

  @doc "Unlinks a condition from a client record. No-op if it wasn't linked."
  def remove_client_condition(professional_client_id, condition_id) do
    {count, _} =
      Repo.delete_all(
        from(cc in ClientCondition,
          where:
            cc.professional_client_id == ^professional_client_id and
              cc.condition_id == ^condition_id
        )
      )

    if count > 0, do: AccessLog.log_record(professional_client_id, "conditions_changed")

    {:ok, count}
  end

  # ── Client intakes ──────────────────────────────────────────────────────────────

  @doc "The most recent intake for a client, or nil."
  def get_latest_intake(professional_client_id) do
    Repo.one(
      from(i in ClientIntake,
        where: i.professional_client_id == ^professional_client_id,
        order_by: [desc_nulls_last: i.assessed_on, desc: i.inserted_at],
        limit: 1
      )
    )
  end

  @doc """
  The latest intake with its weight / BMI / BMR / TDEE brought up to date from
  the newest measured visit since it (see `Anthropometrics.current/3`). Use this
  wherever the client's *current* figures matter — the client-file summary, the
  AI planner's calorie band — and `get_latest_intake/1` for the assessment as
  recorded. `nil` when the client has no intake.
  """
  def get_current_intake(professional_client_id, today \\ Date.utc_today()) do
    professional_client_id
    |> get_latest_intake()
    |> with_pregnancy_signal(professional_client_id)
    |> Anthropometrics.current(list_consultation_notes(professional_client_id), today)
  end

  @doc """
  The intake with `pregnancy_signal` set from elsewhere on the file (9-A): a
  linked gestational-diabetes condition puts the file in pregnancy mode even
  before weeks are entered (`Pregnancy.pregnant?/2`). `nil` passes through.
  """
  def with_pregnancy_signal(nil, _professional_client_id), do: nil

  def with_pregnancy_signal(%ClientIntake{} = intake, professional_client_id) do
    cond do
      gestational_diabetes_linked?(professional_client_id) ->
        %{intake | pregnancy_signal: "gdm_condition"}

      match?(%{status: "pregnant"}, reported_pregnancy(professional_client_id)) ->
        %{intake | pregnancy_signal: "questionnaire"}

      true ->
        intake
    end
  end

  @doc """
  What the client answered in the questionnaire about pregnancy (9-A):
  `%{status: "pregnant" | "breastfeeding", weeks: integer | nil, key}`, or nil
  when they said no, didn't answer, haven't given clinical-data consent, or
  the nutritionist dismissed that answer (`key` in `allergy_dismissed`).
  """
  def reported_pregnancy(nil), do: nil

  def reported_pregnancy(professional_client_id) do
    with %ProfessionalClient{user_id: user_id} = record when not is_nil(user_id) <-
           Repo.get(ProfessionalClient, professional_client_id),
         true <- clinical_consent_granted?(user_id),
         %{"pregnancy" => answer} = answers <-
           Mehungry.Onboarding.answers_by_source_key("professional_client", record.id, [
             "pregnancy",
             "pregnancy_weeks"
           ]),
         [status] when status in ["pregnant", "breastfeeding"] <- answer.selected_options do
      weeks =
        case answers["pregnancy_weeks"] do
          %{value_text: text} when is_binary(text) ->
            case Integer.parse(String.trim(text)) do
              {w, _} when w in 1..42 -> w
              _ -> nil
            end

          _ ->
            nil
        end

      key = "pregnancy:#{status}"

      if key in (record.allergy_dismissed || []),
        do: nil,
        else: %{status: status, weeks: if(status == "pregnant", do: weeks), key: key}
    else
      _ -> nil
    end
  end

  @doc "Dismisses the client's pregnancy answer on the file (9-A)."
  def dismiss_reported_pregnancy(%ProfessionalClient{} = record, key) when is_binary(key) do
    record
    |> Ecto.Changeset.change(
      allergy_dismissed: Enum.uniq((record.allergy_dismissed || []) ++ [key])
    )
    |> update_file_logged("details_edited")
  end

  @doc """
  `%{user_id => IANA zone}` for clients whose zone is known from their
  profile's country (10-D: the nutritionist's lists name it when it differs
  from the practice's).
  """
  def client_zones([]), do: %{}

  def client_zones(user_ids) when is_list(user_ids) do
    from(p in Mehungry.Accounts.UserProfile,
      where: p.user_id in ^Enum.uniq(user_ids) and not is_nil(p.country),
      select: {p.user_id, p.country}
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn {id, country}, acc ->
      case Mehungry.Time.country_zone(country) do
        nil -> acc
        zone -> Map.put(acc, id, zone)
      end
    end)
  end

  @doc "Whether any nutritionist has `user_id` on the gestational-diabetes phase (9-A)."
  def gdm_phase_for_user?(user_id) do
    Repo.exists?(
      from(c in ProfessionalClient,
        where: c.user_id == ^user_id and c.dietary_phase == "gestational_diabetes"
      )
    )
  end

  @doc "Whether a gestational-diabetes condition is linked to the file (9-A)."
  def gestational_diabetes_linked?(nil), do: false

  def gestational_diabetes_linked?(professional_client_id) do
    Repo.exists?(
      from(c in Condition,
        join: cc in ClientCondition,
        on: cc.condition_id == c.id,
        where: cc.professional_client_id == ^professional_client_id,
        where: ilike(c.name, "%gestational%") or like(c.icd10_code, "O24%")
      )
    )
  end

  def list_intakes(professional_client_id) do
    Repo.all(
      from(i in ClientIntake,
        where: i.professional_client_id == ^professional_client_id,
        order_by: [desc_nulls_last: i.assessed_on, desc: i.inserted_at]
      )
    )
  end

  def create_intake(attrs) do
    %ClientIntake{}
    |> ClientIntake.changeset(attrs)
    |> Repo.insert()
    |> log_file_change("intake_added")
    |> tap(&link_gdm_from_intake/1)
  end

  def update_intake(%ClientIntake{} = intake, attrs) do
    intake
    |> ClientIntake.changeset(attrs)
    |> update_file_logged("intake_edited")
    |> tap(&link_gdm_from_intake/1)
  end

  # Gestational diabetes is one fact (10-C): ticking it on the intake links the
  # condition, so the file's conditions, the Clients list and the phase offer
  # agree with the Pregnancy card. Unticking leaves the condition (the
  # nutritionist removes it there).
  defp link_gdm_from_intake({:ok, %ClientIntake{gestational_diabetes: true} = intake}) do
    case gestational_diabetes_condition() do
      %Condition{id: id} -> add_client_condition(intake.professional_client_id, id)
      nil -> :ok
    end
  end

  defp link_gdm_from_intake(_result), do: :ok

  defp gestational_diabetes_condition do
    Repo.one(
      from(c in Condition,
        where: like(c.icd10_code, "O24%") or ilike(c.name, "%gestational%"),
        order_by: [asc: c.id],
        limit: 1
      )
    )
  end

  def change_intake(%ClientIntake{} = intake, attrs \\ %{}) do
    ClientIntake.changeset(intake, attrs)
  end

  # ── Consultation notes ──────────────────────────────────────────────────────────

  @doc "Lists a client's consultation notes, oldest visit first (chronological timeline)."
  def list_consultation_notes(professional_client_id) do
    Repo.all(
      from(n in ConsultationNote,
        where: n.professional_client_id == ^professional_client_id,
        order_by: [asc_nulls_last: n.visit_date, asc: n.visit_number, asc: n.inserted_at],
        preload: [appointment: :service]
      )
    )
  end

  # Hip is `glutes_cm` (the same WHO site); the waist-to-hip ratio is computed.
  # Hands/feet stay last for the readings taken before the standard sites (P2-06).
  @measurement_metrics [
    :weight_kg,
    :body_fat_percentage,
    :waist_cm,
    :glutes_cm,
    :waist_hip_ratio,
    :muscle_mass_kg,
    :arm_cm,
    :thigh_cm,
    :calf_cm,
    :bmi,
    :bmr_kcal,
    :bp_systolic,
    :bp_diastolic,
    :hands_cm,
    :feet_cm
  ]

  @doc """
  The body metrics tracked longitudinally per client. Order is the preferred
  display order for the progress-chart metric selector.
  """
  def measurement_metrics, do: @measurement_metrics

  @doc """
  A client's dated body-measurement points, merged from both sources — each
  `ClientIntake` (`assessed_on`) and each `ConsultationNote` (`visit_date`).
  Each point carries every metric present at that date
  (`#{inspect(@measurement_metrics)}`); metrics a source doesn't track are `nil`
  (intakes only carry `weight_kg`/`bmi`/`bmr_kcal`). Points missing a date or
  carrying no metric at all are dropped. Returns
  `[%{date: ~D[...], source: :intake | :visit, <metric> => number | nil}, ...]`
  sorted ascending by date, suitable for plotting a progress trend.
  """
  def measurement_history(professional_client_id) do
    intakes =
      professional_client_id
      |> list_intakes()
      |> Enum.map(fn i ->
        %{
          date: i.assessed_on,
          source: :intake,
          weight_kg: i.weight_kg,
          body_fat_percentage: nil,
          waist_cm: nil,
          muscle_mass_kg: nil,
          hands_cm: nil,
          glutes_cm: nil,
          feet_cm: nil,
          arm_cm: nil,
          thigh_cm: nil,
          calf_cm: nil,
          waist_hip_ratio: nil,
          bmi: i.bmi,
          bmr_kcal: i.bmr_kcal,
          bp_systolic: nil,
          bp_diastolic: nil
        }
      end)

    visits =
      professional_client_id
      |> list_consultation_notes()
      |> Enum.map(fn n ->
        %{
          date: n.visit_date,
          source: :visit,
          weight_kg: n.weight_kg,
          body_fat_percentage: n.body_fat_percentage,
          waist_cm: n.waist_cm,
          muscle_mass_kg: n.muscle_mass_kg,
          hands_cm: n.hands_cm,
          glutes_cm: n.glutes_cm,
          feet_cm: n.feet_cm,
          arm_cm: n.arm_cm,
          thigh_cm: n.thigh_cm,
          calf_cm: n.calf_cm,
          waist_hip_ratio: Anthropometrics.waist_hip_ratio(n.waist_cm, n.glutes_cm),
          bmi: n.bmi,
          bmr_kcal: n.bmr_kcal,
          bp_systolic: n.bp_systolic,
          bp_diastolic: n.bp_diastolic
        }
      end)

    (intakes ++ visits)
    |> Enum.filter(&(&1.date && Enum.any?(@measurement_metrics, fn m -> &1[m] end)))
    |> Enum.sort_by(& &1.date, Date)
  end

  @doc """
  A client's dated weight points — the `weight_kg`-only slice of
  `measurement_history/1`, kept for callers that plot weight alone. Returns
  `[%{date: ~D[...], weight_kg: float, source: :intake | :visit}, ...]`.
  """
  def weight_history(professional_client_id) do
    professional_client_id
    |> measurement_history()
    |> Enum.filter(& &1.weight_kg)
    |> Enum.map(&Map.take(&1, [:date, :weight_kg, :source]))
  end

  @doc """
  A user's own body-measurement history across **every** nutritionist who keeps a
  file on them — the client-facing progress feed. Aggregates
  `measurement_history/1` over all `ProfessionalClient` records for `user_id`
  (no professional scope), sorted by date. Pass only the viewer's own id.
  """
  def measurement_history_for_user(user_id) do
    ProfessionalClient
    |> where([c], c.user_id == ^user_id)
    |> Repo.all()
    |> Enum.flat_map(&measurement_history(&1.id))
    |> Enum.sort_by(& &1.date, Date)
  end

  @doc """
  Static reference values the progress chart draws goal lines / healthy bands
  from, pulled from the client's latest `ClientIntake`: `height_m` (→ healthy
  weight range via BMI 18.5–24.9), `sex` (→ body-fat healthy band) and
  `ideal_weight_kg` (→ weight goal line). No intake → empty map (the chart simply
  omits the bands/goal). See `MehungryWeb.MeasurementChart`.
  """
  def measurement_context(professional_client_id) do
    case get_latest_intake(professional_client_id) do
      nil -> %{}
      intake -> intake |> with_pregnancy_signal(professional_client_id) |> intake_context()
    end
  end

  @doc """
  The user-facing counterpart to `measurement_context/1`: the reference values
  from the viewer's most-recently-assessed intake across every nutritionist who
  keeps a file on them. Pass only the viewer's own id.
  """
  def measurement_context_for_user(user_id) do
    ProfessionalClient
    |> where([c], c.user_id == ^user_id)
    |> Repo.all()
    |> Enum.map(&(&1.id |> get_latest_intake() |> with_pregnancy_signal(&1.id)))
    |> Enum.reject(&is_nil/1)
    |> Enum.sort_by(&(&1.assessed_on || ~D[0001-01-01]), {:desc, Date})
    |> case do
      [intake | _] -> intake_context(intake)
      [] -> %{}
    end
  end

  defp intake_context(intake) do
    %{
      height_m: intake.height_m,
      sex: intake.sex,
      ideal_weight_kg: intake.ideal_weight_kg,
      # Which way weight progress runs (7-I): the dashboard colours by it.
      goal_type: intake.goal_type,
      # Under 18 (8-F): no adult healthy bands on the charts.
      child: Mehungry.Professionals.Paediatrics.paediatric?(intake.age),
      # In pregnancy (8-G) weight is meant to rise: no adult healthy bands.
      pregnant: Mehungry.Professionals.Pregnancy.pregnant?(intake),
      # 9-A: what the IOM 2009 gain band on the weight chart is drawn from.
      pregnancy:
        Mehungry.Professionals.Pregnancy.pregnant?(intake) &&
          Map.take(intake, [
            :pre_pregnancy_weight_kg,
            :height_m,
            :pregnancy_weeks,
            :assessed_on,
            :due_date
          ])
    }
  end

  @doc """
  The consultation note already logged for a given appointment, if any.

  Used by the "Log measurement" flow so a second log for the same meeting
  pre-fills and updates the existing note instead of inserting a duplicate.
  Returns `nil` when no note has been logged for the appointment yet.
  """
  def get_consultation_note_by_appointment(nil), do: nil

  def get_consultation_note_by_appointment(appointment_id) do
    Repo.one(
      from(n in ConsultationNote,
        where: n.appointment_id == ^appointment_id,
        order_by: [desc: n.inserted_at],
        limit: 1
      )
    )
  end

  def create_consultation_note(attrs) do
    %ConsultationNote{}
    |> ConsultationNote.create_changeset(fill_measurement_energy(attrs))
    |> validate_note_appointment()
    |> Repo.insert()
    |> log_visit("visit_added", true)
  end

  # A note may only link an appointment that is actually this record's meeting:
  # same professional, booked with the record's platform user. The FK alone
  # would accept any professional's appointment id arriving from the visit
  # form — and `list_consultation_notes/1` preloads `:appointment`, so an
  # unchecked id would render another professional's appointment on the page.
  defp validate_note_appointment(changeset) do
    with id when not is_nil(id) <- Ecto.Changeset.get_change(changeset, :appointment_id),
         pcid when not is_nil(pcid) <-
           Ecto.Changeset.get_field(changeset, :professional_client_id) do
      record = Repo.get(ProfessionalClient, pcid)
      appointment = Repo.get(Appointment, id)

      if record && appointment && appointment.professional_id == record.professional_id &&
           appointment.client_id == record.user_id do
        changeset
      else
        Ecto.Changeset.add_error(changeset, :appointment_id, "is not this client's appointment")
      end
    else
      _ -> changeset
    end
  end

  @doc """
  Logs the measurement note for an appointment as a single source of truth.

  There must be at most one consultation note per meeting. When none exists a
  note is created; when one or more exist (duplicates can linger from before
  the single-note rule) the most recent is **updated** and every other note for
  that appointment is **deleted** in the same transaction, so after an update
  exactly one note remains. Falls back to a plain create when `appointment_id`
  is missing. Returns `{:ok, note}` / `{:error, changeset}`.
  """
  def upsert_consultation_note_for_appointment(attrs) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    case attrs["appointment_id"] do
      blank when blank in [nil, ""] ->
        create_consultation_note(attrs)

      appointment_id ->
        notes =
          Repo.all(
            from(n in ConsultationNote,
              where: n.appointment_id == ^appointment_id,
              order_by: [desc: n.inserted_at, desc: n.id]
            )
          )

        case notes do
          [] ->
            create_consultation_note(attrs)

          [latest | stale] ->
            Repo.transaction(fn ->
              Enum.each(stale, &Repo.delete!/1)

              case update_consultation_note(latest, attrs) do
                {:ok, note} -> note
                {:error, changeset} -> Repo.rollback(changeset)
              end
            end)
        end
    end
  end

  def update_consultation_note(%ConsultationNote{} = note, attrs) do
    # The note's own file, never one named in the params (S1-04): it picks the
    # intake BMI/BMR are derived from.
    attrs =
      attrs
      |> Map.new(fn {k, v} -> {to_string(k), v} end)
      |> Map.put("professional_client_id", note.professional_client_id)

    changeset =
      note
      |> ConsultationNote.changeset(fill_measurement_energy(attrs))
      |> validate_note_appointment()

    changeset
    |> Repo.update()
    |> log_visit("visit_edited", changeset.changes != %{})
  end

  # Fills `bmi` / `bmr_kcal` that the caller left blank, derived from the client's
  # latest intake (height_m / sex / age) + the note's measured weight. Mirrors
  # `ClientIntake.maybe_fill_energy/1`'s never-overwrite rule, but lives here
  # because the inputs span two rows (the note has weight; the intake has the
  # rest). No intake → nothing to derive → measured values saved as-is.
  defp fill_measurement_energy(attrs) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    with pcid when not is_nil(pcid) <- attrs["professional_client_id"],
         %ClientIntake{} = intake <- get_latest_intake(pcid) do
      derived =
        Anthropometrics.compute(%{
          height_m: intake.height_m,
          weight_kg: attrs["weight_kg"],
          sex: intake.sex,
          age: intake.age
        })

      attrs
      |> put_blank("bmi", derived[:bmi])
      |> put_blank("bmr_kcal", derived[:bmr_kcal])
    else
      _ -> attrs
    end
  end

  defp put_blank(attrs, _key, nil), do: attrs

  defp put_blank(attrs, key, value) do
    case attrs[key] do
      blank when blank in [nil, ""] -> Map.put(attrs, key, value)
      _present -> attrs
    end
  end

  def delete_consultation_note(%ConsultationNote{} = note) do
    note
    |> Repo.delete()
    |> log_visit("visit_deleted", true)
  end

  def change_consultation_note(%ConsultationNote{} = note, attrs \\ %{}) do
    ConsultationNote.changeset(note, attrs)
  end

  @doc """
  Imports a dietary-history CSV export (Google Sheets format) into a new client
  record with its intake and consultation notes, all owned by `professional_id`.

  `opts` must include a `:user_id` — a record is never headless (see
  `DietaryHistory.Importer.import_csv/3`). Delegates to `DietaryHistory.Importer`.
  """
  def import_dietary_history(professional_id, csv_content, opts \\ []) do
    DietaryHistory.Importer.import_csv(professional_id, csv_content, opts)
  end
end
