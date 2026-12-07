defmodule Mehungry.ObanWorkers.FacebookLinkCommentWorkerTest do
  # Flips the global Facebook HTTP stub, so not async.
  use Mehungry.DataCase, async: false
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Accounts
  alias Mehungry.Food
  alias Mehungry.ObanWorkers.FacebookLinkCommentWorker
  alias Mehungry.Social.FacebookHttpStub

  @page %{"id" => "p1", "name" => "Alpha", "access_token" => "tok-1"}

  setup do
    on_exit(fn -> Application.delete_env(:mehungry, :facebook_http_stub) end)

    {:ok, user} =
      Accounts.update_user_tokens(user_fixture(), %{"facebook_token" => %{"Alpha" => @page}})

    recipe = recipe_fixture(user, %{private: false})
    %{user: user, recipe: recipe}
  end

  defp json(status, body),
    do: {:ok, %HTTPoison.Response{status_code: status, body: Jason.encode!(body)}}

  # Reports each Graph call to the test: `{:scrape, params}` / `{:comment, url, params}`.
  defp stub(test_pid, opts \\ []) do
    scrape = Keyword.get(opts, :scrape, json(200, %{"id" => "u", "image" => [%{"url" => "i"}]}))
    comment = Keyword.get(opts, :comment, json(200, %{"id" => "c1"}))

    Application.put_env(:mehungry, :facebook_http_stub,
      post: fn url, _body, _headers, req ->
        if String.ends_with?(url, "/comments") do
          send(test_pid, {:comment, url, req[:params]})
          comment
        else
          send(test_pid, {:scrape, req[:params]})
          scrape
        end
      end
    )
  end

  defp args(user, recipe, overrides \\ %{}) do
    Map.merge(
      %{
        "user_id" => user.id,
        "page_id" => "p1",
        "post_id" => "p1_99",
        "recipe_id" => recipe.id,
        "language" => nil
      },
      overrides
    )
  end

  test "reads the URL first, then comments the link on the post as the Page", ctx do
    stub(self())

    assert :ok = perform_job(FacebookLinkCommentWorker, args(ctx.user, ctx.recipe))

    url =
      "https://www.m3hungry.com/en/browse/#{ctx.recipe.id}" <>
        "?utm_source=facebook&utm_medium=social&utm_campaign=recipe"

    assert_received {:scrape, %{id: ^url, scrape: true, access_token: "tok-1"}}
    assert_received {:comment, comment_url, %{message: message, access_token: "tok-1"}}
    assert String.ends_with?(comment_url, "/p1_99/comments")
    assert message == "Full recipe and nutrition 👉 " <> url
  end

  test "a Greek post links to the Greek page", ctx do
    stub(self())

    assert :ok =
             perform_job(
               FacebookLinkCommentWorker,
               args(ctx.user, ctx.recipe, %{"language" => "Greek"})
             )

    assert_received {:comment, _url, %{message: message}}
    assert message =~ "/el/browse/#{ctx.recipe.id}"
    assert message =~ "Όλη η συνταγή"
  end

  test "waits when Facebook's reading has no picture yet, then comments anyway", ctx do
    stub(self(), scrape: json(200, %{"id" => "u"}))

    assert {:snooze, 60} =
             perform_job(FacebookLinkCommentWorker, args(ctx.user, ctx.recipe), attempt: 1)

    refute_received {:comment, _, _}

    assert :ok = perform_job(FacebookLinkCommentWorker, args(ctx.user, ctx.recipe), attempt: 3)
    assert_received {:comment, _, _}
  end

  test "a failed reading does not stop the comment", ctx do
    stub(self(), scrape: json(500, %{"error" => %{"message" => "boom"}}))

    assert :ok = perform_job(FacebookLinkCommentWorker, args(ctx.user, ctx.recipe))
    assert_received {:comment, _, _}
  end

  test "a failed comment is retried; an expired token cancels", ctx do
    stub(self(), comment: json(500, %{"error" => %{"message" => "try later"}}))
    assert {:error, _} = perform_job(FacebookLinkCommentWorker, args(ctx.user, ctx.recipe))

    stub(self(),
      comment:
        {:ok, %HTTPoison.Response{status_code: 400, body: FacebookHttpStub.invalid_token_body()}}
    )

    assert {:cancel, :token_expired} =
             perform_job(FacebookLinkCommentWorker, args(ctx.user, ctx.recipe))
  end

  test "a private recipe gets no comment", ctx do
    stub(self())
    {:ok, _} = Food.update_recipe(ctx.recipe, %{private: true})

    assert {:cancel, :private_recipe} =
             perform_job(FacebookLinkCommentWorker, args(ctx.user, ctx.recipe))

    refute_received {:scrape, _}
    refute_received {:comment, _, _}
  end

  test "a Page no longer connected cancels", ctx do
    stub(self())

    assert {:cancel, :page_not_connected} =
             perform_job(
               FacebookLinkCommentWorker,
               args(ctx.user, ctx.recipe, %{"page_id" => "gone"})
             )

    refute_received {:comment, _, _}
  end

  test "enqueue/5 queues one job per post, after a delay", ctx do
    FacebookLinkCommentWorker.enqueue(ctx.user.id, "p1", "p1_99", ctx.recipe.id,
      language: "Greek"
    )

    FacebookLinkCommentWorker.enqueue(ctx.user.id, "p1", "p1_99", ctx.recipe.id)

    assert [job] = all_enqueued(worker: FacebookLinkCommentWorker)
    assert job.args["language"] == "Greek"
    assert DateTime.compare(job.scheduled_at, DateTime.utc_now()) == :gt
  end
end
