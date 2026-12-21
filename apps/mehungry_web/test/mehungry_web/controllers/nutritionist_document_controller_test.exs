defmodule MehungryWeb.NutritionistDocumentControllerTest do
  @moduledoc """
  Outside review D-1: "Open" on a document of a client file — a 10-minute
  signed link made on the click, for the file's nutritionist only, never
  cached, and written to the access log.
  """
  # async: false — the tests pin the global `:storage_impl` seam.
  use MehungryWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import Mehungry.AccountsFixtures

  alias Mehungry.{Professionals, Repo, Subscriptions}
  alias Mehungry.Professionals.{ClientAccessEvent, ClientAttachments, TutorClientAssignment}

  defmodule SigningSpy do
    def signed_url(key, expires_in, opts) do
      send(
        Application.get_env(:mehungry, :document_controller_spy_pid),
        {:storage_sign, key, expires_in, Keyword.get(opts, :bucket, :public)}
      )

      case Application.get_env(:mehungry, :document_controller_sign_result) do
        nil -> {:ok, "https://stub-signed/#{key}?token=t"}
        result -> result
      end
    end
  end

  setup %{conn: conn} do
    prev = Application.get_env(:mehungry, :storage_impl)
    Application.put_env(:mehungry, :storage_impl, SigningSpy)
    Application.put_env(:mehungry, :document_controller_spy_pid, self())

    on_exit(fn ->
      Application.delete_env(:mehungry, :document_controller_spy_pid)
      Application.delete_env(:mehungry, :document_controller_sign_result)

      if prev,
        do: Application.put_env(:mehungry, :storage_impl, prev),
        else: Application.delete_env(:mehungry, :storage_impl)
    end)

    pro = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(pro.id)
    client = user_fixture()
    Repo.insert!(%TutorClientAssignment{professional_id: pro.id, client_id: client.id})
    {:ok, record} = Professionals.ensure_client_record(pro.id, client)

    {:ok, attachment} =
      Professionals.create_client_attachment(pro.id, record, %{
        title: "Blood test",
        kind: "lab_result",
        storage_key: ClientAttachments.key_prefix(pro.id, client.id) <> "a.pdf",
        content_type: "application/pdf",
        byte_size: 100
      })

    Repo.delete_all(ClientAccessEvent)

    %{conn: conn, pro: pro, client: client, attachment: attachment}
  end

  defp opened(ctx),
    do:
      Repo.aggregate(
        from(e in ClientAccessEvent,
          where: e.professional_id == ^ctx.pro.id and e.action == "attachment_opened"
        ),
        :count
      )

  test "the owner is sent to a 10-minute private link, not cached, and it is logged", ctx do
    conn =
      ctx.conn
      |> log_in_user(ctx.pro)
      |> get(~p"/nutritionist/client-documents/#{ctx.attachment.id}")

    key = ctx.attachment.storage_key
    assert redirected_to(conn, 302) == "https://stub-signed/#{key}?token=t"
    assert get_resp_header(conn, "cache-control") == ["private, no-store"]
    assert_received {:storage_sign, ^key, 600, :private}
    assert opened(ctx) == 1
  end

  test "another nutritionist is turned away and nothing is signed", ctx do
    other = user_fixture()
    {:ok, _} = Subscriptions.grant_nutritionist(other.id)

    conn =
      ctx.conn
      |> log_in_user(other)
      |> get(~p"/nutritionist/client-documents/#{ctx.attachment.id}")

    assert redirected_to(conn) == "/nutritionist/clients"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Document not found."
    refute_received {:storage_sign, _, _, _}
    assert opened(ctx) == 0
  end

  test "a bad or unknown id is not found", ctx do
    conn = log_in_user(ctx.conn, ctx.pro)

    for id <- ["abc", "1x", "999999999"] do
      resp = get(conn, "/nutritionist/client-documents/#{id}")
      assert redirected_to(resp) == "/nutritionist/clients"
      assert Phoenix.Flash.get(resp.assigns.flash, :error) == "Document not found."
    end

    refute_received {:storage_sign, _, _, _}
  end

  test "a signing error asks to try again", ctx do
    Application.put_env(:mehungry, :document_controller_sign_result, {:error, :timeout})

    conn =
      ctx.conn
      |> log_in_user(ctx.pro)
      |> get(~p"/nutritionist/client-documents/#{ctx.attachment.id}")

    assert redirected_to(conn) == "/nutritionist/clients"

    assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
             "Could not open the document. Try again."

    assert opened(ctx) == 0
  end

  test "without the nutritionist subscription: to the upgrade page", ctx do
    {:ok, _} = Subscriptions.upsert_subscription(ctx.pro.id, %{tier: "free", status: "active"})

    conn =
      ctx.conn
      |> log_in_user(ctx.pro)
      |> get(~p"/nutritionist/client-documents/#{ctx.attachment.id}")

    assert redirected_to(conn) == "/upgrade?plan=pro"
    refute_received {:storage_sign, _, _, _}
  end
end
