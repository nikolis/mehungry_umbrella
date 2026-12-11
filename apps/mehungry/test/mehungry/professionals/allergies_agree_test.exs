defmodule Mehungry.Professionals.AllergiesAgreeTest do
  @moduledoc """
  Worklist 6-A, core: peanuts are not tree nuts, compound foods carry their
  allergens, free text is split on full stops and Greek food words are looked up
  as English catalogue words, and what is inferred is a suggestion with its
  source — confirmed or dismissed by the nutritionist, printed only when
  confirmed (with what the note says about it).
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Food.{Allergens, GreekFoodNames, IngredientTranslation}
  alias Mehungry.Professionals
  alias Mehungry.Professionals.{ClientAllergies, TutorClientAssignment}
  alias Mehungry.Repo

  describe "peanuts and tree nuts" do
    test "αράπικα φιστίκια and φιστικοβούτυρο are peanuts only, φιστίκια Αιγίνης tree nuts only" do
      assert Allergens.codes_in_text("Αράπικα φιστίκια") == {["peanuts"], []}
      assert Allergens.codes_in_text("φιστικοβούτυρο") == {["peanuts"], []}
      assert Allergens.codes_in_text("φιστίκια Αιγίνης") == {["nuts"], []}

      # Bare "φιστίκια" is either in everyday Greek: both.
      {both, []} = Allergens.codes_in_text("φιστίκια")
      assert "peanuts" in both and "nuts" in both

      assert Allergens.codes_in_names(["Αράπικα φιστίκια ψημένα"], ["nuts"]) == []
      assert [{"peanuts", _}] = Allergens.codes_in_names(["Αράπικα φιστίκια ψημένα"], ["peanuts"])
      assert Allergens.codes_in_names(["Φιστίκια Αιγίνης"], ["peanuts"]) == []
    end
  end

  describe "compound foods" do
    test "carry the allergens of what they are made of" do
      for {name, codes} <- [
            {"Hummus", ["sesame"]},
            {"Χούμους", ["sesame"]},
            {"Basil pesto", ["milk", "nuts"]},
            {"Baklava", ["gluten", "nuts"]},
            {"Τζατζίκι", ["milk"]},
            {"Worcestershire sauce", ["fish"]},
            {"Chicken satay", ["peanuts"]},
            {"Soy sauce", ["gluten", "soy"]},
            {"Nougat", ["nuts"]},
            {"Granola", ["gluten", "nuts"]},
            {"Beer, regular", ["gluten"]},
            {"Σπανακόπιτα", ["eggs", "gluten", "milk"]},
            {"Moussaka", ["eggs", "gluten", "milk"]}
          ] do
        found = [name] |> Allergens.codes_in_names(Allergens.codes()) |> Enum.map(&elem(&1, 0))

        for code <- codes,
            do: assert(code in found, "#{name} should hold #{code}, found #{inspect(found)}")
      end
    end
  end

  describe "free text" do
    test "is split on full stops too" do
      allergies =
        ClientAllergies.for_file(
          %{allergens: [], intolerances: [], allergy_notes: "έχει EpiPen. Ακτινίδιο (σοβαρή)"},
          nil
        )

      assert allergies.unchecked == ["Ακτινίδιο (σοβαρή)"]
      assert "ακτινίδιο" in allergies.unchecked_terms
    end

    test "a Greek food word is also checked under its English catalogue name" do
      Mehungry.Languages.get_language_by_name("el") ||
        Mehungry.Languages.create_language(%{name: "el"})

      kiwi = ingredient_fixture(%{name: "Kiwifruit, green, raw #{System.unique_integer()}"})

      Repo.insert!(%IngredientTranslation{
        ingredient_id: kiwi.id,
        language_name: "el",
        name: "ακτινίδιο πράσινο"
      })

      assert GreekFoodNames.english_words(["ακτινίδιο"]) == ["kiwifruit"]
      assert GreekFoodNames.english_words(["kiwi"]) == []

      allergies =
        ClientAllergies.for_file(
          %{allergens: [], intolerances: [], allergy_notes: "Ακτινίδιο (σοβαρή)"},
          nil
        )

      assert "kiwifruit" in allergies.unchecked_terms
      assert ClientAllergies.codes_in_names(["Kiwifruit, gold, raw"], allergies) == ["kiwifruit"]
    end
  end

  describe "suggestions" do
    setup do
      pro = user_fixture()
      client = user_fixture()
      Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
      {:ok, record} = Professionals.ensure_client_record(pro.id, client)
      %{pro: pro, client: client, record: record}
    end

    test "what free text names is suggested with its source, and still enforced", ctx do
      {:ok, _} =
        Professionals.set_client_allergies(ctx.record, %{
          "allergens" => ["milk"],
          "allergy_notes" => "Peanut allergy (anaphylaxis)"
        })

      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)

      assert [%{key: "allergen:peanuts", sources: [:notes], text: "Peanut allergy (anaphylaxis)"}] =
               allergies.suggestions

      assert Enum.sort(allergies.allergens) == ["milk", "peanuts"]
    end

    test "dismissing stops it being suggested and enforced; confirming ticks it", ctx do
      {:ok, record} =
        Professionals.set_client_allergies(ctx.record, %{
          "allergy_notes" => "Αράπικα φιστίκια; φιστίκια"
        })

      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)
      assert Enum.map(allergies.suggestions, & &1.key) == ["allergen:nuts", "allergen:peanuts"]

      {:ok, record} = Professionals.dismiss_allergy_suggestion(record, "allergen:nuts")
      {:ok, record} = Professionals.confirm_allergy_suggestion(record, "allergen:peanuts")

      assert record.allergens == ["peanuts"]
      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)
      assert allergies.suggestions == []
      assert allergies.allergens == ["peanuts"]
    end

    test "confirming an allergy with a reaction keeps the reaction and prints it (9-D)", ctx do
      {:ok, _intake} =
        Professionals.create_intake(%{
          professional_client_id: ctx.record.id,
          details: %{"allergies" => "Καρύδια (αναφυλαξία 2019)"}
        })

      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)
      assert [%{key: "allergen:" <> code} = s] = allergies.suggestions

      {:ok, record} = Professionals.confirm_allergy_suggestion(ctx.record, s.key, s.text)
      assert code in record.allergens
      assert record.allergy_notes == "Καρύδια (αναφυλαξία 2019)"

      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)
      assert allergies.suggestions == []

      assert Mehungry.Professionals.ClientAllergies.reaction_for(allergies, code) ==
               "αναφυλαξία 2019"

      assert [line] =
               Mehungry.Professionals.ClientAllergies.print_lines(allergies, fn _, c -> c end)

      assert line == code <> " — αναφυλαξία 2019"
    end

    test "a food named only in the intake is suggested; confirming copies it into the note",
         ctx do
      {:ok, _intake} =
        Professionals.create_intake(%{
          professional_client_id: ctx.record.id,
          details: %{"allergies" => "mango"}
        })

      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)
      assert [%{kind: :entry, text: "mango", sources: [:intake]} = s] = allergies.suggestions
      assert "mango" in allergies.unchecked_terms

      {:ok, record} = Professionals.confirm_allergy_suggestion(ctx.record, s.key, s.text)
      assert record.allergy_notes == "mango"
      assert Professionals.client_allergies(ctx.pro.id, ctx.client.id).suggestions == []
    end

    test "the client's own answers can be dismissed; a changed answer comes back", ctx do
      {:ok, _} =
        Professionals.grant_clinical_consent(
          ctx.client.id,
          Professionals.clinical_consent_version()
        )

      {:ok, _} = Mehungry.Accounts.update_food_safety(ctx.client.id, %{"allergens" => ["sesame"]})

      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)
      assert [%{key: "allergen:sesame", sources: [:client]}] = allergies.suggestions

      assert [%{key: "allergen:sesame"} = s] =
               Professionals.client_allergies(ctx.pro.id, ctx.client.id).suggestions

      {:ok, record} =
        Professionals.dismiss_allergy_suggestion(ctx.record, ClientAllergies.dismiss_key(s))

      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)
      refute "sesame" in allergies.allergens
      assert allergies.suggestions == []
      assert [%{kind: :allergen, code: "sesame", stored: stored}] = allergies.dismissed

      # Restored: suggested and enforced again.
      {:ok, _} = Professionals.restore_allergy_suggestion(record, stored)
      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)
      assert "sesame" in allergies.allergens
      assert allergies.dismissed == []
    end

    test "a dismissed client answer returns when the client changes it", ctx do
      {:ok, _} =
        Professionals.grant_clinical_consent(
          ctx.client.id,
          Professionals.clinical_consent_version()
        )

      {:ok, q} = answer_allergy_question(ctx, "Φυστίκια")

      s =
        Enum.find(
          Professionals.client_allergies(ctx.pro.id, ctx.client.id).suggestions,
          &(&1.key == "allergen:peanuts")
        )

      {:ok, _} =
        Professionals.dismiss_allergy_suggestion(ctx.record, ClientAllergies.dismiss_key(s))

      assert Enum.filter(
               Professionals.client_allergies(ctx.pro.id, ctx.client.id).suggestions,
               &(&1.key == s.key)
             ) == []

      Mehungry.Onboarding.upsert_answers(
        "professional_client",
        ctx.record.id,
        %{to_string(q.id) => %{"value_text" => "Φυστίκια (αναφυλαξία)"}},
        [q]
      )

      assert Enum.any?(
               Professionals.client_allergies(ctx.pro.id, ctx.client.id).suggestions,
               &(&1.key == s.key)
             )
    end

    # 8-C: what the client wrote in the nutritionist's questionnaire reaches the card.
    defp answer_allergy_question(ctx, text) do
      {:ok, q} =
        Mehungry.Onboarding.create_question(%{
          "scope" => "client",
          "professional_id" => ctx.pro.id,
          "prompt_en" => "Allergies",
          "prompt_el" => "Αλλεργίες",
          "question_type" => "value",
          "source_key" => "allergies"
        })

      Mehungry.Onboarding.upsert_answers(
        "professional_client",
        ctx.record.id,
        %{to_string(q.id) => %{"value_text" => text}},
        [q]
      )

      {:ok, q}
    end

    test "an allergy the client wrote in the questionnaire is suggested and enforced", ctx do
      {:ok, _} =
        Professionals.grant_clinical_consent(
          ctx.client.id,
          Professionals.clinical_consent_version()
        )

      answer_allergy_question(ctx, "Γαρίδες (κνίδωση) και ακτινίδιο")

      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)

      assert %{sources: [:client], text: "Γαρίδες (κνίδωση)"} =
               Enum.find(allergies.suggestions, &(&1.key == "allergen:crustaceans"))

      assert %{kind: :entry, sources: [:client]} =
               Enum.find(allergies.suggestions, &(&1.text == "ακτινίδιο"))

      # Enforced until the nutritionist decides; the plain key (how a note is
      # dismissed) leaves the client's word in place.
      assert "crustaceans" in allergies.allergens
      assert "ακτινίδιο" in allergies.unchecked_terms

      {:ok, _} = Professionals.dismiss_allergy_suggestion(ctx.record, "allergen:crustaceans")
      assert "crustaceans" in Professionals.client_allergies(ctx.pro.id, ctx.client.id).allergens

      # The AI draft's context sees it too.
      context = Mehungry.Professionals.ClientMealContext.resolve(ctx.pro.id, ctx.client.id)
      assert Enum.any?(context.allergies, &(&1 =~ "rustacean"))
    end

    test "without consent the questionnaire answer is neither shown nor used", ctx do
      answer_allergy_question(ctx, "Γαρίδες")

      allergies = Professionals.client_allergies(ctx.pro.id, ctx.client.id)
      refute "crustaceans" in allergies.allergens
      assert allergies.suggestions == []
    end
  end

  describe "print_lines/2" do
    test "recorded allergens with what the note says about them, then the rest of the note" do
      labeler = fn _kind, code -> Allergens.label(code) end

      allergies =
        ClientAllergies.for_file(
          %{
            allergens: ["peanuts"],
            intolerances: ["lactose"],
            allergy_notes: "Peanut allergy (anaphylaxis, carries an EpiPen); kiwi; tree nuts"
          },
          nil
        )

      assert ClientAllergies.print_lines(allergies, labeler) == [
               "Peanuts — anaphylaxis, carries an EpiPen",
               "Lactose",
               "kiwi",
               "tree nuts"
             ]

      # "tree nuts" is in the note (printed in its words), but Tree nuts isn't
      # printed as a confirmed allergen until ticked.
      refute "Tree nuts" in ClientAllergies.print_lines(allergies, labeler)
    end
  end
end
