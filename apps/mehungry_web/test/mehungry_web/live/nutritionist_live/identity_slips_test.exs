defmodule MehungryWeb.NutritionistLive.IdentitySlipsTest do
  @moduledoc """
  Worklist 6-D, what 5-D left: the edit form never shows a login-less client's
  stand-in address; the Move dialog names the client as the nutritionist does
  and says the client was told only when there is a real address; Messages
  uses 5-D's wording; a session title doesn't repeat the name beside it.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.ProfessionalClient

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)

    {:ok, _} =
      Professionals.create_professional_profile(%{
        user_id: pro.id,
        specialization: "Dietitian",
        timezone: "Etc/UTC"
      })

    {:ok, %{user: liam}} = Professionals.create_managed_client(pro.id, "liam.user")
    {:ok, file} = Professionals.ensure_client_record(pro.id, liam)
    {:ok, file} = Professionals.update_client_record(file, %{full_name: "Liam Byrne"})

    %{conn: log_in_user(conn, pro), pro: pro, liam: liam, record: file}
  end

  test "the edit form shows no stand-in address, and it can't be saved", ctx do
    # An older file written before 5-D's guard.
    Repo.update!(Ecto.Changeset.change(ctx.record, email: ctx.liam.email))

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.liam.id}")
    form = view |> element("#edit-client-details") |> render_click()
    refute form =~ "clients.m3hungry.invalid"

    # Saving the form as shown clears it from the file.
    view
    |> form("#client-details-form", client: %{full_name: "Liam Byrne"})
    |> render_submit()

    assert Repo.get!(ProfessionalClient, ctx.record.id).email == nil

    # And the stand-in is never stored, whoever sends it.
    {:ok, saved} = Professionals.update_client_record(ctx.record, %{email: ctx.liam.email})
    assert saved.email == nil
  end

  test "Move names the client as the nutritionist does; no 'told' without an address", ctx do
    day = Date.add(Date.utc_today(), 3)

    {:ok, appt} =
      Professionals.create_appointment(%{
        professional_id: ctx.pro.id,
        client_id: ctx.liam.id,
        scheduled_at: NaiveDateTime.new!(day, ~T[10:00:00]),
        ends_at: NaiveDateTime.new!(day, ~T[10:45:00]),
        title: "Follow-up",
        status: "accepted"
      })

    {:ok, view, _html} = live(ctx.conn, "/nutritionist/appointments")

    html =
      render_hook(view, "propose_move", %{
        "id" => to_string(appt.id),
        "date" => Date.to_iso8601(Date.add(day, 1)),
        "time" => "14:30"
      })

    dialog = view |> element("#move-modal") |> render()
    assert dialog =~ "Liam Byrne"
    refute html =~ "liam.user —"

    html = view |> element("#move-modal button", "Move") |> render_click()
    assert html =~ "Moved."
    refute html =~ "The client has been told"
  end

  test "Messages for a client not connected yet uses 5-D's wording", ctx do
    {:ok, view, _html} = live(ctx.conn, "/nutritionist/clients/#{ctx.liam.id}?tab=messages")
    note = view |> element("#messages-no-login") |> render()
    assert note =~ "isn&#39;t connected yet"
    assert note =~ "Get their link"
    refute note =~ ~r/claim/i
  end

  test "a session title doesn't repeat the name shown beside it" do
    appt = %{title: "Aoife Byrne — follow-up"}
    assert MehungryWeb.SessionTitle.for_professional(appt, "Aoife Byrne") == "Follow-up"
    assert MehungryWeb.SessionTitle.for_professional(appt, "Maria") == "Aoife Byrne — follow-up"
    # Only the name: keep it rather than show nothing.
    assert MehungryWeb.SessionTitle.for_professional(%{title: "Aoife Byrne"}, "Aoife Byrne") ==
             "Aoife Byrne"
  end
end
