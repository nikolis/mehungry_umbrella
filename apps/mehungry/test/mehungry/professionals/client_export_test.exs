defmodule Mehungry.Professionals.ClientExportTest do
  @moduledoc """
  The data behind the nutritionist's CSV downloads (outside review C-7): the
  client list and one client's visits, the owner's files only.
  """
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo}
  alias Mehungry.Health.Condition
  alias Mehungry.Professionals.TutorClientAssignment

  setup do
    %{nutritionist: user_fixture()}
  end

  defp assign(nutritionist, client),
    do:
      Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

  defp file(nutritionist, client, attrs \\ %{}) do
    {:ok, record} =
      Professionals.create_client_record(
        Map.merge(
          %{professional_id: nutritionist.id, user_id: client.id, full_name: "A B"},
          attrs
        )
      )

    record
  end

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

  defp row(rows, user), do: Enum.find(rows, &(&1.user && &1.user.id == user.id))

  describe "roster/2" do
    test "current clients with and without a file, and past clients", %{nutritionist: n} do
      with_file = user_fixture()
      no_file = user_fixture()
      past = user_fixture()
      assign(n, with_file)
      assign(n, no_file)
      record = file(n, with_file, %{full_name: "Maria Current"})
      past_record = file(n, past, %{full_name: "Petros Past"})

      rows = Professionals.client_roster_export(n.id)
      assert length(rows) == 3

      assert %{status: :current, record: %{id: id}, visit_count: 0, latest: nil} =
               row(rows, with_file)

      assert id == record.id
      assert %{status: :current, record: nil, intake: nil, conditions: []} = row(rows, no_file)
      assert %{status: :past, record: %{id: past_id}} = row(rows, past)
      assert past_id == past_record.id
    end

    test "counts visits; a visit dated in the future is not the last visit", %{nutritionist: n} do
      client = user_fixture()
      assign(n, client)
      record = file(n, client)
      today = Date.utc_today()
      visit(record, %{visit_date: Date.add(today, -10), weight_kg: 80.0})
      visit(record, %{visit_date: Date.add(today, 1), weight_kg: 70.0})
      visit(record, %{body: "no date"})

      assert %{visit_count: 3, last_visit: last, latest: latest} =
               n.id |> Professionals.client_roster_export() |> row(client)

      assert last == Date.add(today, -10)
      assert latest.measured_on == Date.add(today, -10)
      assert latest.weight_kg == 80.0
    end

    test "the latest measurement is one dated point, never a mix", %{nutritionist: n} do
      client = user_fixture()
      assign(n, client)
      record = file(n, client)
      today = Date.utc_today()

      visit(record, %{
        visit_date: Date.add(today, -30),
        weight_kg: 82.0,
        body_fat_percentage: 31.0
      })

      visit(record, %{visit_date: Date.add(today, -3), weight_kg: 79.5})
      visit(record, %{visit_date: Date.add(today, -1), body: "talk only"})

      assert %{latest: latest} = n.id |> Professionals.client_roster_export() |> row(client)

      assert latest == %{
               measured_on: Date.add(today, -3),
               weight_kg: 79.5,
               body_fat_percentage: nil,
               waist_cm: nil,
               glutes_cm: nil,
               muscle_mass_kg: nil
             }
    end

    test "the assessment's weight is used when no visit measured anything", %{nutritionist: n} do
      client = user_fixture()
      assign(n, client)
      record = file(n, client)
      assessed = Date.add(Date.utc_today(), -5)

      intake(record, %{assessed_on: assessed, weight_kg: 66.0, height_m: 1.7, goal: "Feel better"})

      assert %{latest: latest, intake: intake, visit_count: 0} =
               n.id |> Professionals.client_roster_export() |> row(client)

      assert latest.measured_on == assessed
      assert latest.weight_kg == 66.0
      assert intake.goal == "Feel better"
    end

    test "linked conditions are listed", %{nutritionist: n} do
      client = user_fixture()
      assign(n, client)
      record = file(n, client)
      condition = Repo.insert!(%Condition{name: "Export Test Condition"})
      {:ok, _} = Professionals.add_client_condition(record.id, condition.id)

      assert %{conditions: ["Export Test Condition"]} =
               n.id |> Professionals.client_roster_export() |> row(client)
    end

    test "another nutritionist's clients and files are absent", %{nutritionist: n} do
      other = user_fixture()
      theirs = user_fixture()
      assign(other, theirs)
      record = file(other, theirs)
      visit(record, %{visit_date: Date.utc_today(), weight_kg: 90.0})

      assert Professionals.client_roster_export(n.id) == []
    end
  end

  describe "visits/3" do
    test "the owner gets the visits in order; anyone else gets :error", %{nutritionist: n} do
      client = user_fixture()
      record = file(n, client)
      today = Date.utc_today()
      visit(record, %{visit_date: today, visit_number: 2, body: "second"})
      visit(record, %{visit_date: Date.add(today, -7), visit_number: 1, body: "first"})

      assert {:ok, %{record: %{id: id}, notes: [first, second], child?: false, pregnant?: false}} =
               Professionals.client_visits_export(n.id, record.id)

      assert id == record.id
      assert {first.body, second.body} == {"first", "second"}

      other = user_fixture()
      assert Professionals.client_visits_export(other.id, record.id) == :error
      assert Professionals.client_visits_export(n.id, record.id + 1_000_000) == :error
    end

    test "a child's file is marked", %{nutritionist: n} do
      record = file(n, user_fixture())

      intake(record, %{
        assessed_on: Date.utc_today(),
        age: 9,
        sex: "male",
        height_m: 1.3,
        weight_kg: 30.0
      })

      assert {:ok, %{child?: true}} = Professionals.client_visits_export(n.id, record.id)
    end

    test "pregnancy is read from the weeks on the assessment", %{nutritionist: n} do
      record = file(n, user_fixture())
      intake(record, %{assessed_on: Date.utc_today(), pregnancy_weeks: 20, weight_kg: 70.0})

      assert {:ok, %{pregnant?: true}} = Professionals.client_visits_export(n.id, record.id)
    end

    test "pregnancy is read from a linked gestational-diabetes condition", %{nutritionist: n} do
      record = file(n, user_fixture())
      intake(record, %{assessed_on: Date.utc_today(), weight_kg: 70.0})
      assert {:ok, %{pregnant?: false}} = Professionals.client_visits_export(n.id, record.id)

      condition = Repo.insert!(%Condition{name: "Gestational diabetes (export test)"})
      {:ok, _} = Professionals.add_client_condition(record.id, condition.id)

      assert {:ok, %{pregnant?: true}} = Professionals.client_visits_export(n.id, record.id)
    end
  end
end
