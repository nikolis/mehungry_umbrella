defmodule Mehungry.Accounts do
  @moduledoc """
  Facade for the Accounts context.

  The implementation is split by concern into sub-modules; every public
  function remains callable through this module so existing call sites keep
  working. New code may call the sub-modules directly:

    * `Mehungry.Accounts.Auth` — email/password auth, sessions, confirmation
    * `Mehungry.Accounts.OAuth` — third-party auth and provider tokens
    * `Mehungry.Accounts.Profiles` — user profiles, language, counts
    * `Mehungry.Accounts.Rules` — category/ingredient dietary rules
    * `Mehungry.Accounts.Admin` — lookups, listings, deletion, alias dedupe
    * `Mehungry.Accounts.UserContent` — saved recipes/posts and follows
    * `Mehungry.Accounts.Grading` — personalized recipe grading
    * `Mehungry.Accounts.Acquisition` — first-touch marketing attribution at sign-up
    * `Mehungry.Accounts.TwoFactor` — optional two-step login (authenticator app)
  """

  alias Mehungry.Accounts.{
    Acquisition,
    Admin,
    Auth,
    OAuth,
    Profiles,
    Rules,
    TwoFactor,
    UserNotifier
  }

  # ── Two-step login (TOTP) ──────────────────────────────────────────────
  defdelegate two_factor_enabled?(user), to: TwoFactor
  defdelegate get_two_factor(user), to: TwoFactor
  defdelegate begin_two_factor_setup(user), to: TwoFactor
  defdelegate two_factor_otpauth_uri(user, totp), to: TwoFactor
  defdelegate two_factor_manual_key(totp), to: TwoFactor
  defdelegate recovery_codes_left(totp), to: TwoFactor
  defdelegate confirm_two_factor(user, code), to: TwoFactor
  defdelegate verify_two_factor(user, code), to: TwoFactor
  defdelegate disable_two_factor(user, code), to: TwoFactor

  # ── Android beta opt-in invite ─────────────────────────────────────────
  defdelegate deliver_android_beta_invite(recipient, opts \\ []), to: UserNotifier
  defdelegate android_beta_email_html(opts \\ []), to: UserNotifier
  defdelegate android_beta_opt_in_url(), to: UserNotifier
  defdelegate android_beta_group_email(), to: UserNotifier
  defdelegate android_beta_current_version(), to: UserNotifier
  defdelegate deliver_trial_welcome(recipient, unsubscribe_url), to: UserNotifier
  defdelegate deliver_trial_welcome(recipient, unsubscribe_url, platforms), to: UserNotifier

  defdelegate deliver_nutritionist_waitlist_confirmation(recipient, locale, remove_url),
    to: UserNotifier

  # ── Follow-up reminders (outside review D-7) ──────────────────────────
  defdelegate deliver_visit_note_reminder(email, sessions, tz, cta_url, locale \\ "en"),
    to: UserNotifier

  defdelegate deliver_logging_nudge(email, professional_name, days, cta_url, locale \\ "en"),
    to: UserNotifier

  defdelegate deliver_quiet_clients_digest(email, clients, cta_url, locale \\ "en"),
    to: UserNotifier

  defdelegate deliver_client_onboarding_invite(
                recipient,
                professional_name,
                claim_url,
                personal_message \\ nil,
                locale \\ "en",
                opts \\ []
              ),
              to: UserNotifier

  # ── Marketing attribution ──────────────────────────────────────────────

  defdelegate record_signup_acquisition(user, method, data, opts \\ []),
    to: Acquisition,
    as: :record_signup

  defdelegate signups_by_source(days \\ 30), to: Acquisition

  # ── Admin / lookups ────────────────────────────────────────────────────

  defdelegate get_user_by_email(email), to: Admin
  defdelegate get_user_by_canonical_email(email), to: Admin
  defdelegate get_user!(id), to: Admin
  defdelegate get_user(id), to: Admin
  defdelegate list_users(filters \\ %{}), to: Admin
  defdelegate count_users(), to: Admin
  defdelegate dedupe_alias_accounts(opts \\ []), to: Admin
  defdelegate delete_user(user), to: Admin
  defdelegate admin?(user), to: Admin
  defdelegate display_name(user), to: Admin

  # ── Email/password auth ────────────────────────────────────────────────

  defdelegate get_user_by_email_and_password(email, password), to: Auth
  defdelegate register_user(attrs), to: Auth
  defdelegate set_signup_plan(user, plan), to: Auth
  defdelegate consume_signup_plan(user), to: Auth
  defdelegate change_user_registration(user, attrs \\ %{}), to: Auth
  defdelegate create_managed_client(attrs), to: Auth
  defdelegate managed_unclaimed?(user), to: Auth
  defdelegate placeholder_email?(email), to: Auth
  defdelegate revoke_claim_tokens(user), to: Auth
  defdelegate build_managed_client_claim_token(user, opts \\ []), to: Auth
  defdelegate get_managed_user_by_claim_token(token), to: Auth
  defdelegate change_user_claim(user, attrs \\ %{}), to: Auth
  defdelegate claim_managed_account(token, attrs), to: Auth
  defdelegate claim_managed_account_with_oauth(token, oauth_attrs), to: Auth
  defdelegate change_user_email(user, attrs \\ %{}), to: Auth
  defdelegate apply_user_email(user, password, attrs), to: Auth
  defdelegate update_user_email(user, token), to: Auth

  defdelegate deliver_update_email_instructions(user, current_email, update_email_url_fun),
    to: Auth

  defdelegate change_user_password(user, attrs \\ %{}), to: Auth
  defdelegate update_user_password(user, password, attrs), to: Auth
  defdelegate generate_user_session_token(user), to: Auth
  defdelegate get_user_by_session_token(token), to: Auth
  defdelegate delete_session_token(token), to: Auth
  defdelegate generate_extension_token(user), to: Auth
  defdelegate get_user_by_extension_token(token), to: Auth
  defdelegate delete_extension_token(token), to: Auth
  defdelegate delete_extension_tokens(user), to: Auth
  defdelegate count_extension_tokens(user), to: Auth
  defdelegate deliver_user_confirmation_instructions(user, confirmation_url_fun), to: Auth

  defdelegate deliver_user_confirmation_instructions(user, confirmation_url_fun, locale), to: Auth
  defdelegate confirm_user(token), to: Auth
  defdelegate confirm_user_multi(user), to: Auth
  defdelegate deliver_user_reset_password_instructions(user, reset_password_url_fun), to: Auth
  defdelegate get_user_by_reset_password_token(token), to: Auth
  defdelegate reset_user_password(user, attrs), to: Auth

  # ── OAuth ──────────────────────────────────────────────────────────────

  defdelegate get_user_tokens(user, domain), to: OAuth
  defdelegate put_user_token(user, token, domain), to: OAuth
  defdelegate update_user(user, attrs), to: OAuth
  defdelegate update_user_tokens(user, attrs), to: OAuth
  defdelegate register_3rd_party_user(attrs), to: OAuth
  defdelegate verify_3rd_party_user_changes(auth, user), to: OAuth
  defdelegate find_or_create(auth), to: OAuth
  defdelegate find_or_create_from_profile(profile), to: OAuth
  defdelegate oauth_profile(auth), to: OAuth
  defdelegate maybe_confirm_user(user), to: OAuth

  # ── Profiles ───────────────────────────────────────────────────────────

  @doc "Sets the person's own name (9-F: asked on the nutritionist hub)."
  def set_user_name(%Mehungry.Accounts.User{} = user, name) do
    user
    |> Mehungry.Accounts.User.name_changeset(%{name: name})
    |> Mehungry.Repo.update()
  end

  defdelegate list_user_profiles(), to: Profiles
  defdelegate get_user_profile!(id), to: Profiles
  defdelegate get_user_profile_by_user_id(id), to: Profiles
  defdelegate create_user_profile(attrs \\ %{}), to: Profiles
  defdelegate create_user_profile_if_needed(user), to: Profiles
  defdelegate update_user_profile(user_profile, attrs), to: Profiles
  defdelegate update_user_language(profile, lang), to: Profiles
  defdelegate set_profile_type(profile, type), to: Profiles
  defdelegate content_creator?(profile), to: Profiles
  defdelegate set_followed_blueprint(profile, blueprint_id), to: Profiles
  defdelegate set_avoid_foods(profile, foods), to: Profiles
  defdelegate diet_category_rules(user_id, diet, lactose?), to: Profiles
  defdelegate rebuild_diet_category_rules(profile), to: Profiles
  defdelegate clean_food_list(foods), to: Profiles
  defdelegate get_user_language(user_id), to: Profiles
  defdelegate delete_user_profile(user_profile), to: Profiles
  defdelegate change_user_profile(user_profile, attrs \\ %{}), to: Profiles
  defdelegate diet_mode(user_or_id), to: Profiles
  defdelegate diet_mode_for_diet(diet), to: Profiles
  defdelegate get_user_essentials(user), to: Profiles
  defdelegate count_user_following(user_id), to: Profiles
  defdelegate count_user_followers(user_id), to: Profiles
  defdelegate count_user_saved_recipes(user_id), to: Profiles

  # ── Food preferences, safety + kitchen (onboarding steps 2–4) ──────────

  defdelegate food_preference_levels(user_id),
    to: Mehungry.Accounts.FoodPreferences,
    as: :levels_for_user

  defdelegate set_food_preference(user_id, food_id, level),
    to: Mehungry.Accounts.FoodPreferences,
    as: :set_level

  defdelegate put_food_preferences(user_id, levels),
    to: Mehungry.Accounts.FoodPreferences,
    as: :put_levels

  defdelegate update_food_safety(profile_or_user_id, attrs),
    to: Mehungry.Accounts.FoodPreferences,
    as: :update_safety

  defdelegate food_preferences_summary(user_id),
    to: Mehungry.Accounts.FoodPreferences,
    as: :summary

  defdelegate food_preferences_complete?(user_id),
    to: Mehungry.Accounts.FoodPreferences,
    as: :complete?

  # ── Dietary rules ──────────────────────────────────────────────────────

  defdelegate list_user_category_rules(), to: Rules
  defdelegate get_user_category_rule!(id), to: Rules
  defdelegate create_user_category_rule(attrs \\ %{}), to: Rules
  defdelegate update_user_category_rule(user_category_rule, attrs), to: Rules
  defdelegate delete_user_category_rule(user_category_rule), to: Rules
  defdelegate change_user_category_rule(user_category_rule, attrs \\ %{}), to: Rules
  defdelegate list_user_ingredient_rules(), to: Rules
  defdelegate get_user_ingredient_rule!(id), to: Rules
  defdelegate create_user_ingredient_rule(attrs \\ %{}), to: Rules
  defdelegate update_user_ingredient_rule(user_ingredient_rule, attrs), to: Rules
  defdelegate delete_user_ingredient_rule(user_ingredient_rule), to: Rules
  defdelegate change_user_ingredient_rule(user_ingredient_rule, attrs \\ %{}), to: Rules
end
