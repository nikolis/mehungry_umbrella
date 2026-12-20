defmodule Mehungry.ProfessionalsTest do
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.Professionals

  describe "professional profiles" do
    test "generates a slug from the display name" do
      user = user_fixture()

      {:ok, profile} =
        Professionals.create_professional_profile(%{
          user_id: user.id,
          specialization: "Dietitian",
          display_name: "Maria Papadaki"
        })

      assert profile.slug == "maria-papadaki"
    end

    test "disambiguates duplicate slugs" do
      u1 = user_fixture()
      u2 = user_fixture()

      {:ok, p1} =
        Professionals.create_professional_profile(%{
          user_id: u1.id,
          specialization: "Dietitian",
          display_name: "Maria Papadaki"
        })

      {:ok, p2} =
        Professionals.create_professional_profile(%{
          user_id: u2.id,
          specialization: "Dietitian",
          display_name: "Maria Papadaki"
        })

      assert p1.slug == "maria-papadaki"
      assert p2.slug == "maria-papadaki-1"
    end

    test "accepts, normalizes and resolves a vanity handle" do
      user = user_fixture()

      {:ok, profile} =
        Professionals.create_professional_profile(%{
          user_id: user.id,
          specialization: "Dietitian",
          display_name: "Maria Papadaki",
          city: "Rethymno",
          bio: "Clinical dietitian.",
          is_public: true,
          handle: "  Maria_P  ",
          degree: "BSc Nutrition and Dietetics"
        })

      # Trimmed + downcased on write.
      assert profile.handle == "maria_p"

      # Resolvable case-insensitively, only while public.
      assert Professionals.get_public_professional_by_handle("MARIA_P").id == profile.id
      assert Professionals.get_public_professional_by_handle("nope") == nil
    end

    test "rejects malformed and reserved handles" do
      user = user_fixture()
      base = %{user_id: user.id, specialization: "Dietitian"}

      assert {:error, cs} =
               Professionals.create_professional_profile(Map.put(base, :handle, "ab"))

      assert "may only use 3–30 lowercase letters, numbers or underscores" in errors_on(cs).handle

      assert {:error, cs} =
               Professionals.create_professional_profile(Map.put(base, :handle, "bad space"))

      assert errors_on(cs).handle != []

      assert {:error, cs} =
               Professionals.create_professional_profile(Map.put(base, :handle, "admin"))

      assert "is reserved" in errors_on(cs).handle
    end

    test "a blank handle clears the short link" do
      user = user_fixture()

      {:ok, profile} =
        Professionals.create_professional_profile(%{
          user_id: user.id,
          specialization: "Dietitian",
          handle: "maria_p"
        })

      {:ok, cleared} = Professionals.update_professional_profile(profile, %{handle: "  "})
      assert cleared.handle == nil
    end

    test "handles are unique across profiles" do
      u1 = user_fixture()
      u2 = user_fixture()

      {:ok, _} =
        Professionals.create_professional_profile(%{
          user_id: u1.id,
          specialization: "Dietitian",
          handle: "maria_p"
        })

      assert {:error, cs} =
               Professionals.create_professional_profile(%{
                 user_id: u2.id,
                 specialization: "Dietitian",
                 handle: "maria_p"
               })

      assert "has already been taken" in errors_on(cs).handle
    end

    test "consultation fee is entered in euros and stored as cents" do
      user = user_fixture()

      {:ok, profile} =
        Professionals.create_professional_profile(%{
          user_id: user.id,
          specialization: "Dietitian",
          consultation_fee_eur: "49.99"
        })

      assert profile.consultation_fee_cents == 4999

      # Re-editing surfaces the stored cents back as euros in the changeset.
      changeset = Professionals.change_professional_profile(profile)
      assert Decimal.equal?(Ecto.Changeset.get_field(changeset, :consultation_fee_eur), "49.99")

      # Whole-euro input and clearing both round-trip correctly.
      {:ok, profile} =
        Professionals.update_professional_profile(profile, %{consultation_fee_eur: "50"})

      assert profile.consultation_fee_cents == 5000

      {:ok, profile} =
        Professionals.update_professional_profile(profile, %{consultation_fee_eur: ""})

      assert profile.consultation_fee_cents == nil
    end

    test "rejects a negative consultation fee" do
      user = user_fixture()

      {:error, changeset} =
        Professionals.create_professional_profile(%{
          user_id: user.id,
          specialization: "Dietitian",
          consultation_fee_eur: "-5"
        })

      assert %{consultation_fee_eur: _} = errors_on(changeset)
    end

    test "the practice logo must be an image uploaded under practice_logos/" do
      user = user_fixture()
      base = %{user_id: user.id, specialization: "Dietitian", display_name: "Logo Test"}
      logo = Mehungry.Storage.public_url("practice_logos/x.png")

      for bad <- [
            "https://evil.example/x.png",
            # Looks like storage, on another host.
            "https://evil.example/storage/v1/object/public/media/practice_logos/x.png",
            # Our storage, another folder.
            Mehungry.Storage.public_url("profile_photos/x.png")
          ] do
        assert {:error, changeset} =
                 Professionals.create_professional_profile(Map.put(base, :logo_url, bad))

        assert %{logo_url: ["must be an uploaded image"]} = errors_on(changeset)
      end

      assert {:ok, profile} =
               Professionals.create_professional_profile(Map.put(base, :logo_url, logo))

      assert profile.logo_url == logo

      # Another field can change while the logo stays; then the logo is cleared.
      assert {:ok, profile} = Professionals.update_professional_profile(profile, %{bio: "Hello"})
      assert profile.logo_url == logo

      assert {:ok, profile} = Professionals.update_professional_profile(profile, %{logo_url: nil})
      assert profile.logo_url == nil
    end

    test "cannot publish without display name, city and bio" do
      user = user_fixture()

      {:error, changeset} =
        Professionals.create_professional_profile(%{
          user_id: user.id,
          specialization: "Dietitian",
          is_public: true,
          degree: "BSc Nutrition and Dietetics"
        })

      refute changeset.valid?
      assert %{city: _} = errors_on(changeset)
    end

    test "list_public_professionals filters by is_public and city" do
      pub = user_fixture()
      priv = user_fixture()

      {:ok, _} =
        Professionals.create_professional_profile(%{
          user_id: pub.id,
          specialization: "Dietitian",
          display_name: "Public One",
          city: "Rethymno",
          bio: "Hello",
          is_public: true,
          degree: "BSc Nutrition and Dietetics"
        })

      {:ok, _} =
        Professionals.create_professional_profile(%{
          user_id: priv.id,
          specialization: "Dietitian",
          display_name: "Private One",
          city: "Rethymno",
          bio: "Hidden",
          is_public: false
        })

      assert [%{display_name: "Public One"}] =
               Professionals.list_public_professionals(%{city: "rethymno"})

      assert [] = Professionals.list_public_professionals(%{city: "Athens"})
    end
  end

  describe "availability & booking" do
    setup do
      professional = user_fixture()
      client = user_fixture()

      # Availability every day 09:00–11:00 → 60-min slots at 09:00 and 10:00.
      rows =
        for dow <- 0..6 do
          %{day_of_week: dow, start_time: ~T[09:00:00], end_time: ~T[11:00:00]}
        end

      {:ok, _} = Professionals.replace_availabilities(professional.id, rows)

      %{professional: professional, client: client}
    end

    test "available_slots returns future slots", %{professional: professional} do
      today = Date.utc_today()
      slots = Professionals.available_slots(professional.id, today, Date.add(today, 7))

      assert slots != []
      assert Enum.all?(slots, &(NaiveDateTime.compare(&1, NaiveDateTime.utc_now()) == :gt))
    end

    test "requesting a slot books it and removes it from availability", %{
      professional: professional,
      client: client
    } do
      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(professional.id, today, Date.add(today, 7))

      assert {:ok, appt} =
               Professionals.request_appointment(professional.id, client.id, slot, title: "C")

      assert appt.status == "requested"

      refute slot in Professionals.available_slots(professional.id, today, Date.add(today, 7))

      # A second request for the same slot is rejected.
      assert {:error, :slot_unavailable} =
               Professionals.request_appointment(professional.id, client.id, slot)
    end

    test "the DB rejects two active appointments in the same slot (race backstop)", %{
      professional: professional,
      client: client
    } do
      at = NaiveDateTime.new!(Date.add(Date.utc_today(), 2), ~T[09:00:00])

      base = %{
        professional_id: professional.id,
        client_id: client.id,
        scheduled_at: at,
        ends_at: NaiveDateTime.add(at, 3600),
        title: "C"
      }

      assert {:ok, first} = Professionals.create_appointment(Map.put(base, :status, "requested"))

      # Even when the slot_open? check is bypassed (simulating a concurrent
      # racer), the partial unique index blocks a second active appointment.
      assert {:error, changeset} =
               Professionals.create_appointment(Map.put(base, :status, "accepted"))

      assert %{scheduled_at: _} = errors_on(changeset)

      # Freeing the slot (decline/cancel) lets it be rebooked.
      {:ok, _} = Professionals.decline_appointment(first)

      assert {:ok, _} = Professionals.create_appointment(Map.put(base, :status, "requested"))
    end

    test "an overlapping off-grid appointment blocks every slot it spans", %{
      professional: professional,
      client: client
    } do
      today = Date.utc_today()
      date = Date.add(today, 2)

      # An off-grid 09:30–10:30 booking (e.g. created in the nutritionist
      # calendar) overlaps both the 09:00 and 10:00 grid slots, so neither may
      # be offered or requested — conflict detection is interval overlap, not
      # exact start equality.
      at = NaiveDateTime.new!(date, ~T[09:30:00])

      {:ok, _} =
        Professionals.create_appointment(%{
          professional_id: professional.id,
          client_id: client.id,
          scheduled_at: at,
          ends_at: NaiveDateTime.add(at, 3600),
          title: "Off-grid",
          status: "accepted"
        })

      slots = Professionals.available_slots(professional.id, today, Date.add(today, 7))

      refute Enum.any?(
               slots,
               &(NaiveDateTime.compare(&1, NaiveDateTime.new!(date, ~T[09:00:00])) == :eq)
             )

      refute Enum.any?(
               slots,
               &(NaiveDateTime.compare(&1, NaiveDateTime.new!(date, ~T[10:00:00])) == :eq)
             )

      assert {:error, :slot_unavailable} =
               Professionals.request_appointment(
                 professional.id,
                 client.id,
                 NaiveDateTime.new!(date, ~T[10:00:00])
               )
    end

    test "rejects a slot outside availability", %{professional: professional, client: client} do
      # 03:00 is never inside the 09:00–11:00 window.
      at = NaiveDateTime.new!(Date.add(Date.utc_today(), 3), ~T[03:00:00])

      assert {:error, :slot_unavailable} =
               Professionals.request_appointment(professional.id, client.id, at)
    end

    test "accept and decline transitions", %{professional: professional, client: client} do
      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(professional.id, today, Date.add(today, 7))
      {:ok, appt} = Professionals.request_appointment(professional.id, client.id, slot)

      assert {:ok, accepted} =
               Professionals.accept_appointment(appt, meeting_url: "https://meet.example/x")

      assert accepted.status == "accepted"
      assert accepted.meeting_url == "https://meet.example/x"

      {:ok, appt2} =
        Professionals.request_appointment(
          professional.id,
          client.id,
          List.last(Professionals.available_slots(professional.id, today, Date.add(today, 7)))
        )

      assert {:ok, declined} = Professionals.decline_appointment(appt2)
      assert declined.status == "declined"
    end
  end

  describe "articles" do
    setup do
      user = user_fixture()

      {:ok, profile} =
        Professionals.create_professional_profile(%{
          user_id: user.id,
          specialization: "Dietitian",
          display_name: "Maria Papadaki"
        })

      %{profile: profile}
    end

    test "create_article generates a unique slug from the title", %{profile: profile} do
      {:ok, a1} =
        Professionals.create_article(%{
          "professional_profile_id" => profile.id,
          "title" => "Oxalates and Kidney Stones"
        })

      {:ok, a2} =
        Professionals.create_article(%{
          "professional_profile_id" => profile.id,
          "title" => "Oxalates and Kidney Stones"
        })

      assert a1.slug == "oxalates-and-kidney-stones"
      assert a2.slug == "oxalates-and-kidney-stones-1"
      assert a1.status == "draft"
    end

    test "get_published_article_by_slug excludes drafts", %{profile: profile} do
      {:ok, article} =
        Professionals.create_article(%{
          "professional_profile_id" => profile.id,
          "title" => "Draft Article"
        })

      refute Professionals.get_published_article_by_slug(article.slug)

      {:ok, published} = Professionals.publish_article(article)
      assert published.status == "published"
      assert published.published_at

      # A published article is public only while its author's profile is.
      refute Professionals.get_published_article_by_slug(article.slug)

      {:ok, profile} =
        Professionals.update_professional_profile(profile, %{
          is_public: true,
          city: "Athens",
          bio: "Clinical dietitian helping clients eat well.",
          degree: "BSc Nutrition and Dietetics",
          specialization: "Dietitian"
        })

      fetched = Professionals.get_published_article_by_slug(article.slug)
      assert fetched.id == article.id
      assert fetched.professional_profile.slug == profile.slug
    end

    test "paragraphs append in order and reorder", %{profile: profile} do
      {:ok, article} =
        Professionals.create_article(%{
          "professional_profile_id" => profile.id,
          "title" => "Body"
        })

      {:ok, p1} = Professionals.create_paragraph(article.id, %{"body" => "one"})
      {:ok, p2} = Professionals.create_paragraph(article.id, %{"body" => "two"})

      assert p1.position == 0
      assert p2.position == 1

      Professionals.reorder_paragraphs(article.id, [p2.id, p1.id])

      ordered = Professionals.get_article!(article.id).paragraphs |> Enum.map(& &1.id)
      assert ordered == [p2.id, p1.id]
    end

    test "add_reference validates the FK matching reference_type", %{profile: profile} do
      {:ok, article} =
        Professionals.create_article(%{
          "professional_profile_id" => profile.id,
          "title" => "Refs"
        })

      {:ok, paragraph} = Professionals.create_paragraph(article.id)

      condition = Mehungry.Repo.insert!(%Mehungry.Health.Condition{name: "Gout"})

      {:ok, ref} =
        Professionals.add_reference(paragraph, %{
          "reference_type" => "condition",
          "condition_id" => condition.id
        })

      assert ref.reference_type == "condition"
      assert ref.condition_id == condition.id
      assert ref.article_id == article.id

      # Missing the typed FK for the declared type is rejected.
      assert {:error, changeset} =
               Professionals.add_reference(paragraph, %{"reference_type" => "study"})

      assert %{study_id: _} = errors_on(changeset)
    end
  end

  describe "managed clients" do
    alias Mehungry.Accounts

    test "creates a login-less, assigned, unclaimed client from an alias" do
      pro = user_fixture()

      {:ok, %{user: client, claim_token: token}} =
        Professionals.create_managed_client(pro.id, "Maria K.")

      assert client.name == "Maria K."
      assert client.confirmed_at
      assert is_nil(client.hashed_password)
      assert client.managed_by_professional_id == pro.id
      assert Accounts.managed_unclaimed?(client)
      assert is_binary(token)

      # Appears in the professional's client list.
      assert [assignment] = Professionals.list_clients(pro.id)
      assert assignment.client_id == client.id
    end

    test "a valid claim token resolves to the managed user; junk does not" do
      pro = user_fixture()

      {:ok, %{user: client, claim_token: token}} =
        Professionals.create_managed_client(pro.id, "Maria K.")

      assert %{id: id} = Accounts.get_managed_user_by_claim_token(token)
      assert id == client.id
      assert is_nil(Accounts.get_managed_user_by_claim_token("not-a-real-token"))
    end

    test "claiming sets credentials, clears the managed flag, keeps the row and assignment" do
      pro = user_fixture()

      {:ok, %{user: client, claim_token: token}} =
        Professionals.create_managed_client(pro.id, "Maria K.")

      email = unique_user_email()

      {:ok, claimed} =
        Accounts.claim_managed_account(token, %{
          "email" => email,
          "password" => "super-secret-passphrase"
        })

      assert claimed.id == client.id
      assert claimed.email == email
      assert is_nil(claimed.managed_by_professional_id)
      refute Accounts.managed_unclaimed?(claimed)

      assert Accounts.get_user_by_email_and_password(email, "super-secret-passphrase").id ==
               client.id

      # Assignment survives the claim.
      assert [assignment] = Professionals.list_clients(pro.id)
      assert assignment.client_id == client.id

      # Token is single-use.
      assert :error =
               Accounts.claim_managed_account(token, %{
                 "email" => unique_user_email(),
                 "password" => "another-passphrase-1"
               })
    end

    test "claiming via OAuth sets the provider identity, no password, keeps the row" do
      pro = user_fixture()

      {:ok, %{user: client, claim_token: token}} =
        Professionals.create_managed_client(pro.id, "Maria K.")

      email = unique_user_email()

      {:ok, claimed} =
        Accounts.claim_managed_account_with_oauth(token, %{
          email: email,
          name: "Maria Karidi",
          profile_pic: "https://example.com/pic.jpg"
        })

      assert claimed.id == client.id
      assert claimed.email == email
      assert claimed.name == "Maria Karidi"
      assert claimed.confirmed_at
      assert is_nil(claimed.hashed_password)
      assert is_nil(claimed.managed_by_professional_id)
      refute Accounts.managed_unclaimed?(claimed)

      assert [assignment] = Professionals.list_clients(pro.id)
      assert assignment.client_id == client.id

      # Token is single-use.
      assert :error =
               Accounts.claim_managed_account_with_oauth(token, %{email: unique_user_email()})
    end

    test "OAuth claim reports :email_taken when the provider email is in use" do
      pro = user_fixture()
      existing = user_fixture()
      {:ok, %{claim_token: token}} = Professionals.create_managed_client(pro.id, "Maria K.")

      assert {:error, :email_taken} =
               Accounts.claim_managed_account_with_oauth(token, %{email: existing.email})
    end

    test "a new claim link leaves earlier ones working, unless they are cancelled (5-D)" do
      pro = user_fixture()

      {:ok, %{user: client, claim_token: first}} =
        Professionals.create_managed_client(pro.id, "Maria K.")

      {:ok, second} = Professionals.regenerate_claim_token(pro.id, client.id)

      assert %{id: id} = Accounts.get_managed_user_by_claim_token(first)
      assert id == client.id
      assert Accounts.get_managed_user_by_claim_token(second)

      {:ok, third} = Professionals.regenerate_claim_token(pro.id, client.id, revoke: true)

      assert is_nil(Accounts.get_managed_user_by_claim_token(first))
      assert is_nil(Accounts.get_managed_user_by_claim_token(second))
      assert Accounts.get_managed_user_by_claim_token(third)
    end
  end

  describe "onboard_client_by_email/4" do
    alias Mehungry.Accounts
    import Swoosh.TestAssertions

    defp url_fun, do: fn token -> "https://test.host/claim/" <> token end

    test "creates an assigned, unclaimed managed client and emails the claim link" do
      pro = user_fixture()
      email = unique_user_email()

      assert {:ok, client} =
               Professionals.onboard_client_by_email(pro.id, email, "Join me!", url_fun())

      # Login-less managed client, assigned to the professional, not yet claimed.
      assert client.managed_by_professional_id == pro.id
      assert Accounts.managed_unclaimed?(client)
      assert [assignment] = Professionals.list_clients(pro.id)
      assert assignment.client_id == client.id

      # The typed email is NOT stored on the account — it keeps a synthetic address.
      refute client.email == email

      # A claim token was minted for the account (reachable via the claim link).
      token = Accounts.build_managed_client_claim_token(client)
      assert %{id: id} = Accounts.get_managed_user_by_claim_token(token)
      assert id == client.id

      # The onboarding email went to the typed address, carrying the claim URL.
      assert_email_sent(fn email_struct ->
        assert {_, ^email} = hd(email_struct.to)
        assert email_struct.html_body =~ "/claim/"
        assert email_struct.text_body =~ "Join me!"
      end)
    end

    test "a Greek-speaking nutritionist's invite is in Greek (7-F)" do
      pro = user_fixture()
      profile = Accounts.create_user_profile_if_needed(pro)
      {:ok, _} = Accounts.update_user_language(profile, "el")
      email = unique_user_email()

      assert {:ok, _client} = Professionals.onboard_client_by_email(pro.id, email, nil, url_fun())

      assert_email_sent(fn email_struct ->
        assert email_struct.subject =~ "Πρόσκληση στο Mehungry"
        refute email_struct.text_body =~ "Ο/Η"
        assert email_struct.html_body =~ "Δημιουργία λογαριασμού"
      end)
    end

    test "returns :already_registered when the email already belongs to a user" do
      pro = user_fixture()
      existing = user_fixture()

      assert {:error, :already_registered} =
               Professionals.onboard_client_by_email(pro.id, existing.email, nil, url_fun())

      assert [] = Professionals.list_clients(pro.id)
    end

    test "rejects a blank email" do
      pro = user_fixture()

      assert {:error, :invalid_email} =
               Professionals.onboard_client_by_email(pro.id, "   ", nil, url_fun())
    end

    test "the onboarded client can claim the account and become a real client" do
      pro = user_fixture()
      invite_email = unique_user_email()

      {:ok, client} = Professionals.onboard_client_by_email(pro.id, invite_email, nil, url_fun())

      real_email = unique_user_email()
      token = Accounts.build_managed_client_claim_token(client)

      {:ok, claimed} =
        Accounts.claim_managed_account(token, %{
          "email" => real_email,
          "password" => "super-secret-passphrase"
        })

      assert claimed.id == client.id
      assert claimed.email == real_email
      assert is_nil(claimed.managed_by_professional_id)
      assert [assignment] = Professionals.list_clients(pro.id)
      assert assignment.client_id == client.id
    end
  end

  describe "client intake energy auto-calc" do
    setup do
      professional = user_fixture()
      client = user_fixture()

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client.id,
          full_name: "Maria Papadaki"
        })

      %{record: record}
    end

    test "fills blank BMI/BMR/TDEE from anthropometrics on create", %{record: record} do
      {:ok, intake} =
        Professionals.create_intake(%{
          "professional_client_id" => record.id,
          "height_m" => "1.70",
          "weight_kg" => "72",
          "sex" => "female",
          "age" => "34",
          "activity_level" => "moderate"
        })

      assert intake.bmi == 24.9
      assert intake.bmr_kcal == 1452
      assert intake.tdee_kcal == round(1452 * 1.55)
    end

    test "does not overwrite supplied energy values (clobber guard)", %{record: record} do
      {:ok, intake} =
        Professionals.create_intake(%{
          "professional_client_id" => record.id,
          "height_m" => "1.70",
          "weight_kg" => "72",
          "sex" => "female",
          "age" => "34",
          "activity_level" => "moderate",
          # a measured RMR the nutritionist typed — must survive
          "bmr_kcal" => "1600"
        })

      assert intake.bmr_kcal == 1600
      # the blank ones still auto-fill
      assert intake.bmi == 24.9
      assert intake.tdee_kcal == round(1452 * 1.55)
    end

    test "fills only BMI when sex/age absent", %{record: record} do
      {:ok, intake} =
        Professionals.create_intake(%{
          "professional_client_id" => record.id,
          "height_m" => "1.70",
          "weight_kg" => "72"
        })

      assert intake.bmi == 24.9
      assert intake.bmr_kcal == nil
      assert intake.tdee_kcal == nil
    end

    test "rejects an unknown sex / activity level", %{record: record} do
      assert {:error, changeset} =
               Professionals.create_intake(%{
                 "professional_client_id" => record.id,
                 "sex" => "other"
               })

      assert %{sex: _} = errors_on(changeset)
    end
  end

  describe "client conditions (structured client↔condition link)" do
    setup do
      professional = user_fixture()
      client = user_fixture()

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client.id,
          full_name: "Maria Papadaki"
        })

      {:ok, ibs} = Mehungry.Health.create_condition(%{name: "IBS"})
      {:ok, gout} = Mehungry.Health.create_condition(%{name: "Gout"})

      %{record: record, ibs: ibs, gout: gout}
    end

    test "links several existing conditions, ordered by name", %{
      record: record,
      ibs: ibs,
      gout: gout
    } do
      {:ok, _} = Professionals.add_client_condition(record.id, gout.id)
      {:ok, _} = Professionals.add_client_condition(record.id, ibs.id)

      names = record.id |> Professionals.list_client_conditions() |> Enum.map(& &1.name)
      assert names == ["Gout", "IBS"]
    end

    test "linking the same condition twice is a no-op", %{record: record, ibs: ibs} do
      {:ok, _} = Professionals.add_client_condition(record.id, ibs.id)
      {:ok, _} = Professionals.add_client_condition(record.id, ibs.id)

      assert [%{id: id}] = Professionals.list_client_conditions(record.id)
      assert id == ibs.id
    end

    test "removes a linked condition without touching the others", %{
      record: record,
      ibs: ibs,
      gout: gout
    } do
      {:ok, _} = Professionals.add_client_condition(record.id, ibs.id)
      {:ok, _} = Professionals.add_client_condition(record.id, gout.id)

      assert {:ok, 1} = Professionals.remove_client_condition(record.id, ibs.id)
      assert [%{id: id}] = Professionals.list_client_conditions(record.id)
      assert id == gout.id

      # removing an unlinked condition is a no-op
      assert {:ok, 0} = Professionals.remove_client_condition(record.id, ibs.id)
    end

    test "deleting the client record cascades its condition links", %{record: record, ibs: ibs} do
      {:ok, _} = Professionals.add_client_condition(record.id, ibs.id)
      {:ok, _} = Professionals.delete_client_record(record)

      assert Professionals.list_client_conditions(record.id) == []
      # the shared condition registry entry is untouched
      assert Mehungry.Health.get_condition_by_name("IBS")
    end
  end

  describe "weight_history/1" do
    setup do
      professional = user_fixture()
      client = user_fixture()

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client.id,
          full_name: "Maria Papadaki"
        })

      %{record: record}
    end

    test "merges intake + visit weights, sorted ascending by date, dropping nils", %{
      record: record
    } do
      {:ok, _} =
        Professionals.create_intake(%{
          "professional_client_id" => record.id,
          "assessed_on" => "2026-01-10",
          "weight_kg" => "72.0"
        })

      {:ok, _} =
        Professionals.create_intake(%{
          "professional_client_id" => record.id,
          "assessed_on" => "2026-03-01",
          "weight_kg" => "70.5"
        })

      {:ok, _} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "visit_date" => "2026-02-05",
          "weight_kg" => "71.2"
        })

      {:ok, _} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "visit_date" => "2026-04-01",
          "weight_kg" => "69.8"
        })

      # dropped: no weight, and no date
      {:ok, _} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "visit_date" => "2026-05-01"
        })

      {:ok, _} =
        Professionals.create_intake(%{
          "professional_client_id" => record.id,
          "weight_kg" => "68.0"
        })

      history = Professionals.weight_history(record.id)

      assert Enum.map(history, & &1.date) == [
               ~D[2026-01-10],
               ~D[2026-02-05],
               ~D[2026-03-01],
               ~D[2026-04-01]
             ]

      assert Enum.map(history, & &1.weight_kg) == [72.0, 71.2, 70.5, 69.8]
      assert Enum.map(history, & &1.source) == [:intake, :visit, :intake, :visit]
    end

    test "returns [] when no dated weights exist", %{record: record} do
      assert Professionals.weight_history(record.id) == []
    end
  end

  describe "measurement_history/1" do
    setup do
      professional = user_fixture()
      client = user_fixture()

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client.id,
          full_name: "Maria Papadaki"
        })

      %{record: record}
    end

    test "carries every metric per dated point, sorted, dropping metric-less points", %{
      record: record
    } do
      {:ok, _} =
        Professionals.create_intake(%{
          "professional_client_id" => record.id,
          "assessed_on" => "2026-01-10",
          "height_m" => "1.70",
          "weight_kg" => "72.0"
        })

      {:ok, _} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "visit_date" => "2026-02-05",
          "weight_kg" => "71.2",
          "body_fat_percentage" => "28.0",
          "waist_cm" => "84.0",
          "muscle_mass_kg" => "30.0",
          "hands_cm" => "18.5",
          "glutes_cm" => "96.0",
          "feet_cm" => "24.5"
        })

      # a note with a date but no metrics at all → dropped
      {:ok, _} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "visit_date" => "2026-03-01",
          "body" => "notes only"
        })

      history = Professionals.measurement_history(record.id)

      assert Enum.map(history, & &1.date) == [~D[2026-01-10], ~D[2026-02-05]]

      [intake_point, visit_point] = history

      assert intake_point.source == :intake
      assert intake_point.weight_kg == 72.0
      # intake computes bmi; visit-only metrics are nil on an intake point
      assert intake_point.bmi == 24.9
      assert intake_point.body_fat_percentage == nil

      assert visit_point.source == :visit
      assert visit_point.weight_kg == 71.2
      assert visit_point.body_fat_percentage == 28.0
      assert visit_point.waist_cm == 84.0
      assert visit_point.muscle_mass_kg == 30.0
      assert visit_point.hands_cm == 18.5
      assert visit_point.glutes_cm == 96.0
      assert visit_point.feet_cm == 24.5
      # the new circumference metrics are visit-only → nil on the intake point
      assert intake_point.hands_cm == nil
      assert intake_point.glutes_cm == nil
      assert intake_point.feet_cm == nil
    end

    test "weight_history/1 still returns the legacy weight-only shape", %{record: record} do
      {:ok, _} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "visit_date" => "2026-02-05",
          "weight_kg" => "71.2",
          "waist_cm" => "84.0"
        })

      assert [point] = Professionals.weight_history(record.id)
      assert Map.keys(point) |> Enum.sort() == [:date, :source, :weight_kg]
      assert point.weight_kg == 71.2
    end
  end

  describe "measurement_history_for_user/1" do
    test "aggregates a user's measurements across every nutritionist, sorted by date" do
      pro_a = user_fixture()
      pro_b = user_fixture()
      client = user_fixture()

      {:ok, rec_a} =
        Professionals.create_client_record(%{
          professional_id: pro_a.id,
          user_id: client.id,
          full_name: "A"
        })

      {:ok, rec_b} =
        Professionals.create_client_record(%{
          professional_id: pro_b.id,
          user_id: client.id,
          full_name: "B"
        })

      {:ok, _} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => rec_b.id,
          "visit_date" => "2026-03-01",
          "weight_kg" => "70.0"
        })

      {:ok, _} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => rec_a.id,
          "visit_date" => "2026-01-10",
          "weight_kg" => "72.0"
        })

      history = Professionals.measurement_history_for_user(client.id)

      assert Enum.map(history, & &1.date) == [~D[2026-01-10], ~D[2026-03-01]]
      assert Enum.map(history, & &1.weight_kg) == [72.0, 70.0]
    end

    test "returns [] for a user with no client record" do
      user = user_fixture()
      assert Professionals.measurement_history_for_user(user.id) == []
    end
  end

  describe "consultation note measurement auto-calc" do
    setup do
      professional = user_fixture()
      client = user_fixture()

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client.id,
          full_name: "Maria Papadaki"
        })

      %{record: record}
    end

    test "fills blank BMI/BMR from the latest intake + measured weight", %{record: record} do
      {:ok, _} =
        Professionals.create_intake(%{
          "professional_client_id" => record.id,
          "assessed_on" => "2026-01-01",
          "height_m" => "1.70",
          "sex" => "female",
          "age" => "34"
        })

      {:ok, note} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "visit_date" => "2026-02-01",
          "weight_kg" => "72"
        })

      assert note.bmi == 24.9
      assert note.bmr_kcal == 1452
    end

    test "leaves BMI/BMR nil when the client has no intake", %{record: record} do
      {:ok, note} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "visit_date" => "2026-02-01",
          "weight_kg" => "72"
        })

      assert note.bmi == nil
      assert note.bmr_kcal == nil
    end

    test "does not overwrite a caller-supplied BMI", %{record: record} do
      {:ok, _} =
        Professionals.create_intake(%{
          "professional_client_id" => record.id,
          "assessed_on" => "2026-01-01",
          "height_m" => "1.70",
          "sex" => "female",
          "age" => "34"
        })

      {:ok, note} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "visit_date" => "2026-02-01",
          "weight_kg" => "72",
          "bmi" => "99.9"
        })

      assert note.bmi == 99.9
      # the blank one still auto-fills
      assert note.bmr_kcal == 1452
    end
  end

  describe "consultation note appointment ownership" do
    setup do
      professional = user_fixture()
      client = user_fixture()

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client.id,
          full_name: "Maria Papadaki"
        })

      %{professional: professional, client: client, record: record}
    end

    defp appointment_for(professional_id, client_id) do
      {:ok, appointment} =
        Professionals.create_appointment(%{
          professional_id: professional_id,
          client_id: client_id,
          scheduled_at: ~N[2026-06-01 10:00:00],
          title: "Follow-up",
          status: "accepted"
        })

      appointment
    end

    test "links an appointment belonging to this professional and client", ctx do
      appointment = appointment_for(ctx.professional.id, ctx.client.id)

      assert {:ok, note} =
               Professionals.create_consultation_note(%{
                 "professional_client_id" => ctx.record.id,
                 "visit_date" => "2026-06-01",
                 "appointment_id" => appointment.id
               })

      assert note.appointment_id == appointment.id
    end

    test "rejects another professional's appointment", ctx do
      other_professional = user_fixture()
      foreign_appointment = appointment_for(other_professional.id, ctx.client.id)

      assert {:error, changeset} =
               Professionals.create_consultation_note(%{
                 "professional_client_id" => ctx.record.id,
                 "visit_date" => "2026-06-01",
                 "appointment_id" => foreign_appointment.id
               })

      assert %{appointment_id: _} = errors_on(changeset)
    end

    test "rejects the professional's appointment with a different client", ctx do
      other_client = user_fixture()
      other_appointment = appointment_for(ctx.professional.id, other_client.id)

      assert {:error, changeset} =
               Professionals.create_consultation_note(%{
                 "professional_client_id" => ctx.record.id,
                 "visit_date" => "2026-06-01",
                 "appointment_id" => other_appointment.id
               })

      assert %{appointment_id: _} = errors_on(changeset)
    end

    test "update cannot relink the note to a foreign appointment", ctx do
      {:ok, note} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => ctx.record.id,
          "visit_date" => "2026-06-01"
        })

      other_professional = user_fixture()
      foreign_appointment = appointment_for(other_professional.id, ctx.client.id)

      assert {:error, changeset} =
               Professionals.update_consultation_note(note, %{
                 "appointment_id" => foreign_appointment.id
               })

      assert %{appointment_id: _} = errors_on(changeset)
    end
  end

  # Security worklist S1-04: the edit forms pass raw socket params to these
  # updates, so an owner id in the params must never be written.
  describe "edits never change who owns a file, visit or article" do
    setup do
      professional = user_fixture()
      client = user_fixture()

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client.id,
          full_name: "Maria Papadaki"
        })

      %{professional: professional, client: client, record: record}
    end

    test "a forged professional_id / user_id on the client file is ignored", ctx do
      attacker_target = user_fixture()
      other_professional = user_fixture()

      {:ok, saved} =
        Professionals.update_client_record(ctx.record, %{
          "full_name" => "Maria P.",
          "user_id" => attacker_target.id,
          "professional_id" => other_professional.id
        })

      assert saved.full_name == "Maria P."
      assert saved.user_id == ctx.client.id
      assert saved.professional_id == ctx.professional.id
    end

    test "a forged professional_client_id on a visit is ignored", ctx do
      other_client = user_fixture()

      {:ok, other_record} =
        Professionals.create_client_record(%{
          professional_id: user_fixture().id,
          user_id: other_client.id,
          full_name: "Someone Else"
        })

      {:ok, note} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => ctx.record.id,
          "visit_date" => "2026-06-01"
        })

      {:ok, saved} =
        Professionals.update_consultation_note(note, %{
          "professional_client_id" => other_record.id,
          "weight_kg" => "70"
        })

      assert saved.professional_client_id == ctx.record.id
      assert saved.weight_kg == 70.0
    end

    test "a forged professional_profile_id on an article is ignored", ctx do
      {:ok, mine} =
        Professionals.create_professional_profile(%{
          user_id: ctx.professional.id,
          specialization: "Dietitian",
          display_name: "Mine Owner"
        })

      {:ok, theirs} =
        Professionals.create_professional_profile(%{
          user_id: user_fixture().id,
          specialization: "Dietitian",
          display_name: "Their Owner"
        })

      {:ok, article} =
        Professionals.create_article(%{
          "professional_profile_id" => mine.id,
          "title" => "Mine"
        })

      {:ok, saved} =
        Professionals.update_article(article, %{
          "title" => "Still mine",
          "professional_profile_id" => theirs.id
        })

      assert saved.title == "Still mine"
      assert saved.professional_profile_id == mine.id
    end
  end

  describe "upsert_consultation_note_for_appointment/1 (one note per meeting)" do
    setup do
      professional = user_fixture()
      client = user_fixture()

      {:ok, _} =
        Professionals.replace_availabilities(professional.id, [
          %{day_of_week: 0, start_time: ~T[09:00:00], end_time: ~T[11:00:00]},
          %{day_of_week: 1, start_time: ~T[09:00:00], end_time: ~T[11:00:00]},
          %{day_of_week: 2, start_time: ~T[09:00:00], end_time: ~T[11:00:00]},
          %{day_of_week: 3, start_time: ~T[09:00:00], end_time: ~T[11:00:00]},
          %{day_of_week: 4, start_time: ~T[09:00:00], end_time: ~T[11:00:00]},
          %{day_of_week: 5, start_time: ~T[09:00:00], end_time: ~T[11:00:00]},
          %{day_of_week: 6, start_time: ~T[09:00:00], end_time: ~T[11:00:00]}
        ])

      today = Date.utc_today()
      [slot | _] = Professionals.available_slots(professional.id, today, Date.add(today, 7))
      {:ok, appt} = Professionals.request_appointment(professional.id, client.id, slot)

      {:ok, record} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client.id,
          full_name: "Maria Papadaki"
        })

      %{record: record, appt: appt}
    end

    test "creates a note when none exists for the meeting", %{record: record, appt: appt} do
      assert {:ok, note} =
               Professionals.upsert_consultation_note_for_appointment(%{
                 "professional_client_id" => record.id,
                 "appointment_id" => appt.id,
                 "weight_kg" => "72"
               })

      assert note.weight_kg == 72.0
      assert length(Professionals.list_consultation_notes(record.id)) == 1
    end

    test "updates the existing note instead of inserting a duplicate", %{
      record: record,
      appt: appt
    } do
      {:ok, first} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "appointment_id" => appt.id,
          "weight_kg" => "72"
        })

      assert {:ok, updated} =
               Professionals.upsert_consultation_note_for_appointment(%{
                 "professional_client_id" => record.id,
                 "appointment_id" => appt.id,
                 "weight_kg" => "70"
               })

      assert updated.id == first.id
      assert updated.weight_kg == 70.0
      assert length(Professionals.list_consultation_notes(record.id)) == 1
    end

    test "consolidates pre-existing duplicates down to the latest note", %{
      record: record,
      appt: appt
    } do
      {:ok, _old} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "appointment_id" => appt.id,
          "weight_kg" => "72"
        })

      {:ok, newer} =
        Professionals.create_consultation_note(%{
          "professional_client_id" => record.id,
          "appointment_id" => appt.id,
          "weight_kg" => "71"
        })

      assert {:ok, kept} =
               Professionals.upsert_consultation_note_for_appointment(%{
                 "professional_client_id" => record.id,
                 "appointment_id" => appt.id,
                 "weight_kg" => "69"
               })

      assert kept.id == newer.id
      assert kept.weight_kg == 69.0

      notes = Professionals.list_consultation_notes(record.id)
      assert length(notes) == 1
      assert hd(notes).id == newer.id
    end
  end

  describe "records_by_user_id/1" do
    test "maps each user to their record, scoped to the professional" do
      professional = user_fixture()
      other_professional = user_fixture()
      client_a = user_fixture()
      client_b = user_fixture()

      {:ok, rec_a} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client_a.id,
          full_name: "A"
        })

      {:ok, rec_b} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client_b.id,
          full_name: "B"
        })

      # Another professional's record for the same user must not leak in.
      {:ok, _other} =
        Professionals.create_client_record(%{
          professional_id: other_professional.id,
          user_id: client_a.id,
          full_name: "A elsewhere"
        })

      map = Professionals.records_by_user_id(professional.id)

      assert Map.keys(map) |> Enum.sort() == Enum.sort([client_a.id, client_b.id])
      assert map[client_a.id].id == rec_a.id
      assert map[client_b.id].id == rec_b.id
    end

    test "one file per client: a second create is refused (6-N)" do
      professional = user_fixture()
      client = user_fixture()

      {:ok, only} =
        Professionals.create_client_record(%{
          professional_id: professional.id,
          user_id: client.id,
          full_name: "Only"
        })

      assert {:error, _} =
               Professionals.create_client_record(%{
                 professional_id: professional.id,
                 user_id: client.id,
                 full_name: "Second"
               })

      assert Professionals.records_by_user_id(professional.id)[client.id].id == only.id
    end

    test "returns an empty map for a professional with no records" do
      professional = user_fixture()
      assert Professionals.records_by_user_id(professional.id) == %{}
    end
  end

  describe "client ↔ nutritionist messages" do
    setup do
      %{professional: user_fixture(), client: user_fixture()}
    end

    test "send_message creates a message and broadcasts to both parties", %{
      professional: p,
      client: c
    } do
      Professionals.subscribe_to_messages(p.id)
      Professionals.subscribe_to_messages(c.id)

      assert {:ok, msg} = Professionals.send_message(p.id, c.id, p.id, "Hi there")
      assert msg.body == "Hi there"
      assert msg.sender_user_id == p.id
      assert is_nil(msg.read_at)

      # Delivered to both the professional's and the client's topic.
      assert_receive {:assignment_message, ^msg}
      assert_receive {:assignment_message, ^msg}
    end

    test "send_message rejects a blank body", %{professional: p, client: c} do
      assert {:error, changeset} = Professionals.send_message(p.id, c.id, p.id, "   ")
      refute changeset.valid?
    end

    test "list_messages returns the thread oldest first", %{professional: p, client: c} do
      {:ok, _} = Professionals.send_message(p.id, c.id, p.id, "first")
      {:ok, _} = Professionals.send_message(p.id, c.id, c.id, "second")

      assert Professionals.list_messages(p.id, c.id) |> Enum.map(& &1.body) == ["first", "second"]
    end

    test "mark_thread_read marks only the reader's received messages", %{
      professional: p,
      client: c
    } do
      {:ok, from_client} = Professionals.send_message(p.id, c.id, c.id, "client msg")
      {:ok, from_pro} = Professionals.send_message(p.id, c.id, p.id, "pro msg")

      assert Professionals.mark_thread_read(p.id, c.id, p.id) == 1

      by_id = Professionals.list_messages(p.id, c.id) |> Map.new(&{&1.id, &1})
      refute is_nil(by_id[from_client.id].read_at)
      assert is_nil(by_id[from_pro.id].read_at)
    end

    test "count_unread_messages_for counts messages addressed to the user", %{
      professional: p,
      client: c
    } do
      {:ok, _} = Professionals.send_message(p.id, c.id, c.id, "to pro 1")
      {:ok, _} = Professionals.send_message(p.id, c.id, c.id, "to pro 2")
      {:ok, _} = Professionals.send_message(p.id, c.id, p.id, "to client 1")

      assert Professionals.count_unread_messages_for(p.id) == 2
      assert Professionals.count_unread_messages_for(c.id) == 1

      Professionals.mark_thread_read(p.id, c.id, p.id)
      assert Professionals.count_unread_messages_for(p.id) == 0
      assert Professionals.count_unread_messages_for(c.id) == 1
    end

    test "unread_counts_by_client groups unread by client, excluding the pro's own", %{
      professional: p,
      client: c
    } do
      other = user_fixture()
      {:ok, _} = Professionals.send_message(p.id, c.id, c.id, "a")
      {:ok, _} = Professionals.send_message(p.id, c.id, c.id, "b")
      {:ok, _} = Professionals.send_message(p.id, other.id, other.id, "x")
      {:ok, _} = Professionals.send_message(p.id, other.id, p.id, "pro reply")

      counts = Professionals.unread_counts_by_client(p.id)
      assert counts[c.id] == 2
      assert counts[other.id] == 1
    end
  end

  describe "client invitations & search" do
    alias Mehungry.Accounts
    alias Mehungry.Repo

    defp named_user(name) do
      user = user_fixture()
      {:ok, user} = user |> Ecto.Changeset.change(name: name) |> Repo.update()
      user
    end

    # The search only reaches people who booked with the nutritionist.
    defp booked(pro, user) do
      at = NaiveDateTime.add(~N[2099-01-01 09:00:00], user.id * 3600, :second)

      {:ok, _} =
        Professionals.create_appointment(%{
          professional_id: pro.id,
          client_id: user.id,
          scheduled_at: at,
          ends_at: NaiveDateTime.add(at, 3600, :second),
          title: "Booked",
          status: "requested"
        })

      user
    end

    test "invite_client_by_id creates a pending invitation and dedupes" do
      pro = user_fixture()
      client = user_fixture()

      assert {:ok, inv} = Professionals.invite_client_by_id(pro.id, client.id)
      assert inv.status == "pending"
      assert inv.client_id == client.id

      assert {:error, :already_invited} = Professionals.invite_client_by_id(pro.id, client.id)
    end

    test "invite_client_by_id rejects self-invite and unknown users" do
      pro = user_fixture()

      assert {:error, :self_invite} = Professionals.invite_client_by_id(pro.id, pro.id)
      assert {:error, :client_not_found} = Professionals.invite_client_by_id(pro.id, -1)
    end

    test "invite_client_by_id reports an already-accepted client" do
      pro = user_fixture()
      client = user_fixture()

      {:ok, inv} = Professionals.invite_client_by_id(pro.id, client.id)
      {:ok, _assignment} = Professionals.accept_invitation(inv.id, client.id)

      assert {:error, :already_client} = Professionals.invite_client_by_id(pro.id, client.id)
    end

    test "invite_client (by email) resolves the user and delegates" do
      pro = user_fixture()
      client = user_fixture()

      assert {:ok, inv} = Professionals.invite_client(pro.id, client.email, "hi")
      assert inv.client_id == client.id
      assert inv.message == "hi"

      assert {:error, :client_not_found} =
               Professionals.invite_client(pro.id, "nobody@example.com")
    end

    test "invite_client resolves an existing user by a non-canonical email alias" do
      pro = user_fixture()
      client = user_fixture(%{email: "john.doe@gmail.com"})

      # Inviting the dedotted Gmail alias must resolve to the same account
      # rather than dead-ending as :client_not_found.
      assert {:ok, inv} = Professionals.invite_client(pro.id, "johndoe@gmail.com")
      assert inv.client_id == client.id
    end

    test "search_invitable_users matches by display name" do
      pro = user_fixture()
      alice = booked(pro, named_user("Alice Anderson"))
      _bob = booked(pro, named_user("Bob Brown"))

      assert [%{user: found, status: :invitable}] =
               Professionals.search_invitable_users(pro.id, "alice")

      assert found.id == alice.id
    end

    test "search_invitable_users matches by profile alias" do
      pro = user_fixture()
      user = booked(pro, named_user("Ignore My Name"))
      {:ok, _} = Accounts.create_user_profile(%{user_id: user.id, alias: "chefzoe", intro: "x"})

      assert [%{user: found}] = Professionals.search_invitable_users(pro.id, "chefzoe")
      assert found.id == user.id
    end

    test "search_invitable_users surfaces OAuth users with synthetic emails" do
      pro = user_fixture()
      # A Facebook login with no real email gets a synthetic `*@facebook.user`
      # address — unreachable by email, but it must still be findable by name.
      fb = booked(pro, named_user("Giorgos Fb"))
      {:ok, fb} = fb |> Ecto.Changeset.change(email: "123@facebook.user") |> Repo.update()

      assert [%{user: found, status: :invitable}] =
               Professionals.search_invitable_users(pro.id, "giorgos")

      assert found.id == fb.id
    end

    test "search_invitable_users excludes self and managed placeholder accounts" do
      pro = named_user("The Pro")
      {:ok, %{user: _managed}} = Professionals.create_managed_client(pro.id, "Managed Person")

      # The managed client has a name but is an unclaimed stand-in.
      assert Professionals.search_invitable_users(pro.id, "managed") == []
      # The professional never finds themselves.
      assert Professionals.search_invitable_users(pro.id, "the pro") == []
    end

    test "search_invitable_users annotates invited and client status" do
      pro = user_fixture()
      invited = booked(pro, named_user("Invited One"))
      client = booked(pro, named_user("Client One"))

      {:ok, _} = Professionals.invite_client_by_id(pro.id, invited.id)
      {:ok, inv} = Professionals.invite_client_by_id(pro.id, client.id)
      {:ok, _} = Professionals.accept_invitation(inv.id, client.id)

      assert [%{status: :invited}] = Professionals.search_invitable_users(pro.id, "invited one")
      assert [%{status: :client}] = Professionals.search_invitable_users(pro.id, "client one")
    end

    test "search_invitable_users never reaches someone who hasn't booked with them" do
      pro = user_fixture()
      stranger = named_user("Stranger Danger")
      # Booked with someone else: still invisible to this nutritionist.
      booked(user_fixture(), stranger)

      assert Professionals.search_invitable_users(pro.id, "stranger") == []
      # No email lookup either: that told anyone who has an account.
      assert Professionals.search_invitable_users(pro.id, stranger.email) == []
    end

    test "search_invitable_users needs at least two characters" do
      pro = user_fixture()
      _u = named_user("Alice")

      assert Professionals.search_invitable_users(pro.id, "a") == []
      assert Professionals.search_invitable_users(pro.id, " ") == []
    end

    test "unassign_nutritionist lets a client end their own link" do
      pro = user_fixture()
      client = user_fixture()

      {:ok, inv} = Professionals.invite_client_by_id(pro.id, client.id)
      {:ok, _assignment} = Professionals.accept_invitation(inv.id, client.id)
      assert Professionals.get_assignment_for_client(client.id)

      assert {:ok, _} = Professionals.unassign_nutritionist(client.id)
      assert is_nil(Professionals.get_assignment_for_client(client.id))
      # The pro no longer counts them as a client either.
      assert Professionals.count_clients(pro.id) == 0
    end

    test "unassign_nutritionist returns :not_found when unlinked" do
      client = user_fixture()
      assert {:error, :not_found} = Professionals.unassign_nutritionist(client.id)
    end
  end

  describe "ensure_client_record/2 for a login-less managed client" do
    test "never copies the internal placeholder address into the client file" do
      pro = user_fixture()

      {:ok, managed} =
        Mehungry.Accounts.create_managed_client(%{
          name: "Eleni",
          managed_by_professional_id: pro.id
        })

      assert Mehungry.Accounts.placeholder_email?(managed.email)

      {:ok, record} = Professionals.ensure_client_record(pro.id, managed)

      assert record.full_name == "Eleni"
      assert record.email == nil
    end

    test "a real address is kept" do
      pro = user_fixture()
      client = user_fixture()

      {:ok, record} = Professionals.ensure_client_record(pro.id, client)

      assert record.email == client.email
      refute Mehungry.Accounts.placeholder_email?(client.email)
    end
  end
end
