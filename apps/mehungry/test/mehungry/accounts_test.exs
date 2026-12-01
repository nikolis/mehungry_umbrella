defmodule Mehungry.AccountsTest do
  use Mehungry.DataCase

  alias Mehungry.Accounts

  import Mehungry.AccountsFixtures
  alias Mehungry.Accounts.{User, UserToken}

  describe "set_followed_blueprint/2" do
    test "persists and clears the calendar's followed blueprint on the profile" do
      user = user_fixture()
      profile = Accounts.get_user_profile_by_user_id(user.id)

      {:ok, blueprint} =
        user.id
        |> Mehungry.MealBlueprints.default_blueprint_attrs("Test blueprint")
        |> Mehungry.MealBlueprints.create_blueprint()

      {:ok, updated} = Accounts.set_followed_blueprint(profile, blueprint.id)
      assert updated.followed_blueprint_id == blueprint.id
      # Survives a fresh read (persisted, not just in-struct).
      assert Accounts.get_user_profile_by_user_id(user.id).followed_blueprint_id == blueprint.id

      {:ok, cleared} = Accounts.set_followed_blueprint(updated, nil)
      assert cleared.followed_blueprint_id == nil
      assert Accounts.get_user_profile_by_user_id(user.id).followed_blueprint_id == nil
    end
  end

  describe "set_avoid_foods/2" do
    test "cleans and persists the personal avoid list" do
      user = user_fixture()
      profile = Accounts.get_user_profile_by_user_id(user.id)

      {:ok, updated} = Accounts.set_avoid_foods(profile, [" Onion ", "garlic", "Onion", ""])
      assert updated.avoid_foods == ["Onion", "garlic"]
      # Survives a fresh read.
      assert Accounts.get_user_profile_by_user_id(user.id).avoid_foods == ["Onion", "garlic"]
    end

    test "accepts a newline/comma-separated string" do
      user = user_fixture()
      profile = Accounts.get_user_profile_by_user_id(user.id)

      {:ok, updated} = Accounts.set_avoid_foods(profile, "onion\ngarlic, shellfish\n")
      assert updated.avoid_foods == ["onion", "garlic", "shellfish"]
    end

    test "clearing the list stores an empty array" do
      user = user_fixture()
      profile = Accounts.get_user_profile_by_user_id(user.id)

      {:ok, _} = Accounts.set_avoid_foods(profile, ["onion"])
      {:ok, cleared} = Accounts.set_avoid_foods(profile, "")
      assert cleared.avoid_foods == []
    end
  end

  describe "get_user_by_email/1" do
    test "does not return the user if the email does not exist" do
      refute Accounts.get_user_by_email("unknown@example.com")
    end

    test "returns the user if the email exists" do
      %{id: id} = user = user_fixture()
      assert %User{id: ^id} = Accounts.get_user_by_email(user.email)
    end
  end

  describe "User.canonical_email/1" do
    test "strips dots and +tags and normalizes googlemail for Gmail addresses" do
      assert User.canonical_email("R.uz.uf.i.w.owog8.21+promo@googlemail.com") ==
               "ruzufiwowog821@gmail.com"

      assert User.canonical_email("john.doe@gmail.com") == "johndoe@gmail.com"
      assert User.canonical_email("johndoe+anything@gmail.com") == "johndoe@gmail.com"
    end

    test "strips only +tags (keeps dots) for non-Gmail domains" do
      assert User.canonical_email("Jane.Doe+news@outlook.com") == "jane.doe@outlook.com"
    end

    test "returns a downcased string unchanged when there is no single @" do
      assert User.canonical_email("not-an-email") == "not-an-email"
    end
  end

  describe "get_user_by_canonical_email/1" do
    test "resolves any Gmail alias of a registered address to the same account" do
      %{id: id} = user_fixture(%{email: "aliashunter@gmail.com"})

      assert %User{id: ^id} =
               Accounts.get_user_by_canonical_email("a.lias.hunter+x@googlemail.com")
    end
  end

  describe "canonical email uniqueness on registration" do
    test "rejects a Gmail alias of an already-registered address" do
      _user = user_fixture(%{email: "aliashunter@gmail.com"})

      {:error, changeset} =
        Accounts.register_user(%{
          email: "a.lias.hunter+promo@gmail.com",
          password: valid_user_password()
        })

      assert %{canonical_email: [_ | _]} = errors_on(changeset)
    end
  end

  describe "dedupe_alias_accounts/1" do
    test "keeps the oldest account per inbox and deletes the aliases" do
      # Reproduce the pre-unique-index state: drop the index for this sandboxed
      # transaction so alias rows (which the index normally forbids) can exist.
      Mehungry.Repo.query!("DROP INDEX IF EXISTS users_canonical_email_index")

      now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
      older = NaiveDateTime.add(now, -3600)

      {2, _} =
        Mehungry.Repo.insert_all("users", [
          %{
            email: "a.lias.hunter+one@gmail.com",
            canonical_email: "aliashunter@gmail.com",
            inserted_at: now,
            updated_at: now
          },
          %{
            email: "aliashunter@gmail.com",
            canonical_email: "aliashunter@gmail.com",
            inserted_at: older,
            updated_at: older
          }
        ])

      keeper = Accounts.get_user_by_email("aliashunter@gmail.com")

      result = Accounts.dedupe_alias_accounts(dry_run: false)

      assert result.clusters == 1
      assert result.kept == [keeper.id]
      assert [%{email: "a.lias.hunter+one@gmail.com"}] = result.deleted

      assert Accounts.get_user_by_email("aliashunter@gmail.com")
      refute Accounts.get_user_by_email("a.lias.hunter+one@gmail.com")
    end

    test "dry run reports but deletes nothing" do
      Mehungry.Repo.query!("DROP INDEX IF EXISTS users_canonical_email_index")

      now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

      {2, _} =
        Mehungry.Repo.insert_all("users", [
          %{
            email: "dot.ted@gmail.com",
            canonical_email: "dotted@gmail.com",
            inserted_at: now,
            updated_at: now
          },
          %{
            email: "dotted@gmail.com",
            canonical_email: "dotted@gmail.com",
            inserted_at: now,
            updated_at: now
          }
        ])

      result = Accounts.dedupe_alias_accounts(dry_run: true)

      assert result.dry_run
      assert length(result.deleted) == 1
      # Nothing actually removed
      assert Accounts.get_user_by_email("dot.ted@gmail.com")
      assert Accounts.get_user_by_email("dotted@gmail.com")
    end
  end

  describe "get_user_by_email_and_password/2" do
    test "does not return the user if the email does not exist" do
      refute Accounts.get_user_by_email_and_password("unknown@example.com", "hello world!")
    end

    test "does not return the user if the password is not valid" do
      user = user_fixture()
      refute Accounts.get_user_by_email_and_password(user.email, "invalid")
    end

    test "returns the user if the email and password are valid" do
      %{id: id} = user = user_fixture()

      assert %User{id: ^id} =
               Accounts.get_user_by_email_and_password(user.email, valid_user_password())
    end
  end

  describe "get_user!/1" do
    test "raises if id is invalid" do
      assert_raise Ecto.NoResultsError, fn ->
        Accounts.get_user!(-1)
      end
    end

    test "returns the user with the given id" do
      %{id: id} = user = user_fixture()
      assert %User{id: ^id} = Accounts.get_user!(user.id)
    end
  end

  describe "register_user/1" do
    test "requires email and password to be set" do
      {:error, changeset} = Accounts.register_user(%{})

      assert %{
               password: ["can't be blank"],
               email: ["can't be blank"]
             } = errors_on(changeset)
    end

    test "validates email and password when given" do
      {:error, changeset} = Accounts.register_user(%{email: "not valid", password: "not valid"})

      assert %{
               email: ["must have the @ sign and no spaces"],
               password: ["should be at least 12 character(s)"]
             } = errors_on(changeset)
    end

    test "validates maximum values for email and password for security" do
      too_long = String.duplicate("db", 100)
      {:error, changeset} = Accounts.register_user(%{email: too_long, password: too_long})
      assert "should be at most 160 character(s)" in errors_on(changeset).email
      assert "should be at most 72 character(s)" in errors_on(changeset).password
    end

    test "validates email uniqueness" do
      %{email: email} = user_fixture()
      {:error, changeset} = Accounts.register_user(%{email: email})
      assert "has already been taken" in errors_on(changeset).email

      # Now try with the upper cased email too, to check that email case is ignored.
      {:error, changeset} = Accounts.register_user(%{email: String.upcase(email)})
      assert "has already been taken" in errors_on(changeset).email
    end

    test "registers users with a hashed password" do
      email = unique_user_email()
      {:ok, user} = Accounts.register_user(valid_user_attributes(email: email))
      assert user.email == email
      assert is_binary(user.hashed_password)
      assert is_nil(user.confirmed_at)
      assert is_nil(user.password)
    end
  end

  describe "signup plan" do
    test "set_signup_plan/2 stores the plan and consume_signup_plan/1 returns it once" do
      user = user_fixture()
      assert is_nil(Accounts.consume_signup_plan(user))

      assert {:ok, %{signup_plan: "pro"}} = Accounts.set_signup_plan(user, "pro")
      assert Accounts.consume_signup_plan(user) == "pro"
      assert is_nil(Accounts.consume_signup_plan(user))
      assert is_nil(Accounts.get_user!(user.id).signup_plan)
    end

    test "set_signup_plan/2 rejects an unknown plan" do
      assert {:error, changeset} = Accounts.set_signup_plan(user_fixture(), "enterprise")
      assert %{signup_plan: [_]} = errors_on(changeset)
    end
  end

  describe "change_user_registration/2" do
    test "returns a changeset" do
      assert %Ecto.Changeset{} = changeset = Accounts.change_user_registration(%User{})
      assert changeset.required == [:password, :email]
    end

    test "allows fields to be set" do
      email = unique_user_email()
      password = valid_user_password()

      changeset =
        Accounts.change_user_registration(
          %User{},
          valid_user_attributes(email: email, password: password)
        )

      assert changeset.valid?
      assert get_change(changeset, :email) == email
      assert get_change(changeset, :password) == password
      assert is_nil(get_change(changeset, :hashed_password))
    end
  end

  describe "change_user_email/2" do
    test "returns a user changeset" do
      assert %Ecto.Changeset{} = changeset = Accounts.change_user_email(%User{})
      assert changeset.required == [:email]
    end
  end

  describe "apply_user_email/3" do
    setup do
      %{user: user_fixture()}
    end

    test "requires email to change", %{user: user} do
      {:error, changeset} = Accounts.apply_user_email(user, valid_user_password(), %{})
      assert %{email: ["did not change"]} = errors_on(changeset)
    end

    test "validates email", %{user: user} do
      {:error, changeset} =
        Accounts.apply_user_email(user, valid_user_password(), %{email: "not valid"})

      assert %{email: ["must have the @ sign and no spaces"]} = errors_on(changeset)
    end

    test "validates maximum value for email for security", %{user: user} do
      too_long = String.duplicate("db", 100)

      {:error, changeset} =
        Accounts.apply_user_email(user, valid_user_password(), %{email: too_long})

      assert "should be at most 160 character(s)" in errors_on(changeset).email
    end

    test "validates email uniqueness", %{user: user} do
      %{email: email} = user_fixture()

      {:error, changeset} =
        Accounts.apply_user_email(user, valid_user_password(), %{email: email})

      assert "has already been taken" in errors_on(changeset).email
    end

    test "validates current password", %{user: user} do
      {:error, changeset} =
        Accounts.apply_user_email(user, "invalid", %{email: unique_user_email()})

      assert %{current_password: ["is not valid"]} = errors_on(changeset)
    end

    test "applies the email without persisting it", %{user: user} do
      email = unique_user_email()
      {:ok, user} = Accounts.apply_user_email(user, valid_user_password(), %{email: email})
      assert user.email == email
      assert Accounts.get_user!(user.id).email != email
    end
  end

  describe "deliver_update_email_instructions/3" do
    setup do
      %{user: user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Accounts.deliver_update_email_instructions(user, "current@example.com", url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "change:current@example.com"
    end
  end

  describe "update_user_email/2" do
    setup do
      user = user_fixture()
      email = unique_user_email()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_update_email_instructions(%{user | email: email}, user.email, url)
        end)

      %{user: user, token: token, email: email}
    end

    test "updates the email with a valid token", %{user: user, token: token, email: email} do
      assert Accounts.update_user_email(user, token) == :ok
      changed_user = Repo.get!(User, user.id)
      assert changed_user.email != user.email
      assert changed_user.email == email
      assert changed_user.confirmed_at
      assert changed_user.confirmed_at != user.confirmed_at
      refute Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email with invalid token", %{user: user} do
      assert Accounts.update_user_email(user, "oops") == :error
      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email if user email changed", %{user: user, token: token} do
      assert Accounts.update_user_email(%{user | email: "current@example.com"}, token) == :error
      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email if token expired", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      assert Accounts.update_user_email(user, token) == :error
      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "change_user_password/2" do
    test "returns a user changeset" do
      assert %Ecto.Changeset{} = changeset = Accounts.change_user_password(%User{})
      assert changeset.required == [:password]
    end

    test "allows fields to be set" do
      changeset =
        Accounts.change_user_password(%User{}, %{
          "password" => "new valid password"
        })

      assert changeset.valid?
      assert get_change(changeset, :password) == "new valid password"
      assert is_nil(get_change(changeset, :hashed_password))
    end
  end

  describe "update_user_password/3" do
    setup do
      %{user: user_fixture()}
    end

    test "validates password", %{user: user} do
      {:error, changeset} =
        Accounts.update_user_password(user, valid_user_password(), %{
          password: "not valid",
          password_confirmation: "another"
        })

      assert %{
               password: ["should be at least 12 character(s)"],
               password_confirmation: ["does not match password"]
             } = errors_on(changeset)
    end

    test "validates maximum values for password for security", %{user: user} do
      too_long = String.duplicate("db", 100)

      {:error, changeset} =
        Accounts.update_user_password(user, valid_user_password(), %{password: too_long})

      assert "should be at most 72 character(s)" in errors_on(changeset).password
    end

    test "validates current password", %{user: user} do
      {:error, changeset} =
        Accounts.update_user_password(user, "invalid", %{password: valid_user_password()})

      assert %{current_password: ["is not valid"]} = errors_on(changeset)
    end

    test "updates the password", %{user: user} do
      {:ok, user} =
        Accounts.update_user_password(user, valid_user_password(), %{
          password: "new valid password"
        })

      assert is_nil(user.password)
      assert Accounts.get_user_by_email_and_password(user.email, "new valid password")
    end

    test "deletes all tokens for the given user", %{user: user} do
      _ = Accounts.generate_user_session_token(user)

      {:ok, _} =
        Accounts.update_user_password(user, valid_user_password(), %{
          password: "new valid password"
        })

      refute Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "generate_user_session_token/1" do
    setup do
      %{user: user_fixture()}
    end

    test "generates a token", %{user: user} do
      token = Accounts.generate_user_session_token(user)
      assert user_token = Repo.get_by(UserToken, token: token)
      assert user_token.context == "session"

      # Creating the same token for another user should fail
      assert_raise Ecto.ConstraintError, fn ->
        Repo.insert!(%UserToken{
          token: user_token.token,
          user_id: user_fixture().id,
          context: "session"
        })
      end
    end
  end

  describe "get_user_by_session_token/1" do
    setup do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      %{user: user, token: token}
    end

    test "returns user by token", %{user: user, token: token} do
      assert session_user = Accounts.get_user_by_session_token(token)
      assert session_user.id == user.id
    end

    test "does not return user for invalid token" do
      refute Accounts.get_user_by_session_token("oops")
    end

    test "does not return user for expired token", %{token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      refute Accounts.get_user_by_session_token(token)
    end
  end

  describe "delete_session_token/1" do
    test "deletes the token" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      assert Accounts.delete_session_token(token) == :ok
      refute Accounts.get_user_by_session_token(token)
    end
  end

  describe "deliver_user_confirmation_instructions/2" do
    setup do
      %{user: user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_confirmation_instructions(user, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "confirm"
    end
  end

  describe "confirm_user/1" do
    setup do
      user = user_fixture()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_confirmation_instructions(user, url)
        end)

      %{user: user, token: token}
    end

    test "confirms the email with a valid token", %{user: user, token: token} do
      assert {:ok, confirmed_user} = Accounts.confirm_user(token)
      assert confirmed_user.confirmed_at
      assert confirmed_user.confirmed_at != user.confirmed_at
      assert Repo.get!(User, user.id).confirmed_at
      refute Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not confirm with invalid token", %{user: user} do
      assert Accounts.confirm_user("oops") == :error
      refute Repo.get!(User, user.id).confirmed_at
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not confirm email if token expired", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      assert Accounts.confirm_user(token) == :error
      refute Repo.get!(User, user.id).confirmed_at
      assert Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "deliver_user_reset_password_instructions/2" do
    setup do
      %{user: user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_reset_password_instructions(user, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "reset_password"
    end
  end

  describe "get_user_by_reset_password_token/1" do
    setup do
      user = user_fixture()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_reset_password_instructions(user, url)
        end)

      %{user: user, token: token}
    end

    test "returns the user with valid token", %{user: %{id: id}, token: token} do
      assert %User{id: ^id} = Accounts.get_user_by_reset_password_token(token)
      assert Repo.get_by(UserToken, user_id: id)
    end

    test "does not return the user with invalid token", %{user: user} do
      refute Accounts.get_user_by_reset_password_token("oops")
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not return the user if token expired", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      refute Accounts.get_user_by_reset_password_token(token)
      assert Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "reset_user_password/2" do
    setup do
      %{user: user_fixture()}
    end

    test "validates password", %{user: user} do
      {:error, changeset} =
        Accounts.reset_user_password(user, %{
          password: "not valid",
          password_confirmation: "another"
        })

      assert %{
               password: ["should be at least 12 character(s)"],
               password_confirmation: ["does not match password"]
             } = errors_on(changeset)
    end

    test "validates maximum values for password for security", %{user: user} do
      too_long = String.duplicate("db", 100)
      {:error, changeset} = Accounts.reset_user_password(user, %{password: too_long})
      assert "should be at most 72 character(s)" in errors_on(changeset).password
    end

    test "updates the password", %{user: user} do
      {:ok, updated_user} = Accounts.reset_user_password(user, %{password: "new valid password"})
      assert is_nil(updated_user.password)
      assert Accounts.get_user_by_email_and_password(user.email, "new valid password")
    end

    test "deletes all tokens for the given user", %{user: user} do
      _ = Accounts.generate_user_session_token(user)
      {:ok, _} = Accounts.reset_user_password(user, %{password: "new valid password"})
      refute Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "inspect/2" do
    test "does not include password" do
      refute inspect(%User{password: "123456"}) =~ "password: \"123456\""
    end
  end

  describe "daily_calorie_target on user profile" do
    test "persists a valid target and rejects out-of-range values" do
      user = user_fixture()
      {:ok, profile} = Accounts.create_user_profile(%{user_id: user.id})

      assert {:ok, updated} =
               Accounts.update_user_profile(profile, %{daily_calorie_target: 2000})

      assert updated.daily_calorie_target == 2000

      assert {:error, changeset} =
               Accounts.update_user_profile(profile, %{daily_calorie_target: 0})

      assert %{daily_calorie_target: [_ | _]} = errors_on(changeset)
    end
  end

  """
  describe "user_category_rules" do
    alias Mehungry.Accounts.UserCategoryRule

    import Mehungry.AccountsFixtures

    @invalid_attrs %{}

    test "list_user_category_rules/0 returns all user_category_rules" do
      user_category_rule = user_category_rule_fixture()
      assert Accounts.list_user_category_rules() == [user_category_rule]
    end

    test "get_user_category_rule!/1 returns the user_category_rule with given id" do
      user_category_rule = user_category_rule_fixture()
      assert Accounts.get_user_category_rule!(user_category_rule.id) == user_category_rule
    end

    test "create_user_category_rule/1 with valid data creates a user_category_rule" do
      valid_attrs = %{}

      assert {:ok, %UserCategoryRule{} = user_category_rule} =
               Accounts.create_user_category_rule(valid_attrs)
    end

    test "create_user_category_rule/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Accounts.create_user_category_rule(@invalid_attrs)
    end

    test "update_user_category_rule/2 with valid data updates the user_category_rule" do
      user_category_rule = user_category_rule_fixture()
      update_attrs = %{}

      assert {:ok, %UserCategoryRule{} = user_category_rule} =
               Accounts.update_user_category_rule(user_category_rule, update_attrs)
    end

    test "update_user_category_rule/2 with invalid data returns error changeset" do
      user_category_rule = user_category_rule_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Accounts.update_user_category_rule(user_category_rule, @invalid_attrs)

      assert user_category_rule == Accounts.get_user_category_rule!(user_category_rule.id)
    end

    test "delete_user_category_rule/1 deletes the user_category_rule" do
      user_category_rule = user_category_rule_fixture()
      assert {:ok, %UserCategoryRule{}} = Accounts.delete_user_category_rule(user_category_rule)

      assert_raise Ecto.NoResultsError, fn ->
        Accounts.get_user_category_rule!(user_category_rule.id)
      end
    end

    test "change_user_category_rule/1 returns a user_category_rule changeset" do
      user_category_rule = user_category_rule_fixture()
      assert %Ecto.Changeset{} = Accounts.change_user_category_rule(user_category_rule)
    end
  end

  describe "user_ingredient_rules" do
    alias Mehungry.Accounts.UserIngredientRule

    import Mehungry.AccountsFixtures

    @invalid_attrs %{}

    test "list_user_ingredient_rules/0 returns all user_ingredient_rules" do
      user_ingredient_rule = user_ingredient_rule_fixture()
      assert Accounts.list_user_ingredient_rules() == [user_ingredient_rule]
    end

    test "get_user_ingredient_rule!/1 returns the user_ingredient_rule with given id" do
      user_ingredient_rule = user_ingredient_rule_fixture()
      assert Accounts.get_user_ingredient_rule!(user_ingredient_rule.id) == user_ingredient_rule
    end

    test "create_user_ingredient_rule/1 with valid data creates a user_ingredient_rule" do
      valid_attrs = %{}

      assert {:ok, %UserIngredientRule{} = user_ingredient_rule} =
               Accounts.create_user_ingredient_rule(valid_attrs)
    end

    test "create_user_ingredient_rule/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Accounts.create_user_ingredient_rule(@invalid_attrs)
    end

    test "update_user_ingredient_rule/2 with valid data updates the user_ingredient_rule" do
      user_ingredient_rule = user_ingredient_rule_fixture()
      update_attrs = %{}

      assert {:ok, %UserIngredientRule{} = user_ingredient_rule} =
               Accounts.update_user_ingredient_rule(user_ingredient_rule, update_attrs)
    end

    test "update_user_ingredient_rule/2 with invalid data returns error changeset" do
      user_ingredient_rule = user_ingredient_rule_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Accounts.update_user_ingredient_rule(user_ingredient_rule, @invalid_attrs)

      assert user_ingredient_rule == Accounts.get_user_ingredient_rule!(user_ingredient_rule.id)
    end

    test "delete_user_ingredient_rule/1 deletes the user_ingredient_rule" do
      user_ingredient_rule = user_ingredient_rule_fixture()

      assert {:ok, %UserIngredientRule{}} =
               Accounts.delete_user_ingredient_rule(user_ingredient_rule)

      assert_raise Ecto.NoResultsError, fn ->
        Accounts.get_user_ingredient_rule!(user_ingredient_rule.id)
      end
    end

    test "change_user_ingredient_rule/1 returns a user_ingredient_rule changeset" do
      user_ingredient_rule = user_ingredient_rule_fixture()
      assert %Ecto.Changeset{} = Accounts.change_user_ingredient_rule(user_ingredient_rule)
    end
  end


  describe "user_profiles" do
    alias Mehungry.Accounts.UserProfile

    import Mehungry.AccountsFixtures

    @invalid_attrs %{alias: nil, intro: nil}

    test "list_user_profiles/0 returns all user_profiles" do
      user_profile = user_profile_fixture()
      assert Accounts.list_user_profiles() == [user_profile]
    end

    test "get_user_profile!/1 returns the user_profile with given id" do
      user_profile = user_profile_fixture()
      assert Accounts.get_user_profile!(user_profile.id) == user_profile
    end

    test "create_user_profile/1 with valid data creates a user_profile" do
      valid_attrs = %{alias: "some alias", intro: "some intro"}

      assert {:ok, %UserProfile{} = user_profile} = Accounts.create_user_profile(valid_attrs)
      assert user_profile.alias == "some alias"
      assert user_profile.intro == "some intro"
    end

    test "create_user_profile/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Accounts.create_user_profile(@invalid_attrs)
    end

    test "update_user_profile/2 with valid data updates the user_profile" do
      user_profile = user_profile_fixture()
      update_attrs = %{alias: "some updated alias", intro: "some updated intro"}

      assert {:ok, %UserProfile{} = user_profile} =
               Accounts.update_user_profile(user_profile, update_attrs)

      assert user_profile.alias == "some updated alias"
      assert user_profile.intro == "some updated intro"
    end

    test "update_user_profile/2 with invalid data returns error changeset" do
      user_profile = user_profile_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Accounts.update_user_profile(user_profile, @invalid_attrs)

      assert user_profile == Accounts.get_user_profile!(user_profile.id)
    end

    test "delete_user_profile/1 deletes the user_profile" do
      user_profile = user_profile_fixture()
      assert {:ok, %UserProfile{}} = Accounts.delete_user_profile(user_profile)
      assert_raise Ecto.NoResultsError, fn -> Accounts.get_user_profile!(user_profile.id) end
    end

    test "change_user_profile/1 returns a user_profile changeset" do
      user_profile = user_profile_fixture()
      assert %Ecto.Changeset{} = Accounts.change_user_profile(user_profile)
    end
  end
  """
end
