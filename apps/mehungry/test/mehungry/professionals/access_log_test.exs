defmodule Mehungry.Professionals.AccessLogTest do
  @moduledoc """
  Outside review D-8: the access log of a client file — who opened, changed or
  exported it. It never fails the caller, holds no health data, records an
  "opened" once per clock hour, and is read by the file's nutritionist only.
  """
  use Mehungry.DataCase

  import Ecto.Query, only: [from: 2]
  import Mehungry.AccountsFixtures

  alias Mehungry.{Onboarding, Professionals, Repo}
  alias Mehungry.Health.Condition
  alias Mehungry.ObanWorkers.ClientAccessLogPurgeWorker
  alias Mehungry.Professionals.{AccessLog, ClientAccessEvent, TutorClientAssignment}
  alias Mehungry.Professionals.DietaryHistory.Importer

  setup do
    pro = user_fixture()
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    %{pro: pro, client: client}
  end

  defp file(ctx) do
    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: ctx.pro.id,
        user_id: ctx.client.id,
        full_name: "Aoife Byrne"
      })

    record
  end

  defp events(ctx),
    do:
      Repo.all(
        from e in ClientAccessEvent,
          where: e.professional_id == ^ctx.pro.id and e.client_id == ^ctx.client.id,
          order_by: [asc: e.id]
      )

  defp actions(ctx), do: Enum.map(events(ctx), & &1.action)
  defp clear, do: Repo.delete_all(ClientAccessEvent)

  defp age(event, by) do
    Repo.update_all(from(e in ClientAccessEvent, where: e.id == ^event.id), set: by)
  end

  describe "what the file's changes write" do
    test "creating, editing and deleting the file", ctx do
      record = file(ctx)

      assert [%{action: "file_created", actor_id: actor, actor_role: "professional"} = created] =
               events(ctx)

      assert actor == ctx.pro.id
      assert created.professional_client_id == record.id
      assert created.bucket == nil

      {:ok, record} = Professionals.update_client_record(record, %{phone: "+353 1 000"})
      # A save that changes nothing leaves no line.
      {:ok, record} = Professionals.update_client_record(record, %{phone: "+353 1 000"})
      # A failed save neither.
      {:error, _} = Professionals.update_client_record(record, %{full_name: ""})
      assert actions(ctx) == ~w(file_created details_edited)

      {:ok, _} = Professionals.delete_client_record(record)
      assert actions(ctx) == ~w(file_created details_edited file_deleted)
      # The lines outlive the file, without its id.
      assert Enum.all?(events(ctx), &is_nil(&1.professional_client_id))
    end

    test "a file created by the client's own action names the client", ctx do
      {:ok, _record} =
        Professionals.ensure_client_record(ctx.pro.id, ctx.client, actor_id: ctx.client.id)

      assert [%{action: "file_created", actor_id: actor, actor_role: "client"}] = events(ctx)
      assert actor == ctx.client.id

      # The file is there: nothing more is written.
      {:ok, _record} = Professionals.ensure_client_record(ctx.pro.id, ctx.client)
      assert length(events(ctx)) == 1
    end

    test "assessments and visits; a visit carries its date and nothing else", ctx do
      record = file(ctx)
      clear()

      {:ok, intake} =
        Professionals.create_intake(%{professional_client_id: record.id, weight_kg: 82.5})

      {:ok, intake} = Professionals.update_intake(intake, %{weight_kg: 81})
      {:ok, _} = Professionals.update_intake(intake, %{weight_kg: 81})
      {:error, _} = Professionals.create_intake(%{})

      {:ok, note} =
        Professionals.create_consultation_note(%{
          professional_client_id: record.id,
          visit_date: ~D[2026-12-01],
          weight_kg: 80,
          body: "Reflux after late dinners"
        })

      {:ok, note} = Professionals.update_consultation_note(note, %{body: "Reflux is better"})
      {:ok, note} = Professionals.update_consultation_note(note, %{body: "Reflux is better"})
      {:ok, _} = Professionals.delete_consultation_note(note)

      assert actions(ctx) ==
               ~w(intake_added intake_edited visit_added visit_edited visit_deleted)

      for event <- events(ctx), String.starts_with?(event.action, "visit_") do
        assert event.details == %{"on" => "2026-12-01"}
      end
    end

    test "conditions: a repeat link and an unlink of nothing write nothing", ctx do
      record = file(ctx)
      condition = Repo.insert!(%Condition{name: "Access log test condition"})
      clear()

      {:ok, _} = Professionals.add_client_condition(record.id, condition.id)
      {:ok, _} = Professionals.add_client_condition(record.id, condition.id)
      assert actions(ctx) == ~w(conditions_changed)

      {:ok, 1} = Professionals.remove_client_condition(record.id, condition.id)
      {:ok, 0} = Professionals.remove_client_condition(record.id, condition.id)
      assert actions(ctx) == ~w(conditions_changed conditions_changed)
    end

    test "allergies, diet settings and food notes", ctx do
      record = file(ctx)
      clear()

      {:ok, record} = Professionals.set_client_allergies(record, %{allergens: ["peanuts"]})
      {:ok, record} = Professionals.set_client_allergies(record, %{allergens: ["peanuts"]})
      {:ok, record} = Professionals.dismiss_allergy_suggestion(record, "allergen:nuts")
      {:ok, record} = Professionals.set_dietary_phase(record, "low_fodmap")
      {:error, :unknown_phase} = Professionals.set_dietary_phase(record, "no-such-phase")
      {:ok, record} = Professionals.set_nutrient_limits(record, %{"sodium_mg" => "2000"})
      {:ok, _record} = Professionals.set_exchange_plan(record, %{"starch" => "6"})

      {:ok, note} =
        Professionals.add_client_food_note(ctx.pro.id, ctx.client.id, %{
          "kind" => "note",
          "text" => "dislikes okra"
        })

      {:ok, _} = Professionals.delete_client_food_note(ctx.pro.id, note.id)
      {:error, :not_found} = Professionals.delete_client_food_note(ctx.pro.id, note.id)

      assert actions(ctx) ==
               ~w(allergies_changed allergies_changed diet_settings_changed
                  diet_settings_changed diet_settings_changed food_notes_changed
                  food_notes_changed)
    end

    test "questionnaire answers: the owner by default, the client when named", ctx do
      record = file(ctx)

      {:ok, question} =
        Onboarding.create_question(%{
          scope: "client",
          professional_id: ctx.pro.id,
          prompt_en: "Any food allergies?",
          question_type: "value",
          value_kind: "text",
          active: true
        })

      answers = %{to_string(question.id) => %{"value_text" => "Peanuts, anaphylaxis 2019"}}
      clear()

      {:ok, _} = Onboarding.upsert_answers("professional_client", record.id, answers, [question])

      {:ok, _} =
        Onboarding.upsert_answers("professional_client", record.id, answers, [question],
          actor_id: ctx.client.id
        )

      assert [
               %{action: "questionnaire_changed", actor_role: "professional"},
               %{action: "questionnaire_changed", actor_role: "client", actor_id: actor}
             ] = events(ctx)

      assert actor == ctx.client.id

      # A person's own onboarding answers are no client file.
      clear()
      {:ok, _} = Onboarding.upsert_answers("user", ctx.client.id, answers, [question])
      assert Repo.aggregate(ClientAccessEvent, :count) == 0
    end

    test "a CSV import is one line, whatever it held", ctx do
      content = File.read!(Path.expand("../../fixtures/dietary_history_sample.csv", __DIR__))

      assert {:ok, %{notes_count: notes}} =
               Importer.import_csv(ctx.pro.id, content, user_id: ctx.client.id)

      assert notes > 0
      assert actions(ctx) == ~w(csv_imported)
    end

    test "no line holds health data", ctx do
      record = file(ctx)
      condition = Repo.insert!(%Condition{name: "Access log secret condition"})
      {:ok, _} = Professionals.add_client_condition(record.id, condition.id)

      {:ok, record} =
        Professionals.set_client_allergies(record, %{allergy_notes: "Carries adrenaline"})

      {:ok, _} =
        Professionals.create_consultation_note(%{
          professional_client_id: record.id,
          visit_date: ~D[2026-12-01],
          weight_kg: 80,
          body: "Reflux after late dinners"
        })

      for event <- events(ctx) do
        assert Map.keys(event.details) -- ["on", "week"] == []
        dump = inspect(Map.from_struct(event))
        refute dump =~ "adrenaline"
        refute dump =~ "Reflux"
        refute dump =~ "secret condition"
      end

      # Whatever a caller passes, only the two dates are kept.
      :ok =
        AccessLog.log(ctx.pro.id, ctx.client.id, "visit_added",
          details: %{"on" => ~D[2026-12-02], "weight_kg" => 80, note: "x"}
        )

      assert List.last(events(ctx)).details == %{"on" => "2026-12-02"}
    end
  end

  describe "exports" do
    test "the visits export, for the owner only", ctx do
      record = file(ctx)
      other = user_fixture()
      clear()

      assert {:ok, _} = Professionals.client_visits_export(ctx.pro.id, record.id)
      assert :error = Professionals.client_visits_export(other.id, record.id)

      assert [%{action: "exported_visits", actor_id: actor}] = Repo.all(ClientAccessEvent)
      assert actor == ctx.pro.id
    end

    test "the client list: one line per client in it, with or without a file", ctx do
      no_file = user_fixture()
      Repo.insert!(%TutorClientAssignment{professional_id: ctx.pro.id, client_id: no_file.id})
      record = file(ctx)
      clear()

      rows = Professionals.client_roster_export(ctx.pro.id)
      assert length(rows) == 2

      logged =
        Repo.all(from e in ClientAccessEvent, select: {e.client_id, e.professional_client_id})

      assert Enum.sort(logged) == Enum.sort([{ctx.client.id, record.id}, {no_file.id, nil}])

      assert Enum.all?(
               Repo.all(ClientAccessEvent),
               &(&1.action == "exported_client_list" and &1.actor_role == "professional" and
                   &1.inserted_at != nil)
             )

      # A nutritionist with no clients writes nothing.
      clear()
      assert Professionals.client_roster_export(user_fixture().id) == []
      assert Repo.aggregate(ClientAccessEvent, :count) == 0
    end

    test "the client's own copy names the client; a file about someone else writes nothing",
         ctx do
      record = file(ctx)
      clear()

      assert %{} = Professionals.client_record_export(ctx.client.id, record.id)
      assert Professionals.client_record_export(user_fixture().id, record.id) == nil

      assert [%{action: "client_downloaded_copy", actor_role: "client", actor_id: actor}] =
               Repo.all(ClientAccessEvent)

      assert actor == ctx.client.id
    end
  end

  describe "opening a page" do
    test "once per actor, page and clock hour", ctx do
      :ok = Professionals.log_client_access(ctx.pro.id, ctx.client.id, "opened")
      :ok = Professionals.log_client_access(ctx.pro.id, ctx.client.id, "opened")
      assert [%{bucket: %DateTime{minute: 0, second: 0}} = first] = events(ctx)

      # An hour that has passed: a new line.
      age(first, bucket: DateTime.add(first.bucket, -3600, :second))
      :ok = Professionals.log_client_access(ctx.pro.id, ctx.client.id, "opened")
      assert length(events(ctx)) == 2

      # Another page, and another account, are lines of their own.
      :ok = Professionals.log_client_access(ctx.pro.id, ctx.client.id, "opened_record")
      :ok = Professionals.log_client_access(ctx.pro.id, ctx.client.id, "opened_record")

      :ok =
        Professionals.log_client_access(ctx.pro.id, ctx.client.id, "opened",
          actor_id: user_fixture().id
        )

      assert actions(ctx) == ~w(opened opened opened_record opened)
      assert List.last(events(ctx)).actor_role == "other"

      # A change is never folded into an hour.
      :ok = Professionals.log_client_access(ctx.pro.id, ctx.client.id, "plan_sent")
      :ok = Professionals.log_client_access(ctx.pro.id, ctx.client.id, "plan_sent")
      assert length(events(ctx)) == 6
    end

    test "a client with no file yet is logged by the pair", ctx do
      :ok = Professionals.log_client_access(ctx.pro.id, ctx.client.id, "opened")
      assert [%{professional_client_id: nil}] = events(ctx)
    end
  end

  describe "the log never fails the caller" do
    test "an unknown action or a client that is no account writes nothing", ctx do
      assert :ok = AccessLog.log(ctx.pro.id, ctx.client.id, "made_tea")
      assert :ok = AccessLog.log(ctx.pro.id, -1, "opened")
      assert :ok = AccessLog.log(nil, nil, "opened")
      assert :ok = AccessLog.log_record(-1, "details_edited")
      assert :ok = AccessLog.log_record(nil, "details_edited")
      assert :ok = AccessLog.log_many(ctx.pro.id, [{-1, nil}], "exported_client_list")
      assert :ok = AccessLog.log_many(ctx.pro.id, [{ctx.client.id, nil}], "made_tea")
      assert Repo.aggregate(ClientAccessEvent, :count) == 0
    end

    test "a failed line inside a transaction leaves it committable", ctx do
      assert {:ok, record} =
               Repo.transaction(fn ->
                 :ok = AccessLog.log(ctx.pro.id, -1, "opened")
                 file(ctx)
               end)

      assert Repo.get!(Professionals.ProfessionalClient, record.id)
      assert actions(ctx) == ~w(file_created)
    end
  end

  describe "list/3" do
    test "newest first, in pages, for the file's nutritionist only", ctx do
      for _ <- 1..5, do: AccessLog.log(ctx.pro.id, ctx.client.id, "plan_sent")
      ids = ctx |> events() |> Enum.map(& &1.id) |> Enum.reverse()

      page = Professionals.client_access_log(ctx.pro.id, ctx.client.id, limit: 2)
      assert Enum.map(page.entries, & &1.id) == Enum.take(ids, 2)
      assert page.more?

      page2 =
        Professionals.client_access_log(ctx.pro.id, ctx.client.id,
          limit: 2,
          cursor: page.next_cursor
        )

      assert Enum.map(page2.entries, & &1.id) == ids |> Enum.drop(2) |> Enum.take(2)

      page3 =
        Professionals.client_access_log(ctx.pro.id, ctx.client.id,
          limit: 2,
          cursor: page2.next_cursor
        )

      assert Enum.map(page3.entries, & &1.id) == Enum.drop(ids, 4)
      refute page3.more?

      # Another nutritionist reads nothing of it.
      assert %{entries: [], more?: false} =
               Professionals.client_access_log(user_fixture().id, ctx.client.id)

      assert %{entries: []} = Professionals.client_access_log(ctx.pro.id, nil)
    end
  end

  describe "retention" do
    test "lines older than 24 months are deleted, by the daily worker", ctx do
      for _ <- 1..3, do: AccessLog.log(ctx.pro.id, ctx.client.id, "plan_sent")
      [old, edge, _fresh] = events(ctx)
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      age(old, inserted_at: DateTime.add(now, -750 * 86_400, :second))
      age(edge, inserted_at: DateTime.add(now, -700 * 86_400, :second))

      assert :ok = ClientAccessLogPurgeWorker.perform(%Oban.Job{})
      assert ctx |> events() |> Enum.map(& &1.id) == [edge.id, List.last(events(ctx)).id]
      assert AccessLog.purge_expired() == 0
    end
  end
end
