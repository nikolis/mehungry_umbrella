defmodule MehungryWeb.NutritionistLive.PastClientsTest do
  @moduledoc """
  Past clients (worklist P2-04) on the web: the nutritionist's read-only list and
  file, the client's download and deletion request.
  """
  use MehungryWeb.ConnCase

  import Phoenix.LiveViewTest
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{ClientAttachment, ClientLabValue, TutorClientAssignment}

  defmodule StorageStub do
    def signed_urls(keys, _expires_in, _opts),
      do: {:ok, Map.new(keys, &{&1, "https://stub-signed/#{&1}"})}
  end

  setup do
    nutritionist = user_fixture()

    {:ok, _} =
      Subscriptions.upsert_subscription(nutritionist.id, %{tier: "pro", status: "active"})

    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: nutritionist.id, client_id: client.id})

    {:ok, record} =
      Professionals.create_client_record(%{
        professional_id: nutritionist.id,
        user_id: client.id,
        full_name: "Eleni P"
      })

    {:ok, _} = Professionals.remove_client(nutritionist.id, client.id)

    %{nutritionist: nutritionist, client: client, record: record}
  end

  describe "nutritionist" do
    setup %{conn: conn, nutritionist: n}, do: %{conn: log_in_user(conn, n)}

    test "Past clients lists the file; it opens read-only and can be deleted", %{
      conn: conn,
      record: record
    } do
      {:ok, view, html} = live(conn, ~p"/nutritionist/clients")
      assert html =~ "Past clients"
      refute has_element?(view, "#past-client-#{record.id}")

      {:ok, view, _html} = live(conn, ~p"/nutritionist/clients?view=past")
      assert has_element?(view, "#past-client-#{record.id}", "Eleni P")

      assert has_element?(
               view,
               ~s(#past-client-#{record.id} a[href="/nutritionist/records/#{record.id}"])
             )

      {:ok, _rec, rec_html} = live(conn, ~p"/nutritionist/records/#{record.id}")
      assert rec_html =~ "Past client — read-only"
      refute rec_html =~ "Edit on client overview"

      view |> element("#past-client-#{record.id} button", "Delete file") |> render_click()
      assert has_element?(view, "#confirm-delete-file", "Delete Eleni P's file?")
      view |> element("#confirm-delete-file button", "Delete file") |> render_click()
      refute has_element?(view, "#past-client-#{record.id}")
    end

    test "the client file URL sends a past client to the read-only record", %{
      conn: conn,
      client: client,
      record: record
    } do
      assert {:error, {:live_redirect, %{to: to}}} =
               live(conn, ~p"/nutritionist/clients/#{client.id}")

      assert to == "/nutritionist/records/#{record.id}"
    end
  end

  describe "client" do
    setup %{conn: conn, client: c}, do: %{conn: log_in_user(conn, c)}

    test "downloads a copy and asks for deletion", %{conn: conn, record: record} do
      {:ok, view, _html} = live(conn, ~p"/my-nutritionist")
      assert has_element?(view, "#past-file-#{record.id}", "Download a copy")

      body = conn |> get(~p"/my-nutritionist/files/#{record.id}/download") |> response(200)
      assert %{"file" => %{"full_name" => "Eleni P"}} = Jason.decode!(body)

      view |> element("#past-file-#{record.id} button", "Request deletion") |> render_click()
      assert has_element?(view, "#past-file-#{record.id}", "Deletion requested on")
      refute has_element?(view, "#past-file-#{record.id} button", "Request deletion")
    end

    test "the copy has lab values with their name and is never cached", %{
      conn: conn,
      nutritionist: n,
      record: record
    } do
      Repo.insert!(%ClientLabValue{
        professional_client_id: record.id,
        professional_id: n.id,
        marker: "ferritin",
        value: 40.0,
        unit: "ng/mL",
        measured_on: ~D[2026-03-02]
      })

      conn = get(conn, ~p"/my-nutritionist/files/#{record.id}/download")
      assert get_resp_header(conn, "cache-control") |> Enum.join() =~ "no-store"

      body = Jason.decode!(response(conn, 200))

      assert [%{"marker" => "ferritin", "name" => "Ferritin", "value" => 40.0}] =
               body["lab_values"]

      assert body["documents"] == []
      refute Map.has_key?(body, "notice")
    end

    test "the copy has the documents as links, with a notice in the reader's language", %{
      conn: conn,
      nutritionist: n,
      client: c,
      record: record
    } do
      prev = Application.get_env(:mehungry, :storage_impl)
      Application.put_env(:mehungry, :storage_impl, StorageStub)

      on_exit(fn ->
        if prev,
          do: Application.put_env(:mehungry, :storage_impl, prev),
          else: Application.delete_env(:mehungry, :storage_impl)
      end)

      key = "client_files/#{n.id}/#{c.id}/1.pdf"

      Repo.insert!(%ClientAttachment{
        professional_client_id: record.id,
        professional_id: n.id,
        title: "Blood test",
        kind: "lab_result",
        storage_key: key,
        content_type: "application/pdf",
        byte_size: 1000
      })

      body =
        conn |> get(~p"/my-nutritionist/files/#{record.id}/download") |> response(200)

      body = Jason.decode!(body)
      assert [%{"title" => "Blood test", "download_url" => url} = doc] = body["documents"]
      assert url == "https://stub-signed/#{key}"
      refute Map.has_key?(doc, "storage_key")
      assert body["notice"] =~ "work for 7 days"

      el_body =
        conn
        |> Plug.Conn.put_session("locale", "el")
        |> get(~p"/my-nutritionist/files/#{record.id}/download")
        |> response(200)
        |> Jason.decode!()

      assert el_body["notice"] =~ "λειτουργούν για 7 ημέρες"
    end

    test "can't download someone else's file", %{conn: conn, record: record} do
      other = user_fixture()

      conn =
        build_conn()
        |> log_in_user(other)
        |> get(~p"/my-nutritionist/files/#{record.id}/download")

      assert redirected_to(conn) == "/my-nutritionist"
      _ = conn
    end
  end
end
