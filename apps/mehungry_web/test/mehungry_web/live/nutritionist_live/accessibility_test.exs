defmodule MehungryWeb.NutritionistLive.AccessibilityTest do
  @moduledoc """
  Worklist 7-H: links keep a keyboard focus ring (the old inline
  `a:focus { outline: none }` is gone), nothing in the workspace is set under
  12 px, form controls have programmatic labels, the schedule legend doesn't
  read each status twice, and small controls carry the phone touch-target class.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Mehungry.Subscriptions

  setup %{conn: conn} do
    pro = Mehungry.AccountsFixtures.user_fixture()
    {:ok, _} = Subscriptions.upsert_subscription(pro.id, %{tier: "pro", status: "active"})
    %{conn: log_in_user(conn, pro)}
  end

  test "focus is only hidden for the mouse, never for the keyboard", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/nutritionist")

    refute html =~ ~r/a:focus\s*\{\s*outline:\s*none/
    assert html =~ ":focus:not(:focus-visible)"
  end

  test "nothing under 12 px on the main workspace pages", %{conn: conn} do
    for path <- ~w(/nutritionist /nutritionist/appointments /nutritionist/clients
                   /nutritionist/blueprints /nutritionist/onboarding-questions
                   /nutritionist/research /nutritionist/availability) do
      {:ok, _view, html} = live(conn, path)
      refute html =~ ~r/text-\[(9|10|11)px\]/, "tiny text on #{path}"
    end
  end

  test "invitation and research controls have labels", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/nutritionist/invitations")
    assert has_element?(view, ~s(label[for="invite-user-query"]))
    assert has_element?(view, ~s(label[for="invite-email"]))
    assert has_element?(view, ~s(label[for="invite-message"]))
    assert has_element?(view, ~s(#android-app-link[aria-label]))
    assert has_element?(view, ~s(#ios-app-link[aria-label]))

    {:ok, view, _html} = live(conn, "/nutritionist/research")
    assert has_element?(view, ~s(input[name="q"][aria-label]))
  end

  test "the schedule legend reads each status once", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/nutritionist/appointments")
    html = render(view)

    # The legend's icons are hidden; the printed word is the only name.
    assert html =~ ~r/<span class="inline-flex flex-shrink-0" aria-hidden="true">/

    refute html =~
             ~r/<span class="sr-only">Accepted<\/span>\s*<\/span>\s*<span class="text-parchment-dim">Accepted/
  end

  test "small controls carry the phone touch-target class", %{conn: conn} do
    # Each day is a whole-chip toggle at least 44 px tall.
    {:ok, _view, html} = live(conn, "/nutritionist/availability")
    assert html =~ "flex min-h-11 items-center gap-2 w-36"

    {:ok, _view, html} = live(conn, "/nutritionist/appointments")
    assert html =~ ~r/tap-target px-2\.5/
  end
end
