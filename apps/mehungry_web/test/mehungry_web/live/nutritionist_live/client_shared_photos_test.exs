defmodule MehungryWeb.NutritionistLive.ClientSharedPhotosTest do
  @moduledoc """
  Outside review D-4: the progress photos a client chose to share, on the
  Overview of their nutritionist's client file — only shared photos, only for
  the current nutritionist with the client's consent, gone the moment the
  client stops sharing, logged in the file's access log, and never on the
  client's view.
  """
  # async: false — the tests pin the global `:storage_impl` seam.
  use MehungryWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ecto.Query, only: [from: 2]
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Progress, Repo, Subscriptions}
  alias Mehungry.Professionals.ClientAccessEvent

  defmodule SigningStorageStub do
    def signed_url(key, _expires_in, _opts), do: {:ok, "https://stub-signed/#{key}"}

    def signed_urls(keys, _expires_in, _opts),
      do: {:ok, Map.new(keys, &{&1, "https://stub-signed/#{&1}"})}

    def delete(_key, _opts), do: {:ok, :deleted}
  end

  setup %{conn: conn} do
    prev = Application.get_env(:mehungry, :storage_impl)
    Application.put_env(:mehungry, :storage_impl, SigningStorageStub)

    on_exit(fn ->
      if prev,
        do: Application.put_env(:mehungry, :storage_impl, prev),
        else: Application.delete_env(:mehungry, :storage_impl)
    end)

    pro = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)
    client = user_fixture()

    # Two photos from the client's own (self) period, before the link.
    {:ok, period} = Progress.ensure_active_period(client.id)
    shared = photo(client, period, ~D[2026-11-01], "progress_photos/shared.jpg", "Week 1")
    kept = photo(client, period, ~D[2026-11-08], "progress_photos/kept.jpg", "Private one")

    {:ok, inv} = Professionals.invite_client(pro.id, client.email)
    {:ok, _} = Professionals.accept_invitation(inv.id, client.id)

    {:ok, _} =
      Professionals.grant_clinical_consent(client.id, Professionals.clinical_consent_version())

    Repo.delete_all(ClientAccessEvent)

    %{conn: log_in_user(conn, pro), pro: pro, client: client, shared: shared, kept: kept}
  end

  defp photo(user, period, date, key, caption) do
    {:ok, entry} = Progress.upsert_entry_by_date(user.id, period.id, date, %{"weight_kg" => 80})

    {:ok, photo} =
      Progress.attach_photo(user.id, entry.id, %{"storage_key" => key, "caption" => caption})

    photo
  end

  defp viewed_count(ctx),
    do:
      Repo.aggregate(
        from(e in ClientAccessEvent,
          where:
            e.professional_id == ^ctx.pro.id and e.client_id == ^ctx.client.id and
              e.action == "viewed_shared_photos"
        ),
        :count
      )

  test "nothing shared: no panel, nothing logged", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}")
    refute has_element?(view, "#shared-photos")
    assert viewed_count(ctx) == 0
  end

  test "only the shared photo shows; opening it signs it; the view is logged once an hour",
       ctx do
    {:ok, _} = Progress.share_photo_with_nutritionist(ctx.client.id, ctx.shared.id)

    # The dead render signs nothing.
    dead = ctx.conn |> get(~p"/nutritionist/clients/#{ctx.client.id}") |> html_response(200)
    refute dead =~ "stub-signed"
    Repo.delete_all(ClientAccessEvent)

    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}")

    assert has_element?(view, "#shared-photos", "Progress photos the client shared with you")
    assert has_element?(view, "#shared-photo-#{ctx.shared.id}", "Week 1")

    assert has_element?(
             view,
             ~s(#shared-photos img[src="https://stub-signed/progress_photos/shared.jpg"])
           )

    refute has_element?(view, "#shared-photo-#{ctx.kept.id}")
    refute render(view) =~ "Private one"

    assert viewed_count(ctx) == 1

    view |> element("#shared-photo-#{ctx.shared.id} button") |> render_click()

    assert has_element?(
             view,
             "#shared-photo-modal img[src=\"https://stub-signed/progress_photos/shared.jpg\"]"
           )

    # Same hour: still one line.
    assert viewed_count(ctx) == 1

    view |> render_click("close_shared_photo", %{})
    refute has_element?(view, "#shared-photo-modal")
  end

  test "the Plan tab does not log the view", ctx do
    {:ok, _} = Progress.share_photo_with_nutritionist(ctx.client.id, ctx.shared.id)
    {:ok, _view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}?tab=planning")
    assert viewed_count(ctx) == 0
  end

  test "the client stops sharing while the file is open: the photo and the lightbox go", ctx do
    {:ok, _} = Progress.share_photo_with_nutritionist(ctx.client.id, ctx.shared.id)
    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}")
    view |> element("#shared-photo-#{ctx.shared.id} button") |> render_click()
    assert has_element?(view, "#shared-photo-modal")

    {:ok, _} = Progress.unshare_photo_with_nutritionist(ctx.client.id, ctx.shared.id)

    refute has_element?(view, "#shared-photo-modal")
    refute has_element?(view, "#shared-photos")
  end

  test "the client ends the link while the file is open: the photos go at once", ctx do
    {:ok, _} = Progress.share_photo_with_nutritionist(ctx.client.id, ctx.shared.id)
    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}")
    assert has_element?(view, "#shared-photos")

    {:ok, _} = Professionals.unassign_nutritionist(ctx.client.id)

    refute has_element?(view, "#shared-photos")
  end

  test "the client switches nutritionist while the file is open: the photos go at once", ctx do
    {:ok, _} = Progress.share_photo_with_nutritionist(ctx.client.id, ctx.shared.id)
    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}")
    assert has_element?(view, "#shared-photos")

    other = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(other.id)
    {:ok, inv} = Professionals.invite_client(other.id, ctx.client.email)
    {:ok, _} = Professionals.accept_invitation(inv.id, ctx.client.id)

    refute has_element?(view, "#shared-photos")
    assert Progress.shared_photos_for_professional(other.id, ctx.client.id) == []
  end

  test "opening a photo that is not shared, or someone else's, says so", ctx do
    {:ok, _} = Progress.share_photo_with_nutritionist(ctx.client.id, ctx.shared.id)
    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}")

    assert render_click(view, "open_shared_photo", %{"id" => ctx.kept.id}) =~
             "This photo is no longer shared."

    stranger = user_fixture()
    {:ok, period} = Progress.ensure_active_period(stranger.id)
    foreign = photo(stranger, period, ~D[2026-11-02], "progress_photos/foreign.jpg", nil)

    assert render_click(view, "open_shared_photo", %{"id" => foreign.id}) =~
             "This photo is no longer shared."

    assert render_click(view, "open_shared_photo", %{"id" => "nope"}) =~
             "This photo is no longer shared."

    refute has_element?(view, "#shared-photo-modal")
  end

  test "hidden without the client's consent", ctx do
    {:ok, _} = Progress.share_photo_with_nutritionist(ctx.client.id, ctx.shared.id)

    Repo.update_all(Mehungry.Professionals.ClinicalConsent,
      set: [withdrawn_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)]
    )

    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}")
    refute has_element?(view, "#shared-photos")
  end

  test "another nutritionist never sees them", ctx do
    {:ok, _} = Progress.share_photo_with_nutritionist(ctx.client.id, ctx.shared.id)

    other = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(other.id)
    conn = log_in_user(build_conn(), other)

    assert {:error, {_, %{to: "/nutritionist/clients"}}} =
             live(conn, ~p"/nutritionist/clients/#{ctx.client.id}")

    assert Progress.shared_photos_for_professional(other.id, ctx.client.id) == []
  end

  test "not on the client's view of the plan", ctx do
    {:ok, _} = Progress.share_photo_with_nutritionist(ctx.client.id, ctx.shared.id)

    {:ok, view, html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}/client-view")
    refute has_element?(view, "#shared-photos")
    refute html =~ "progress_photos/shared.jpg"
  end

  test "the access log names the view", ctx do
    {:ok, _} = Progress.share_photo_with_nutritionist(ctx.client.id, ctx.shared.id)
    {:ok, _view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}")

    {:ok, view, _html} = live(ctx.conn, ~p"/nutritionist/clients/#{ctx.client.id}?tab=timeline")
    html = view |> element("#access-log-show") |> render_click()

    assert html =~ "Viewed the progress photos the client shared"

    conn = Plug.Conn.put_session(ctx.conn, "locale", "el")
    {:ok, view, _html} = live(conn, ~p"/nutritionist/clients/#{ctx.client.id}?tab=timeline")
    html = view |> element("#access-log-show") |> render_click()
    assert html =~ "Είδε τις φωτογραφίες προόδου που κοινοποίησε ο πελάτης"
  end
end
