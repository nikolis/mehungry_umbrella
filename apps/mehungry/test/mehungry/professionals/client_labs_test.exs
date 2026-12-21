defmodule Mehungry.Professionals.ClientLabsTest do
  @moduledoc """
  Outside review D-2: structured lab values on a client file — one fixed unit
  per marker set by the server, written all or nothing, scoped to the file's
  nutritionist, added and deleted only for a current client, and logged with
  the date only.
  """
  use Mehungry.DataCase, async: true

  import Mehungry.AccountsFixtures

  alias Mehungry.{Accounts, Professionals, Repo}

  alias Mehungry.Professionals.{
    ClientAccessEvent,
    ClientLabValue,
    ClientLabs,
    TutorClientAssignment
  }

  alias Mehungry.Health.Condition

  setup do
    pro = user_fixture()
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)
    Repo.delete_all(ClientAccessEvent)

    %{pro: pro, client: client, record: record}
  end

  defp params(values, extra \\ %{}),
    do: Map.merge(%{"measured_on" => "2026-03-02", "values" => values}, extra)

  defp visit(record, date) do
    {:ok, note} =
      Professionals.create_consultation_note(%{
        professional_client_id: record.id,
        visit_date: date,
        visit_number: 1
      })

    note
  end

  defp events(action),
    do: Repo.all(from(e in ClientAccessEvent, where: e.action == ^action))

  describe "create_many/3" do
    test "writes each typed value in the marker's unit and skips blanks", ctx do
      assert {:ok, [hba1c, k]} =
               Professionals.create_client_lab_values(
                 ctx.pro.id,
                 ctx.record,
                 params(%{"hba1c" => "6,1", "potassium" => " 4.2 ", "ldl" => "", "hdl" => "  "})
               )

      assert {hba1c.marker, hba1c.value, hba1c.unit} == {"hba1c", 6.1, "%"}
      assert {k.marker, k.value, k.unit} == {"potassium", 4.2, "mmol/L"}
      assert hba1c.measured_on == ~D[2026-03-02]
      assert Repo.aggregate(ClientLabValue, :count) == 2
    end

    test "nothing typed is :no_values", ctx do
      assert {:error, :no_values} =
               ClientLabs.create_many(ctx.pro.id, ctx.record, params(%{"ldl" => ""}))

      assert {:error, :no_values} = ClientLabs.create_many(ctx.pro.id, ctx.record, %{})
    end

    test "a value out of bounds is a structured reason and nothing is written", ctx do
      assert {:error, errors} =
               ClientLabs.create_many(
                 ctx.pro.id,
                 ctx.record,
                 params(%{"hba1c" => "6.1", "glucose_fasting" => "5.4", "ldl" => "abc"})
               )

      assert errors == %{
               "glucose_fasting" => {:out_of_range, 20, 1000},
               "ldl" => :not_a_number
             }

      assert Repo.aggregate(ClientLabValue, :count) == 0
      assert events("lab_values_added") == []
    end

    test "an unknown marker is ignored and a forged unit cannot be set", ctx do
      assert {:error, :no_values} =
               ClientLabs.create_many(ctx.pro.id, ctx.record, params(%{"cortisol" => "12"}))

      assert {:ok, [value]} =
               ClientLabs.create_many(
                 ctx.pro.id,
                 ctx.record,
                 params(%{"ldl" => "130", "cortisol" => "12"}, %{"unit" => "mmol/L"})
               )

      assert {value.marker, value.unit} == {"ldl", "mg/dL"}
    end

    test "the changeset refuses a marker not on the list" do
      changeset =
        ClientLabValue.changeset(%ClientLabValue{marker: "cortisol", unit: "x"}, %{
          "value" => "1",
          "measured_on" => "2026-01-01"
        })

      refute changeset.valid?
      assert {_, [reason: :unknown_marker]} = changeset.errors[:marker]
    end

    test "a visit of another file is :foreign_visit", ctx do
      other_client = user_fixture()

      Repo.insert!(%TutorClientAssignment{
        professional_id: ctx.pro.id,
        client_id: other_client.id
      })

      {:ok, other_record} = Professionals.ensure_client_record(ctx.pro.id, other_client)
      foreign = visit(other_record, ~D[2026-02-01])

      for id <- [to_string(foreign.id), "nope", "999999999"] do
        assert {:error, %{consultation_note_id: :foreign_visit}} =
                 ClientLabs.create_many(
                   ctx.pro.id,
                   ctx.record,
                   params(%{"ldl" => "130"}, %{"consultation_note_id" => id})
                 )
      end

      assert Repo.aggregate(ClientLabValue, :count) == 0
    end

    test "a blank date takes the visit's date; no date at all is required", ctx do
      note = visit(ctx.record, ~D[2026-01-15])

      assert {:ok, [value]} =
               ClientLabs.create_many(
                 ctx.pro.id,
                 ctx.record,
                 params(%{"egfr" => "58"}, %{
                   "measured_on" => "",
                   "consultation_note_id" => to_string(note.id)
                 })
               )

      assert value.measured_on == ~D[2026-01-15]
      assert value.consultation_note_id == note.id

      assert {:error, %{measured_on: :required}} =
               ClientLabs.create_many(
                 ctx.pro.id,
                 ctx.record,
                 params(%{"egfr" => "58"}, %{"measured_on" => ""})
               )

      assert {:error, %{measured_on: :required}} =
               ClientLabs.create_many(
                 ctx.pro.id,
                 ctx.record,
                 params(%{"egfr" => "58"}, %{"measured_on" => "02/03/2026"})
               )
    end

    test "a date after tomorrow is :future_date", ctx do
      future = Date.utc_today() |> Date.add(3) |> Date.to_iso8601()

      assert {:error, %{measured_on: :future_date}} =
               ClientLabs.create_many(
                 ctx.pro.id,
                 ctx.record,
                 params(%{"egfr" => "58"}, %{"measured_on" => future})
               )

      tomorrow = Date.utc_today() |> Date.add(1) |> Date.to_iso8601()

      assert {:ok, _} =
               ClientLabs.create_many(
                 ctx.pro.id,
                 ctx.record,
                 params(%{"egfr" => "58"}, %{"measured_on" => tomorrow})
               )
    end

    test "another nutritionist gets :not_found; a past client :not_current", ctx do
      other = user_fixture()

      assert {:error, :not_found} =
               ClientLabs.create_many(other.id, ctx.record, params(%{"ldl" => "130"}))

      Repo.delete_all(TutorClientAssignment)

      assert {:error, :not_current} =
               ClientLabs.create_many(ctx.pro.id, ctx.record, params(%{"ldl" => "130"}))

      assert Repo.aggregate(ClientLabValue, :count) == 0
    end

    test "one access-log line per save, carrying only the date", ctx do
      {:ok, _} =
        ClientLabs.create_many(
          ctx.pro.id,
          ctx.record,
          params(%{"ldl" => "130", "hdl" => "45"})
        )

      assert [event] = events("lab_values_added")
      assert event.details == %{"on" => "2026-03-02"}
      assert event.professional_client_id == ctx.record.id
    end
  end

  describe "list/2 and delete/2" do
    setup ctx do
      {:ok, [older]} =
        ClientLabs.create_many(ctx.pro.id, ctx.record, params(%{"ldl" => "150"}))

      {:ok, [newer]} =
        ClientLabs.create_many(
          ctx.pro.id,
          ctx.record,
          params(%{"ldl" => "120"}, %{"measured_on" => "2026-05-01"})
        )

      %{older: older, newer: newer}
    end

    test "lists the owner's values newest first; nobody else's", ctx do
      assert [%{id: n}, %{id: o}] =
               Professionals.list_client_lab_values(ctx.pro.id, ctx.record.id)

      assert {n, o} == {ctx.newer.id, ctx.older.id}

      assert Professionals.list_client_lab_values(user_fixture().id, ctx.record.id) == []
      assert Professionals.list_client_lab_values(ctx.pro.id, "x") == []
    end

    test "only the owner deletes, only for a current client; logged with the date", ctx do
      other = user_fixture()
      assert {:error, :not_found} = ClientLabs.delete(other.id, ctx.older.id)
      assert {:error, :not_found} = ClientLabs.delete(ctx.pro.id, -1)

      assert {:ok, _} = Professionals.delete_client_lab_value(ctx.pro.id, ctx.older.id)
      assert [event] = events("lab_value_deleted")
      assert event.details == %{"on" => "2026-03-02"}

      Repo.delete_all(TutorClientAssignment)
      assert {:error, :not_current} = ClientLabs.delete(ctx.pro.id, ctx.newer.id)
      assert Repo.get(ClientLabValue, ctx.newer.id)
    end

    test "deleting a visit keeps the value without its link; the file takes them all", ctx do
      note = visit(ctx.record, ~D[2026-06-01])

      {:ok, [linked]} =
        ClientLabs.create_many(
          ctx.pro.id,
          ctx.record,
          params(%{"hba1c" => "6.0"}, %{"consultation_note_id" => to_string(note.id)})
        )

      assert [%{visit_number: 1} | _] =
               Enum.filter(
                 ClientLabs.list(ctx.pro.id, ctx.record.id),
                 &(&1.id == linked.id)
               )

      Repo.delete!(note)
      assert Repo.get!(ClientLabValue, linked.id).consultation_note_id == nil

      {:ok, _} = Professionals.delete_client_record(ctx.record)
      assert Repo.aggregate(ClientLabValue, :count) == 0
    end

    test "deleting the nutritionist's account removes the values", ctx do
      {:ok, _} = Accounts.Admin.delete_user(ctx.pro)
      assert Repo.aggregate(ClientLabValue, :count) == 0
    end
  end

  describe "adult_ranges?/1" do
    defp intake(record, attrs) do
      {:ok, intake} =
        Professionals.create_intake(
          Map.merge(%{professional_client_id: record.id, assessed_on: ~D[2026-01-01]}, attrs)
        )

      intake
    end

    test "true for an adult who is not pregnant", ctx do
      intake(ctx.record, %{age: 45, sex: "female"})
      assert Professionals.client_lab_adult_ranges?(ctx.record.id)
    end

    test "false with no assessment, no age, or a child", ctx do
      refute ClientLabs.adult_ranges?(ctx.record.id)
      intake(ctx.record, %{sex: "female"})
      refute ClientLabs.adult_ranges?(ctx.record.id)
      intake(ctx.record, %{age: 12, sex: "female", assessed_on: ~D[2026-02-01]})
      refute ClientLabs.adult_ranges?(ctx.record.id)
    end

    test "false in pregnancy, and with only a gestational-diabetes condition", ctx do
      intake(ctx.record, %{age: 31, sex: "female"})
      assert ClientLabs.adult_ranges?(ctx.record.id)

      condition =
        Repo.insert!(%Condition{name: "Gestational diabetes (D-2 test)"})

      {:ok, _} = Professionals.add_client_condition(ctx.record.id, condition.id)
      refute ClientLabs.adult_ranges?(ctx.record.id)
    end

    test "false with pregnancy weeks on the assessment", ctx do
      intake(ctx.record, %{age: 31, sex: "female", pregnancy_weeks: 20})
      refute ClientLabs.adult_ranges?(ctx.record.id)
    end
  end

  describe "client_labs_export/2" do
    test "owner only, oldest first, logged", ctx do
      {:ok, _} =
        ClientLabs.create_many(
          ctx.pro.id,
          ctx.record,
          params(%{"ldl" => "120"}, %{"measured_on" => "2026-05-01"})
        )

      {:ok, _} = ClientLabs.create_many(ctx.pro.id, ctx.record, params(%{"ldl" => "150"}))

      assert :error = Professionals.client_labs_export(user_fixture().id, ctx.record.id)
      assert events("exported_labs") == []

      assert {:ok, %{values: [first, second]}} =
               Professionals.client_labs_export(ctx.pro.id, ctx.record.id)

      assert {first.measured_on, second.measured_on} == {~D[2026-03-02], ~D[2026-05-01]}
      assert [_] = events("exported_labs")
    end
  end
end
