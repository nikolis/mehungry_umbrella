defmodule Mehungry.Social.ShareDialogTest do
  # Flips global app config (platform switches, HTTP stubs), so not async.
  use Mehungry.DataCase, async: false

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.Accounts
  alias Mehungry.Food
  alias Mehungry.Social
  alias Mehungry.Social.FacebookHttpStub
  alias Mehungry.Social.Instagram.Token
  alias Mehungry.Social.RecipePosts
  alias Mehungry.Social.ShareDialog

  setup do
    previous = Application.get_env(:mehungry, :social_platforms)

    on_exit(fn ->
      Application.put_env(:mehungry, :social_platforms, previous)
      Application.delete_env(:mehungry, :facebook_http_stub)
      Application.delete_env(:mehungry, :pinterest_http_stub)
    end)

    Application.put_env(:mehungry, :social_platforms,
      facebook: true,
      instagram: true,
      pinterest: true
    )

    user = user_fixture()
    recipe = user |> recipe_fixture() |> then(&Food.get_recipe!(&1.id))
    %{user: user, recipe: recipe}
  end

  defp page(name, attrs \\ %{}) do
    id = "page-#{System.unique_integer([:positive])}"
    Map.merge(%{"id" => id, "name" => name, "access_token" => "token-" <> id}, attrs)
  end

  defp with_pages(user, pages) do
    {:ok, user} =
      Accounts.update_user_tokens(user, %{"facebook_token" => Map.new(pages, &{&1["name"], &1})})

    user
  end

  defp with_pinterest(user) do
    {:ok, user} =
      Accounts.update_user_tokens(user, %{
        "pinterest_token" => %{"access_token" => "tok", "refresh_token" => "r"}
      })

    user
  end

  defp stub_facebook(stubs), do: Application.put_env(:mehungry, :facebook_http_stub, stubs)

  defp response(status, body),
    do: {:ok, %HTTPoison.Response{status_code: status, body: Jason.encode!(body)}}

  defp expired_response,
    do: {:ok, %HTTPoison.Response{status_code: 400, body: FacebookHttpStub.invalid_token_body()}}

  describe "targets/2" do
    test "nobody signed in has nothing connected" do
      assert %{connection: :not_connected, targets: [], selected: []} =
               ShareDialog.targets(nil, "facebook")
    end

    test "Facebook: no stored Pages is not connected", %{user: user} do
      assert %{connection: :not_connected, mode: :multi, targets: []} =
               ShareDialog.targets(user, "facebook")
    end

    test "Facebook: the only Page is preselected", %{user: user} do
      only =
        page("M3hungry", %{
          "category" => "Food Hall",
          "instagram_business_account" => %{"id" => "1", "username" => "m3hungryapp"}
        })

      user = with_pages(user, [only])

      assert %{connection: :ok, mode: :multi, targets: [target], selected: selected} =
               ShareDialog.targets(user, "facebook")

      assert target == %{
               id: only["id"],
               name: "M3hungry",
               meta: "Food Hall · @m3hungryapp",
               thumb: nil
             }

      assert selected == [only["id"]]
    end

    test "Facebook: several Pages are sorted by name and none is preselected", %{user: user} do
      user = with_pages(user, [page("Zucchini Club"), page("apple pie")])

      assert %{connection: :ok, targets: targets, selected: []} =
               ShareDialog.targets(user, "facebook")

      assert Enum.map(targets, & &1.name) == ["apple pie", "Zucchini Club"]
      assert Enum.map(targets, & &1.meta) == ["Facebook Page", "Facebook Page"]
    end

    test "Facebook: expired when no Page token is accepted any more", %{user: user} do
      user = with_pages(user, [page("One"), page("Two")])
      stub_facebook(get: fn _url, _headers, _opts -> expired_response() end)

      assert %{connection: :expired, targets: [], selected: []} =
               ShareDialog.targets(user, "facebook")
    end

    test "Facebook: a Page whose token is dead is left out", %{user: user} do
      good = page("Good")
      dead = page("Dead")
      user = with_pages(user, [good, dead])

      stub_facebook(
        get: fn url, _headers, _opts ->
          if String.ends_with?(url, dead["id"]),
            do: expired_response(),
            else: response(200, %{"id" => good["id"]})
        end
      )

      assert %{connection: :ok, targets: [%{name: "Good"}], selected: selected} =
               ShareDialog.targets(user, "facebook")

      assert selected == [good["id"]]
    end

    test "Facebook: a check that fails for another reason does not lock anyone out", %{
      user: user
    } do
      user = with_pages(user, [page("One")])

      for failure <- [
            {:error, %HTTPoison.Error{reason: :timeout}},
            response(500, %{"error" => %{"message" => "down", "code" => 1}})
          ] do
        stub_facebook(get: fn _url, _headers, _opts -> failure end)

        assert %{connection: :ok, targets: [%{name: "One"}]} =
                 ShareDialog.targets(user, "facebook")
      end
    end

    test "Instagram: the accounts linked to the person's Pages, the one in use selected", %{
      user: user
    } do
      first =
        page("Alpha", %{"instagram_business_account" => %{"id" => "1", "username" => "alpha"}})

      second =
        page("Beta", %{"instagram_business_account" => %{"id" => "2", "username" => "beta"}})

      user = with_pages(user, [first, second])

      token =
        %{"access_token" => "page-token", "token_type" => "bearer"}
        |> Token.build("2")
        |> Map.merge(%{
          "via" => "facebook",
          "username" => "beta",
          "facebook_page_id" => second["id"]
        })

      {:ok, user} = Accounts.update_user_tokens(user, %{"instagram_token" => token})

      assert %{connection: :ok, mode: :single, targets: targets, selected: selected} =
               ShareDialog.targets(user, "instagram")

      assert Enum.map(targets, &{&1.name, &1.meta}) == [{"@alpha", "Alpha"}, {"@beta", "Beta"}]
      assert selected == [second["id"]]
    end

    test "Instagram: not connected without a token", %{user: user} do
      assert %{connection: :not_connected, targets: []} = ShareDialog.targets(user, "instagram")
    end

    test "Pinterest: boards with their pin count, privacy and cover", %{user: user} do
      user = with_pinterest(user)

      Application.put_env(:mehungry, :pinterest_http_stub,
        get: fn _url, _headers ->
          response(200, %{
            "items" => [
              %{
                "id" => "b1",
                "name" => "Weeknight dinners",
                "pin_count" => 24,
                "privacy" => "PUBLIC",
                "media" => %{"image_cover_url" => "https://img/cover.jpg"}
              },
              %{"id" => "b2", "name" => "Family", "pin_count" => 1, "privacy" => "SECRET"}
            ]
          })
        end
      )

      assert %{connection: :ok, mode: :single, targets: targets, selected: []} =
               ShareDialog.targets(user, "pinterest")

      assert targets == [
               %{
                 id: "b1",
                 name: "Weeknight dinners",
                 meta: "24 pins · Public",
                 thumb: "https://img/cover.jpg"
               },
               %{id: "b2", name: "Family", meta: "1 pin · Secret", thumb: nil}
             ]
    end

    test "Pinterest: a failed board list is an expired connection, not an empty list", %{
      user: user
    } do
      user = with_pinterest(user)

      Application.put_env(:mehungry, :pinterest_http_stub,
        get: fn _url, _headers -> response(401, %{"message" => "Authentication failed."}) end,
        post: fn _url, _body, _headers -> response(400, %{"error" => "invalid_grant"}) end
      )

      assert %{connection: :expired, targets: []} = ShareDialog.targets(user, "pinterest")
    end

    test "Pinterest: not connected without a token", %{user: user} do
      assert %{connection: :not_connected, targets: []} = ShareDialog.targets(user, "pinterest")
    end
  end

  describe "preview/3" do
    test "unedited: the generated post and the recipe's image", %{recipe: recipe} do
      generated = Social.preview_recipe(recipe, "instagram")

      assert %{
               preview: ^generated,
               edited?: false,
               credit_note: nil,
               image: :cover,
               image_url: image_url,
               generated_text: text,
               images: %{cover: cover, graphic: nil}
             } = ShareDialog.preview(recipe, "instagram")

      assert image_url == recipe.image_url
      assert cover == recipe.image_url
      assert text == generated.text
    end

    test "the generated text passed back unchanged is not an edit", %{recipe: recipe} do
      generated = Social.preview_recipe(recipe, "facebook")

      assert %{edited?: false, preview: ^generated} =
               ShareDialog.preview(recipe, "facebook", text: generated.text)
    end

    test "an edit that drops an imported recipe's credit says it will be put back", %{
      recipe: recipe
    } do
      # The fixture recipe has a source ("another author").
      assert %{preview: shown, edited?: true, credit_note: note} =
               ShareDialog.preview(recipe, "facebook", text: "In my own words.")

      assert note =~ "another author"
      assert String.starts_with?(shown.text, "In my own words.")
      assert String.ends_with?(shown.text, note)
      assert shown.length == String.length(shown.text)
    end

    test "a person's own recipe has no credit to put back", %{user: user} do
      recipe = user |> recipe_fixture(%{author: nil}) |> then(&Food.get_recipe!(&1.id))

      assert %{preview: %{text: "In my own words."}, edited?: true, credit_note: nil} =
               ShareDialog.preview(recipe, "pinterest", text: "  In my own words.  ")
    end
  end

  describe "post/4" do
    test "posts to every chosen Page at the same time and records each", %{
      user: user,
      recipe: recipe
    } do
      first = page("Alpha")
      second = page("Beta")
      user = with_pages(user, [first, second, page("Not chosen")])
      test_pid = self()

      stub_facebook(
        post: fn url, _body, _headers, opts ->
          send(test_pid, {:posting, url, self()})
          # Each post waits until both have started: they can only both get
          # here if the Pages are posted to concurrently.
          receive do
            :go -> :ok
          after
            2_000 -> :ok
          end

          send(test_pid, {:posted, url, opts[:params]})
          response(200, %{"id" => "1", "post_id" => "post-#{System.unique_integer([:positive])}"})
        end
      )

      task =
        Task.async(fn ->
          ShareDialog.post(user, recipe, "facebook", target_ids: [second["id"], first["id"]])
        end)

      assert_receive {:posting, _url, worker_1}, 1_000
      assert_receive {:posting, _url, worker_2}, 1_000
      send(worker_1, :go)
      send(worker_2, :go)

      assert {:ok,
              [
                %{name: "Alpha", ok: true, message: nil},
                %{name: "Beta", ok: true, message: nil}
              ]} = Task.await(task)

      assert_received {:posted, _url, params}
      # Nothing was edited, so the generated caption went out.
      assert params.caption == Social.preview_recipe(recipe, "facebook").text
      assert params.url == recipe.image_url

      assert user.id |> RecipePosts.list_for_user() |> Enum.map(& &1.target_name) |> Enum.sort() ==
               ["Alpha", "Beta"]
    end

    test "one Page failing does not hide the other's success", %{user: user, recipe: recipe} do
      good = page("Good")
      bad = page("Bad")
      user = with_pages(user, [good, bad])

      stub_facebook(
        post: fn url, _body, _headers, _opts ->
          if String.contains?(url, bad["id"]),
            do:
              response(400, %{
                "error" => %{"message" => "(#200) Not an administrator.", "code" => 200}
              }),
            else: response(200, %{"post_id" => "p-#{System.unique_integer([:positive])}"})
        end
      )

      assert {:ok,
              [
                %{name: "Bad", ok: false, message: "(#200) Not an administrator."},
                %{name: "Good", ok: true, message: nil}
              ]} = ShareDialog.post(user, recipe, "facebook", target_ids: [good["id"], bad["id"]])
    end

    test "a dead token reads as 'reconnect', not as the network's raw error", %{
      user: user,
      recipe: recipe
    } do
      only = page("Only")
      user = with_pages(user, [only])
      stub_facebook(post: fn _url, _body, _headers, _opts -> expired_response() end)

      assert {:ok, [%{name: "Only", ok: false, message: message}]} =
               ShareDialog.post(user, recipe, "facebook", target_ids: [only["id"]])

      assert message =~ "Reconnect"
      refute message =~ "OAuthException"
    end

    test "the author's text is what is sent", %{user: user, recipe: recipe} do
      only = page("Only")
      user = with_pages(user, [only])
      test_pid = self()

      stub_facebook(
        post: fn _url, _body, _headers, opts ->
          send(test_pid, {:caption, opts[:params].caption})
          response(200, %{"post_id" => "p-#{System.unique_integer([:positive])}"})
        end
      )

      assert {:ok, [%{ok: true}]} =
               ShareDialog.post(user, recipe, "facebook",
                 target_ids: [only["id"]],
                 text: "In my own words."
               )

      assert_received {:caption, caption}

      assert caption ==
               ShareDialog.preview(recipe, "facebook", text: "In my own words.").preview.text
    end

    test "refuses before sending anything", %{user: user, recipe: recipe} do
      only = page("Only")
      user = with_pages(user, [only])
      test_pid = self()
      stub_facebook(post: fn _url, _body, _headers, _opts -> send(test_pid, :sent) end)

      # Nothing chosen, or a Page that is not the person's.
      assert ShareDialog.post(user, recipe, "facebook") == {:error, :no_target}

      assert ShareDialog.post(user, recipe, "facebook", target_ids: ["someone-elses"]) ==
               {:error, :no_target}

      assert ShareDialog.post(with_pinterest(user), recipe, "pinterest") == {:error, :no_target}

      # A blank text.
      assert ShareDialog.post(user, recipe, "facebook", target_ids: [only["id"]], text: "   ") ==
               {:error, :no_text}

      # No photo.
      assert ShareDialog.post(user, %{recipe | image_url: nil}, "facebook",
               target_ids: [only["id"]]
             ) ==
               {:error, :no_image}

      # Someone else's recipe, a private one, a network that is off.
      other = with_pages(user_fixture(), [only])

      assert ShareDialog.post(other, recipe, "facebook", target_ids: [only["id"]]) ==
               {:error, :not_owner}

      assert ShareDialog.post(user, %{recipe | private: true}, "facebook",
               target_ids: [only["id"]]
             ) ==
               {:error, :private_recipe}

      Application.put_env(:mehungry, :social_platforms, facebook: false)

      assert ShareDialog.post(user, recipe, "facebook", target_ids: [only["id"]]) ==
               {:error, :platform_disabled}

      refute_received :sent
    end

    test "Pinterest: pins to the chosen board and keeps its name", %{user: user, recipe: recipe} do
      user = with_pinterest(user)
      test_pid = self()

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, body, _headers ->
          send(test_pid, {:pin, Jason.decode!(body)})
          response(201, %{"id" => "pin-#{System.unique_integer([:positive])}"})
        end
      )

      assert {:ok, [%{name: "Pinterest", ok: true}]} =
               ShareDialog.post(user, recipe, "pinterest",
                 target_ids: ["board_7"],
                 target_name: "Weeknight dinners"
               )

      assert_received {:pin, %{"board_id" => "board_7"}}

      assert [%{target_id: "board_7", target_name: "Weeknight dinners"}] =
               RecipePosts.list_for_user(user.id)
    end
  end

  describe "create_board/2" do
    test "returns the new board as a destination", %{user: user} do
      user = with_pinterest(user)

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, _body, _headers ->
          response(201, %{"id" => "b9", "name" => "Soups", "privacy" => "SECRET"})
        end
      )

      assert ShareDialog.create_board(user, %{"name" => "Soups", "privacy" => "SECRET"}) ==
               {:ok, %{id: "b9", name: "Soups", meta: "Secret", thumb: nil}}
    end
  end
end
