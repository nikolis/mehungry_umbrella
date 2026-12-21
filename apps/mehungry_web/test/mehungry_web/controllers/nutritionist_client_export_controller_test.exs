defmodule MehungryWeb.NutritionistClientExportControllerTest do
  @moduledoc """
  The nutritionist's own client files as CSV (outside review C-7): the client
  list and one client's visits, in the page's language, the owner's files only,
  with spreadsheet formulas neutralised.
  """
  use MehungryWeb.ConnCase

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Health.Condition
  alias Mehungry.Professionals.TutorClientAssignment

  @roster "/nutritionist/exports/clients.csv"
  @bom <<0xEF, 0xBB, 0xBF>>

  setup %{conn: conn} do
    nutritionist = Mehungry.AccountsFixtures.user_fixture()
    client = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(nutritionist.id)
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client.id,
        full_name: "Maria Exported",
        phone: "+30 210 1234567"
      })

    {:ok, record} =
      Professionals.set_client_allergies(record, %{
        allergens: ["peanuts"],
        intolerances: ["lactose"],
        allergy_notes: "Carries adrenaline"
      })

    %{
      conn: log_in_user(conn, nutritionist),
      nutritionist: nutritionist,
      client: client,
      record: record
    }
  end

  defp visits_path(record_id), do: "/nutritionist/exports/clients/#{record_id}/visits.csv"

  defp visit(record, attrs) do
    {:ok, note} =
      Professionals.create_consultation_note(Map.put(attrs, :professional_client_id, record.id))

    note
  end

  defp intake(record, attrs) do
    {:ok, intake} =
      Professionals.create_intake(Map.put(attrs, :professional_client_id, record.id))

    intake
  end

  defp lines(body) do
    assert @bom <> rest = body
    assert String.ends_with?(rest, "\r\n")
    String.split(rest, "\r\n", trim: true)
  end

  defp other_nutritionist do
    other = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(other.id)
    other
  end

  describe "client list" do
    test "downloads the clients as a CSV attachment", %{conn: conn, record: record} do
      condition = Repo.insert!(%Condition{name: "Export Controller Condition"})
      {:ok, _} = Professionals.add_client_condition(record.id, condition.id)
      today = Date.utc_today()

      intake(record, %{
        assessed_on: Date.add(today, -20),
        height_m: 1.65,
        weight_kg: 74.0,
        sex: "female",
        target_kcal: 1800,
        target_protein_pct: 25,
        target_carbs_pct: 45,
        target_fat_pct: 30,
        goal: "Lose 5 kg",
        details: %{"reason_for_visit" => "Tired", "medications" => "None"}
      })

      visit(record, %{visit_date: Date.add(today, -2), weight_kg: 72.5, waist_cm: 80.0})

      conn = get(conn, @roster)
      body = response(conn, 200)

      assert [type] = get_resp_header(conn, "content-type")
      assert type =~ "text/csv"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "attachment"
      assert disposition =~ ~r/m3hungry-clients-\d{4}-\d{2}-\d{2}\.csv/
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]

      assert [header, row] = lines(body)

      assert header ==
               ~s|"Full name","Status","Date of birth","Email","Phone","Address","Postal code","Sex",| <>
                 ~s|"Height (m)","Goal","Goal notes","Daily calorie target (kcal)","Protein (% of energy)",| <>
                 ~s|"Carbohydrate (% of energy)","Fat (% of energy)","Health conditions",| <>
                 ~s|"Recorded allergies","Recorded intolerances","Allergy notes","Reason for visit",| <>
                 ~s|"Allergies","Food intolerances","Food aversions","Medications","Weight (kg)",| <>
                 ~s|"Body fat (%)","Waist (cm)","Hip (cm)","Muscle mass (kg)","Measured on","Visits","Last visit"|

      assert row =~ ~s|"Maria Exported","Current client",|
      # A phone written with a leading + is kept as text, not run as a formula.
      assert row =~ ~s|"'+30 210 1234567"|
      assert row =~ ~s|"1.65",|
      assert row =~ ~s|"Lose 5 kg","1800","25","45","30","Export Controller Condition",|
      assert row =~ ~s|"Carries adrenaline","Tired",|

      assert row =~
               ~s|"None","72.5","","80","","","#{Date.add(today, -2)}","1","#{Date.add(today, -2)}"|

      [peanuts, lactose] = [
        Mehungry.Food.Allergens.label("peanuts", "en"),
        Mehungry.Food.Allergens.label("lactose", "en")
      ]

      assert row =~ ~s|"#{peanuts}","#{lactose}",|
    end

    test "a Greek session gets semicolons, decimal commas and Greek headers", %{
      conn: conn,
      record: record
    } do
      visit(record, %{visit_date: Date.utc_today(), weight_kg: 72.5})

      body =
        conn
        |> Plug.Conn.put_session("locale", "el")
        |> get(@roster)
        |> response(200)

      assert [header, row] = lines(body)
      assert header =~ ~s|"Ονοματεπώνυμο";"Κατάσταση";"Ημερομηνία γέννησης";|
      assert header =~ ~s|"Βάρος (kg)";|

      assert header =~
               ~s|"Καταγεγραμμένες αλλεργίες";"Καταγεγραμμένες δυσανεξίες";"Σημειώσεις αλλεργιών";|

      assert row =~ ~s|"Ενεργός πελάτης";|
      assert row =~ ~s|;"72,5";|
      refute row =~ "72.5"
    end

    test "a past client is in the file, marked as past", %{conn: conn, nutritionist: n, client: c} do
      {:ok, _} = Professionals.remove_client(n.id, c.id)

      assert [_header, row] = conn |> get(@roster) |> response(200) |> lines()
      assert row =~ ~s|"Maria Exported","Past client",|
    end

    test "only the signed-in nutritionist's clients", %{conn: conn} do
      other = other_nutritionist()

      body =
        conn
        |> recycle()
        |> log_in_user(other)
        |> get(@roster)
        |> response(200)

      assert [_header_only] = lines(body)
      refute body =~ "Maria Exported"
      refute body =~ "Carries adrenaline"
    end

    test "a name that is a spreadsheet formula is neutralised", %{conn: conn, record: record} do
      {:ok, _} =
        Professionals.update_client_record(record, %{
          full_name: ~s|=HYPERLINK("http://evil.example","x")|
        })

      assert [_header, row] = conn |> get(@roster) |> response(200) |> lines()
      assert String.starts_with?(row, ~s|"'=HYPERLINK(""http://evil.example"",""x"")",|)
    end

    test "the stand-in email of a client with no login is never exported", %{
      conn: conn,
      nutritionist: n
    } do
      {:ok, %{user: managed}} = Professionals.create_managed_client(n.id, "No Login")
      assert Mehungry.Accounts.placeholder_email?(managed.email)

      {:ok, _} =
        Professionals.create_client_record(%{
          professional_id: n.id,
          user_id: managed.id,
          full_name: "No Login",
          email: managed.email
        })

      body = conn |> get(@roster) |> response(200)
      assert body =~ "No Login"
      refute body =~ "m3hungry.invalid"
    end
  end

  describe "a client's visits" do
    test "downloads the visits with measurements and notes", %{conn: conn, record: record} do
      today = Date.utc_today()

      visit(record, %{
        visit_number: 1,
        visit_date: Date.add(today, -7),
        modality: "online",
        weight_kg: 74.0,
        waist_cm: 85.0,
        glutes_cm: 100.0,
        bp_systolic: 128,
        bp_diastolic: 84,
        bmi: 27.2,
        bmr_kcal: 1500,
        body: "First line\nsecond line; with \"quotes\"",
        todo: "- drink water"
      })

      conn = get(conn, visits_path(record.id))
      body = response(conn, 200)

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ~r/m3hungry-visits-#{record.id}-\d{4}-\d{2}-\d{2}\.csv/
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
      # The file name says nothing about who the client is.
      refute disposition =~ "Maria"

      assert @bom <> rest = body
      [header, row] = String.split(rest, "\r\n", parts: 2)

      assert header ==
               ~s|"Visit #","Date","Visit type","Weight (kg)","Body fat (%)","Waist (cm)","Hip (cm)",| <>
                 ~s|"Muscle mass (kg)","Mid-upper arm (cm)","Thigh (cm)","Calf (cm)",| <>
                 ~s|"Blood pressure (systolic) (mmHg)","Blood pressure (diastolic) (mmHg)",| <>
                 ~s|"Hands (cm)","Feet (cm)","Waist-to-hip ratio","BMI","BMR (kcal)","Notes","Next steps"|

      # A multi-line note stays in one quoted cell; a "-" start is guarded.
      assert row ==
               ~s|"1","#{Date.add(today, -7)}","Online","74","","85","100","","","","","128","84","","",| <>
                 ~s|"0.85","27.2","1500","First line\nsecond line; with ""quotes""","'- drink water"\r\n|
    end

    test "another nutritionist's file is answered like a missing one", %{
      conn: conn,
      record: record
    } do
      visit(record, %{visit_date: Date.utc_today(), body: "Private clinical note"})
      other = other_nutritionist()

      for id <- [record.id, record.id + 1_000_000] do
        conn = conn |> recycle() |> log_in_user(other) |> get(visits_path(id))

        assert redirected_to(conn) == "/nutritionist/clients"
        assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Record not found."
        refute conn.resp_body =~ "Maria Exported"
        refute conn.resp_body =~ "Private clinical note"
        assert get_resp_header(conn, "content-disposition") == []
      end
    end

    test "an id that is not a number redirects", %{conn: conn, record: record} do
      for id <- ["abc", "#{record.id}abc", "#{record.id}.5"] do
        conn = get(conn, visits_path(id))
        assert redirected_to(conn) == "/nutritionist/clients"
      end
    end

    test "a past client's visits are still served to the owner", %{
      conn: conn,
      nutritionist: n,
      client: c,
      record: record
    } do
      visit(record, %{visit_date: Date.utc_today(), body: "Kept after leaving"})
      {:ok, _} = Professionals.remove_client(n.id, c.id)

      assert conn |> get(visits_path(record.id)) |> response(200) =~ "Kept after leaving"
    end

    test "BMI is left empty in pregnancy", %{conn: conn, record: record} do
      intake(record, %{assessed_on: Date.utc_today(), pregnancy_weeks: 20, weight_kg: 70.0})
      visit(record, %{visit_date: Date.utc_today(), weight_kg: 71.0, bmi: 26.1, bmr_kcal: 1450})

      assert [_header, row] = conn |> get(visits_path(record.id)) |> response(200) |> lines()
      assert row =~ ~s|,"","","1450","",""|
      refute row =~ "26.1"
    end

    test "BMI and BMR are left empty for a child", %{conn: conn, record: record} do
      intake(record, %{
        assessed_on: Date.utc_today(),
        age: 9,
        sex: "male",
        height_m: 1.3,
        weight_kg: 30.0
      })

      visit(record, %{visit_date: Date.utc_today(), weight_kg: 31.0, bmi: 18.3, bmr_kcal: 1111})

      assert [_header, row] = conn |> get(visits_path(record.id)) |> response(200) |> lines()
      assert String.ends_with?(row, ~s|,"","","","",""|)
      refute row =~ "18.3"
      refute row =~ "1111"
    end
  end

  describe "a client's lab values (D-2)" do
    defp labs_path(record_id), do: "/nutritionist/exports/clients/#{record_id}/labs.csv"

    defp labs(nutritionist, record) do
      note = visit(record, %{visit_date: ~D[2026-03-02], visit_number: 4})

      {:ok, _} =
        Professionals.create_client_lab_values(nutritionist.id, record, %{
          "measured_on" => "2026-03-02",
          "consultation_note_id" => to_string(note.id),
          "values" => %{"hba1c" => "6,1", "ldl" => "130"}
        })

      {:ok, _} =
        Professionals.create_client_lab_values(nutritionist.id, record, %{
          "measured_on" => "2026-01-10",
          "values" => %{"tsh" => "2.35"}
        })
    end

    test "the owner downloads the values, oldest first", %{
      conn: conn,
      nutritionist: n,
      record: record
    } do
      labs(n, record)
      conn = get(conn, labs_path(record.id))

      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "m3hungry-lab-values-#{record.id}-"

      assert [header, tsh, hba1c, ldl] = conn |> response(200) |> lines()
      assert header == ~s|"Date","Marker","Value","Unit","Visit #"|
      assert tsh == ~s|"2026-01-10","TSH","2.35","µIU/mL",""|
      assert hba1c == ~s|"2026-03-02","HbA1c","6.1","%","4"|
      assert ldl =~ ~s|"LDL cholesterol","130","mg/dL","4"|
    end

    test "a Greek session gets semicolons and decimal commas", %{
      conn: conn,
      nutritionist: n,
      record: record
    } do
      labs(n, record)

      body =
        conn
        |> Plug.Conn.put_session("locale", "el")
        |> get(labs_path(record.id))
        |> response(200)

      assert [header | rows] = lines(body)
      assert header == ~s|"Ημερομηνία";"Δείκτης";"Τιμή";"Μονάδα";"Επίσκεψη #"|
      assert Enum.any?(rows, &(&1 =~ ~s|"HbA1c";"6,1";"%";"4"|))
    end

    test "another nutritionist is redirected", %{conn: conn, nutritionist: n, record: record} do
      labs(n, record)
      other = other_nutritionist()
      conn = conn |> recycle() |> log_in_user(other) |> get(labs_path(record.id))

      assert redirected_to(conn) == "/nutritionist/clients"
      assert get_resp_header(conn, "content-disposition") == []
    end

    test "needs the nutritionist plan", %{record: record} do
      plain = Mehungry.AccountsFixtures.user_fixture()
      conn = build_conn() |> log_in_user(plain) |> get(labs_path(record.id))
      assert redirected_to(conn) == "/upgrade?plan=pro"
    end
  end

  test "both files need the nutritionist plan, and a login", %{record: record} do
    plain = Mehungry.AccountsFixtures.user_fixture()

    for path <- [@roster, visits_path(record.id)] do
      conn = build_conn() |> log_in_user(plain) |> get(path)
      assert redirected_to(conn) == "/upgrade?plan=pro"

      conn = get(build_conn(), path)
      assert redirected_to(conn) == "/login"
    end
  end
end
