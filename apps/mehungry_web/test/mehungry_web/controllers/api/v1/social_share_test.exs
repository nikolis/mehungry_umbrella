defmodule MehungryWeb.Api.V1.SocialShareTest do
  # Flips global app config (platform switches, HTTP stubs), so not async.
  use MehungryWeb.ConnCase, async: false

  alias Mehungry.Accounts
  alias Mehungry.AccountsFixtures
  alias Mehungry.Food
  alias Mehungry.FoodFixtures
  alias Mehungry.Social
  alias Mehungry.Social.FacebookHttpStub

  setup :register_and_log_in_api_user

  setup %{user: user} do
    previous = Application.get_env(:mehungry, :social_platforms)

    on_exit(fn ->
      Application.put_env(:mehungry, :social_platforms, previous)
      Application.delete_env(:mehungry, :facebook_http_stub)
    end)

    Application.put_env(:mehungry, :social_platforms,
      facebook: true,
      instagram: true,
      pinterest: true
    )

    %{recipe: FoodFixtures.recipe_fixture(user)}
  end

  defp connect_page(user, name) do
    id = "page-#{System.unique_integer([:positive])}"

    page = %{
      "id" => id,
      "name" => name,
      "access_token" => "secret-" <> id,
      "category" => "Food Hall"
    }

    {:ok, _user} = Accounts.update_user_tokens(user, %{"facebook_token" => %{name => page}})
    page
  end

  describe "TikTok, which takes the video only" do
    test "is not a network the app's share endpoints know", %{conn: conn, recipe: recipe} do
      Application.put_env(:mehungry, :social_platforms, facebook: true, tiktok: true)

      assert conn |> get(~p"/api/v1/recipes/#{recipe.id}/share/tiktok") |> json_response(404)

      assert conn
             |> post(~p"/api/v1/recipes/#{recipe.id}/share/tiktok", %{})
             |> json_response(404)

      assert %{"data" => %{"platforms" => platforms}} =
               conn |> get(~p"/api/v1/me/social/posts") |> json_response(200)

      refute "tiktok" in Enum.map(platforms, & &1["platform"])
    end

    test "is listed among the connected accounts and can be disconnected", %{
      conn: conn,
      user: user
    } do
      on_exit(fn -> Application.delete_env(:mehungry, :tiktok_http_stub) end)

      assert %{"data" => accounts} =
               conn |> get(~p"/api/v1/me/connected_accounts") |> json_response(200)

      assert %{"provider" => "tiktok", "connected" => false} in accounts

      {:ok, _user} =
        Accounts.update_user_tokens(user, %{
          "tiktok_token" => %{"access_token" => "tt", "refresh_token" => "r"}
        })

      assert %{"data" => accounts} =
               conn |> get(~p"/api/v1/me/connected_accounts") |> json_response(200)

      assert %{"provider" => "tiktok", "connected" => true} in accounts

      assert conn |> delete(~p"/api/v1/me/connected_accounts/tiktok") |> response(204)
      assert Accounts.get_user!(user.id).tiktok_token == %{}
    end
  end

  describe "GET /recipes/:id/share/:platform" do
    test "opens the dialog: destinations, images and the post as it will be sent", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      page = connect_page(user, "M3hungry")
      generated = Social.preview_recipe(Food.get_recipe!(recipe.id), "facebook")

      assert %{"data" => data} =
               conn |> get(~p"/api/v1/recipes/#{recipe.id}/share/facebook") |> json_response(200)

      assert %{
               "platform" => "facebook",
               "connection" => "ok",
               "mode" => "multi",
               "targets" => [target],
               "selected" => selected,
               "images" => images,
               "preview" => preview
             } = data

      assert target == %{
               "id" => page["id"],
               "name" => "M3hungry",
               "meta" => "Food Hall",
               "thumb" => nil
             }

      assert selected == [page["id"]]
      assert data["connect_url"] =~ "/profile?tab=connected_accounts"

      assert images == %{
               "cover" => recipe.image_url,
               "graphic" => nil,
               "graphic_current" => false,
               "default" => "cover"
             }

      assert preview == %{
               "image" => "cover",
               "image_url" => recipe.image_url,
               "title" => nil,
               "text" => generated.text,
               "generated_text" => generated.text,
               "link" => nil,
               "length" => generated.length,
               "limit" => nil,
               "edited" => false,
               "credit_note" => nil
             }
    end

    test "a Page's access token never reaches the client", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      page = connect_page(user, "M3hungry")

      body = conn |> get(~p"/api/v1/recipes/#{recipe.id}/share/facebook") |> response(200)

      refute body =~ page["access_token"]
      refute body =~ "access_token"
    end

    test "says when nothing is connected, and when the connection has expired", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      assert %{"data" => %{"connection" => "not_connected", "targets" => [], "selected" => []}} =
               conn |> get(~p"/api/v1/recipes/#{recipe.id}/share/facebook") |> json_response(200)

      connect_page(user, "M3hungry")

      Application.put_env(:mehungry, :facebook_http_stub,
        get: fn _url, _headers, _opts ->
          {:ok,
           %HTTPoison.Response{status_code: 400, body: FacebookHttpStub.invalid_token_body()}}
        end
      )

      assert %{"data" => %{"connection" => "expired", "targets" => []}} =
               conn |> get(~p"/api/v1/recipes/#{recipe.id}/share/facebook") |> json_response(200)
    end

    test "Pinterest: single choice, a title, a link and a limit", %{conn: conn, recipe: recipe} do
      assert %{"data" => %{"mode" => "single", "preview" => preview}} =
               conn |> get(~p"/api/v1/recipes/#{recipe.id}/share/pinterest") |> json_response(200)

      # The title also carries the recipe's strongest earned attribute and time.
      assert String.starts_with?(preview["title"], recipe.title)
      assert preview["link"] =~ "/en/browse/#{recipe.id}?utm_source=pinterest"
      assert preview["limit"] == 800
    end

    test "refuses what posting would refuse", %{conn: conn, user: user, recipe: recipe} do
      theirs = FoodFixtures.recipe_fixture(AccountsFixtures.user_fixture())

      assert conn |> get(~p"/api/v1/recipes/#{theirs.id}/share/facebook") |> json_response(403)

      private = FoodFixtures.recipe_fixture(user, %{private: true})

      assert %{"errors" => %{"detail" => "private_recipe"}} =
               conn |> get(~p"/api/v1/recipes/#{private.id}/share/facebook") |> json_response(422)

      # Someone else's private recipe does not exist as far as the caller knows.
      hidden = FoodFixtures.recipe_fixture(AccountsFixtures.user_fixture(), %{private: true})
      assert conn |> get(~p"/api/v1/recipes/#{hidden.id}/share/facebook") |> json_response(404)

      assert conn |> get(~p"/api/v1/recipes/#{recipe.id}/share/myspace") |> json_response(404)
      assert conn |> get(~p"/api/v1/recipes/0/share/facebook") |> json_response(404)

      Application.put_env(:mehungry, :social_platforms, facebook: false)

      assert %{"errors" => %{"detail" => "platform_disabled"}} =
               conn |> get(~p"/api/v1/recipes/#{recipe.id}/share/facebook") |> json_response(422)
    end

    test "needs a signed-in caller", %{recipe: recipe} do
      assert build_conn()
             |> put_req_header("accept", "application/json")
             |> get(~p"/api/v1/recipes/#{recipe.id}/share/facebook")
             |> json_response(401)
    end
  end

  describe "POST /recipes/:id/share/:platform/preview" do
    test "applies the author's text the way posting will", %{conn: conn, recipe: recipe} do
      # The fixture recipe has a source ("another author"): its credit is put
      # back, counted, and announced.
      assert %{"data" => preview} =
               conn
               |> post(~p"/api/v1/recipes/#{recipe.id}/share/instagram/preview", %{
                 "text" => "In my own words."
               })
               |> json_response(200)

      sent =
        Social.PostPreview.final_text(
          Food.get_recipe!(recipe.id),
          "instagram",
          "In my own words."
        )

      assert preview["text"] == sent
      assert preview["length"] == String.length(sent)
      assert preview["limit"] == 2200
      assert preview["edited"] == true
      assert preview["credit_note"] =~ "another author"
      assert preview["generated_text"] != sent
    end

    test "without a text, or with the generated one, nothing is edited", %{
      conn: conn,
      recipe: recipe
    } do
      path = ~p"/api/v1/recipes/#{recipe.id}/share/facebook/preview"

      assert %{"data" => %{"edited" => false, "text" => generated, "generated_text" => generated}} =
               conn |> post(path, %{"image" => "cover"}) |> json_response(200)

      assert %{"data" => %{"edited" => false, "text" => ^generated, "credit_note" => nil}} =
               conn |> post(path, %{"text" => generated}) |> json_response(200)
    end

    test "is refused for someone else's recipe", %{conn: conn} do
      theirs = FoodFixtures.recipe_fixture(AccountsFixtures.user_fixture())

      assert conn
             |> post(~p"/api/v1/recipes/#{theirs.id}/share/facebook/preview", %{"text" => "x"})
             |> json_response(403)
    end
  end

  describe "POST /recipes/:id/share/:platform" do
    defp connect_pages(user, names) do
      pages =
        for name <- names, into: %{} do
          id = "page-#{System.unique_integer([:positive])}"
          {name, %{"id" => id, "name" => name, "access_token" => "secret-" <> id}}
        end

      {:ok, _user} = Accounts.update_user_tokens(user, %{"facebook_token" => pages})
      pages
    end

    defp ok(body), do: {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(body)}}

    test "posts to the chosen Pages and reports each one", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      pages = connect_pages(user, ["Good", "Bad"])
      test_pid = self()

      Application.put_env(:mehungry, :facebook_http_stub,
        post: fn url, _body, _headers, opts ->
          if String.contains?(url, pages["Bad"]["id"]) do
            {:ok,
             %HTTPoison.Response{
               status_code: 400,
               body:
                 Jason.encode!(%{"error" => %{"message" => "(#200) Not allowed.", "code" => 200}})
             }}
          else
            send(test_pid, {:caption, opts[:params].caption})
            ok(%{"post_id" => "p-#{System.unique_integer([:positive])}"})
          end
        end
      )

      assert %{"data" => data} =
               conn
               |> post(~p"/api/v1/recipes/#{recipe.id}/share/facebook", %{
                 "target_ids" => [pages["Good"]["id"], pages["Bad"]["id"]],
                 "text" => "In my own words."
               })
               |> json_response(200)

      assert data == %{
               "platform" => "facebook",
               "posted" => 1,
               "failed" => 1,
               "results" => [
                 %{"name" => "Bad", "ok" => false, "message" => "(#200) Not allowed."},
                 %{"name" => "Good", "ok" => true, "message" => nil}
               ]
             }

      # What was sent is what the preview endpoint showed.
      assert %{"data" => %{"text" => previewed}} =
               conn
               |> post(~p"/api/v1/recipes/#{recipe.id}/share/facebook/preview", %{
                 "text" => "In my own words."
               })
               |> json_response(200)

      assert_received {:caption, ^previewed}

      assert [%{platform: "facebook", target_name: "Good"}] =
               Social.RecipePosts.list_for_user(user.id)
    end

    test "Pinterest: pins to the chosen board", %{conn: conn, user: user, recipe: recipe} do
      {:ok, _user} =
        Accounts.update_user_tokens(user, %{
          "pinterest_token" => %{"access_token" => "tok", "refresh_token" => "r"}
        })

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, _body, _headers ->
          {:ok, %HTTPoison.Response{status_code: 201, body: Jason.encode!(%{"id" => "pin_1"})}}
        end
      )

      on_exit(fn -> Application.delete_env(:mehungry, :pinterest_http_stub) end)

      assert %{"data" => %{"posted" => 1, "failed" => 0, "results" => [%{"ok" => true}]}} =
               conn
               |> post(~p"/api/v1/recipes/#{recipe.id}/share/pinterest", %{
                 "target_ids" => ["board_7"],
                 "target_name" => "Weeknight dinners"
               })
               |> json_response(200)

      assert [%{target_id: "board_7", target_name: "Weeknight dinners"}] =
               Social.RecipePosts.list_for_user(user.id)
    end

    test "refuses before sending anything", %{conn: conn, user: user, recipe: recipe} do
      pages = connect_pages(user, ["Only"])
      id = pages["Only"]["id"]
      test_pid = self()

      Application.put_env(:mehungry, :facebook_http_stub,
        post: fn _url, _body, _headers, _opts -> send(test_pid, :sent) end
      )

      path = ~p"/api/v1/recipes/#{recipe.id}/share/facebook"

      for {params, detail} <- [
            {%{}, "no_target"},
            {%{"target_ids" => ["someone-elses"]}, "no_target"},
            {%{"target_ids" => [id], "text" => "   "}, "no_text"}
          ] do
        assert %{"errors" => %{"detail" => ^detail}} =
                 conn |> post(path, params) |> json_response(422)
      end

      theirs = FoodFixtures.recipe_fixture(AccountsFixtures.user_fixture())

      assert conn
             |> post(~p"/api/v1/recipes/#{theirs.id}/share/facebook", %{"target_ids" => [id]})
             |> json_response(403)

      private = FoodFixtures.recipe_fixture(user, %{private: true})

      assert %{"errors" => %{"detail" => "private_recipe"}} =
               conn
               |> post(~p"/api/v1/recipes/#{private.id}/share/facebook", %{"target_ids" => [id]})
               |> json_response(422)

      refute_received :sent
    end

    test "is limited to 10 posts a minute per person", %{conn: conn, user: user, recipe: recipe} do
      pages = connect_pages(user, ["Only"])
      path = ~p"/api/v1/recipes/#{recipe.id}/share/facebook"
      params = %{"target_ids" => [pages["Only"]["id"]]}

      for _ <- 1..10, do: assert(conn |> post(path, params) |> json_response(200))

      assert conn |> post(path, params) |> json_response(429)
    end
  end

  describe "POST /me/social/pinterest/boards" do
    setup do
      on_exit(fn -> Application.delete_env(:mehungry, :pinterest_http_stub) end)
    end

    defp connect_pinterest(user) do
      {:ok, _user} =
        Accounts.update_user_tokens(user, %{
          "pinterest_token" => %{"access_token" => "tok", "refresh_token" => "r"}
        })
    end

    test "creates the board and returns it as a destination", %{conn: conn, user: user} do
      connect_pinterest(user)
      test_pid = self()

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, body, _headers ->
          send(test_pid, {:board, Jason.decode!(body)})

          {:ok,
           %HTTPoison.Response{
             status_code: 201,
             body: Jason.encode!(%{"id" => "b9", "name" => "Soups", "privacy" => "SECRET"})
           }}
        end
      )

      assert %{"data" => target} =
               conn
               |> post(~p"/api/v1/me/social/pinterest/boards", %{
                 "name" => "Soups",
                 "description" => "Warm ones",
                 "privacy" => "SECRET"
               })
               |> json_response(201)

      assert target == %{"id" => "b9", "name" => "Soups", "meta" => "Secret", "thumb" => nil}

      assert_received {:board,
                       %{"name" => "Soups", "description" => "Warm ones", "privacy" => "SECRET"}}
    end

    test "needs a name and a connected account", %{conn: conn, user: user} do
      path = ~p"/api/v1/me/social/pinterest/boards"

      assert %{"errors" => %{"detail" => "not_connected"}} =
               conn |> post(path, %{"name" => "Soups"}) |> json_response(422)

      connect_pinterest(user)

      assert %{"errors" => %{"detail" => "name_required"}} =
               conn |> post(path, %{"name" => "  "}) |> json_response(422)
    end

    test "a refusal from Pinterest is a 502", %{conn: conn, user: user} do
      connect_pinterest(user)

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, _body, _headers ->
          {:ok, %HTTPoison.Response{status_code: 400, body: ~s({"message":"Invalid board name"})}}
        end
      )

      assert conn
             |> post(~p"/api/v1/me/social/pinterest/boards", %{"name" => "Soups"})
             |> json_response(502)
    end
  end

  describe "PUT /me/social/instagram/account" do
    test "switches the account in use", %{conn: conn, user: user, recipe: recipe} do
      pages =
        for {name, handle} <- [{"Alpha", "alpha"}, {"Beta", "beta"}], into: %{} do
          {name,
           %{
             "id" => "page-" <> handle,
             "name" => name,
             "access_token" => "secret-" <> handle,
             "instagram_business_account" => %{"id" => "ig-" <> handle, "username" => handle}
           }}
        end

      {:ok, user} = Accounts.update_user_tokens(user, %{"facebook_token" => pages})
      {:ok, _user} = Social.Instagram.connect_from_facebook_pages(user, "page-alpha")

      assert %{"data" => %{"selected" => ["page-beta"]}} =
               conn
               |> put(~p"/api/v1/me/social/instagram/account", %{"page_id" => "page-beta"})
               |> json_response(200)

      assert Accounts.get_user!(user.id).instagram_token["username"] == "beta"

      # The dialog opens on the new account.
      assert %{"data" => %{"selected" => ["page-beta"], "targets" => [_, _]}} =
               conn |> get(~p"/api/v1/recipes/#{recipe.id}/share/instagram") |> json_response(200)
    end

    test "refuses a Page with no linked account", %{conn: conn} do
      path = ~p"/api/v1/me/social/instagram/account"

      assert %{"errors" => %{"detail" => "no_linked_instagram_account"}} =
               conn |> put(path, %{"page_id" => "nope"}) |> json_response(422)

      assert %{"errors" => %{"detail" => "no_linked_instagram_account"}} =
               conn |> put(path, %{}) |> json_response(422)
    end
  end

  describe "GET /me/social/posts" do
    setup do
      previous = Application.get_env(:mehungry, :social_post_tracking)
      on_exit(fn -> Application.put_env(:mehungry, :social_post_tracking, previous) end)
      Application.put_env(:mehungry, :social_post_tracking, true)
    end

    defp record_post(user, recipe, attrs) do
      {:ok, post} =
        Social.RecipePosts.record(
          Map.merge(
            %{
              user_id: user.id,
              recipe_id: recipe.id,
              platform: "facebook",
              remote_id: "r-#{System.unique_integer([:positive])}",
              posted_at: ~U[2026-12-01 10:00:00Z]
            },
            attrs
          )
        )

      post
    end

    test "per recipe, the latest post on each network", %{conn: conn, user: user, recipe: recipe} do
      record_post(user, recipe, %{target_name: "Old Page", posted_at: ~U[2026-11-20 09:00:00Z]})

      latest =
        record_post(user, recipe, %{
          target_name: "M3hungry",
          permalink: "https://facebook.com/1",
          posted_at: ~U[2026-12-01 10:00:00Z]
        })

      {:ok, _post} = Social.RecipePosts.put_stats(latest, %{"likes" => 12, "reach" => 340})
      record_post(user, recipe, %{platform: "pinterest", target_name: "Soups"})

      # Someone else's posts are not the caller's business.
      other = AccountsFixtures.user_fixture()
      record_post(other, FoodFixtures.recipe_fixture(other), %{})

      connect_page(user, "M3hungry")

      Application.put_env(:mehungry, :social_platforms,
        facebook: true,
        instagram: false,
        pinterest: true
      )

      assert %{"data" => %{"enabled" => true, "recipes" => [entry]} = data} =
               conn |> get(~p"/api/v1/me/social/posts") |> json_response(200)

      # The networks on for the caller, and whether an account is stored.
      assert data["platforms"] == [
               %{"platform" => "facebook", "connected" => true},
               %{"platform" => "pinterest", "connected" => false}
             ]

      assert data["connect_url"] =~ "/profile?tab=connected_accounts"

      assert entry["recipe_id"] == recipe.id

      assert [
               %{
                 "platform" => "facebook",
                 "media_type" => "image",
                 "target_name" => "M3hungry",
                 "permalink" => "https://facebook.com/1",
                 "posted_at" => "2026-12-01T10:00:00Z",
                 "count" => 2,
                 "stats" => %{"likes" => 12, "reach" => 340}
               },
               %{
                 "platform" => "pinterest",
                 "target_name" => "Soups",
                 "count" => 1,
                 "stats" => %{}
               }
             ] = entry["posts"]
    end

    test "includes the caller's recipe partners' posts, as the shared Created list does", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      previous = Application.get_env(:mehungry, :recipe_partner_groups)

      on_exit(fn ->
        Application.put_env(:mehungry, :recipe_partner_groups, previous || [])
      end)

      partner = AccountsFixtures.user_fixture()
      Application.put_env(:mehungry, :recipe_partner_groups, [[user.email, partner.email]])

      theirs = FoodFixtures.recipe_fixture(partner)
      record_post(partner, theirs, %{target_name: "Their Page"})
      record_post(user, recipe, %{target_name: "M3hungry"})

      assert %{"data" => %{"recipes" => entries}} =
               conn |> get(~p"/api/v1/me/social/posts") |> json_response(200)

      assert entries |> Enum.map(& &1["recipe_id"]) |> Enum.sort() ==
               Enum.sort([recipe.id, theirs.id])
    end

    test "a recipe partner may open the author's recipe for posting; a stranger may not", %{
      conn: conn,
      user: user
    } do
      previous = Application.get_env(:mehungry, :recipe_partner_groups)

      on_exit(fn ->
        Application.put_env(:mehungry, :recipe_partner_groups, previous || [])
      end)

      partner = AccountsFixtures.user_fixture()
      stranger = AccountsFixtures.user_fixture()
      Application.put_env(:mehungry, :recipe_partner_groups, [[user.email, partner.email]])

      connect_page(user, "M3hungry")
      theirs = FoodFixtures.recipe_fixture(partner)
      not_theirs = FoodFixtures.recipe_fixture(stranger)

      assert %{"data" => %{"platform" => "facebook"}} =
               conn |> get(~p"/api/v1/recipes/#{theirs.id}/share/facebook") |> json_response(200)

      assert conn
             |> get(~p"/api/v1/recipes/#{not_theirs.id}/share/facebook")
             |> json_response(403)
    end

    test "is empty and says so while tracking is off for the caller", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      record_post(user, recipe, %{})
      Application.put_env(:mehungry, :social_post_tracking, :owner_only)

      assert %{"data" => %{"enabled" => false, "recipes" => [], "platforms" => [_, _, _]}} =
               conn |> get(~p"/api/v1/me/social/posts") |> json_response(200)

      # The list of the caller's recipes says which are private (not postable).
      private = FoodFixtures.recipe_fixture(user, %{private: true})

      assert %{"data" => cards} =
               conn |> get(~p"/api/v1/me/recipes?tab=created") |> json_response(200)

      assert Map.new(cards, &{&1["id"], &1["private"]}) == %{
               recipe.id => false,
               private.id => true
             }
    end
  end

  describe "GET /recipes/:id share_platforms" do
    test "lists the networks for the caller's own public recipe only", %{
      conn: conn,
      user: user,
      recipe: recipe
    } do
      Application.put_env(:mehungry, :social_platforms,
        facebook: true,
        instagram: false,
        pinterest: true
      )

      assert %{"data" => %{"share_platforms" => ["facebook", "pinterest"]}} =
               conn |> get(~p"/api/v1/recipes/#{recipe.id}") |> json_response(200)

      private = FoodFixtures.recipe_fixture(user, %{private: true})

      assert %{"data" => %{"share_platforms" => []}} =
               conn |> get(~p"/api/v1/recipes/#{private.id}") |> json_response(200)

      theirs = FoodFixtures.recipe_fixture(AccountsFixtures.user_fixture())

      assert %{"data" => %{"share_platforms" => []}} =
               conn |> get(~p"/api/v1/recipes/#{theirs.id}") |> json_response(200)
    end
  end
end
