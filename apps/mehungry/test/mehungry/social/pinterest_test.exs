defmodule Mehungry.Social.PinterestTest do
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.Accounts
  alias Mehungry.Social.Pinterest
  alias Mehungry.Social.Pinterest.Token

  defmodule EndpointStub do
    def url, do: "https://test.m3hungry.com"
  end

  setup do
    on_exit(fn ->
      Application.delete_env(:mehungry, :pinterest_http_stub)
      Application.delete_env(:mehungry, :endpoint_module)
    end)

    Application.put_env(:mehungry, :endpoint_module, EndpointStub)
    %{user: user_fixture()}
  end

  defp set_token(user, token) do
    {:ok, user} = Accounts.update_user_tokens(user, %{"pinterest_token" => token})
    user
  end

  defp reload_token(user), do: Accounts.get_user!(user.id).pinterest_token

  defp ok_json(status, map),
    do: {:ok, %HTTPoison.Response{status_code: status, body: Jason.encode!(map)}}

  describe "refresh_user_token/1" do
    test "persists the refreshed token and keeps the refresh token", %{user: user} do
      user = set_token(user, %{"access_token" => "old", "refresh_token" => "r", "scope" => "s"})

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, _body, _headers ->
          ok_json(200, %{"access_token" => "fresh", "expires_in" => 2_592_000})
        end
      )

      assert {:ok, _user} = Pinterest.refresh_user_token(user)

      token = reload_token(user)
      assert token["access_token"] == "fresh"
      assert token["refresh_token"] == "r"
      assert token["status"] == "active"
      assert token["expires_at"]
    end

    test "keeps a rotated refresh token when Pinterest returns one", %{user: user} do
      user = set_token(user, %{"access_token" => "old", "refresh_token" => "r"})

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, _body, _headers ->
          ok_json(200, %{"access_token" => "fresh", "refresh_token" => "r2", "expires_in" => 10})
        end
      )

      assert {:ok, _user} = Pinterest.refresh_user_token(user)
      assert reload_token(user)["refresh_token"] == "r2"
    end

    test "marks the token stale on a 4xx", %{user: user} do
      user = set_token(user, %{"access_token" => "old", "refresh_token" => "dead"})

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, _body, _headers -> ok_json(400, %{"error" => "invalid_grant"}) end
      )

      assert {:error, {:http_error, 400, _}} = Pinterest.refresh_user_token(user)
      assert Token.status(reload_token(user)) == :stale
    end

    test "errors without a refresh token", %{user: user} do
      user = set_token(user, %{"access_token" => "old"})
      assert {:error, :no_refresh_token} = Pinterest.refresh_user_token(user)
    end
  end

  describe "pin_analytics/2" do
    setup %{user: user} do
      previous = Application.get_env(:mehungry, :pinterest_api_base)
      Application.put_env(:mehungry, :pinterest_api_base, "https://api.pinterest.com/v5")

      on_exit(fn ->
        if previous,
          do: Application.put_env(:mehungry, :pinterest_api_base, previous),
          else: Application.delete_env(:mehungry, :pinterest_api_base)
      end)

      %{user: set_token(user, %{"access_token" => "tok"})}
    end

    test "merges the 90-day and lifetime numbers", %{user: user} do
      test_pid = self()

      Application.put_env(:mehungry, :pinterest_http_stub,
        get: fn url, _headers ->
          send(test_pid, {:get_called, url})

          ok_json(200, %{
            "all" => %{
              "summary_metrics" => %{"IMPRESSION" => 240, "SAVE" => 3},
              "lifetime_metrics" => %{"TOTAL_REACTIONS" => 12, "TOTAL_COMMENTS" => 2}
            }
          })
        end
      )

      assert {:ok, metrics} = Pinterest.pin_analytics(user, "p1")

      assert metrics == %{
               "IMPRESSION" => 240,
               "SAVE" => 3,
               "TOTAL_REACTIONS" => 12,
               "TOTAL_COMMENTS" => 2
             }

      assert_received {:get_called, url}
      assert url =~ "/pins/p1/analytics"
      assert URI.decode(url) =~ "TOTAL_REACTIONS,TOTAL_COMMENTS"
    end

    test "reads the 90-day numbers alone when the lifetime ones are rejected", %{user: user} do
      Application.put_env(:mehungry, :pinterest_http_stub,
        get: fn url, _headers ->
          if url =~ "TOTAL_REACTIONS" do
            {:ok, %HTTPoison.Response{status_code: 400, body: "bad metric"}}
          else
            ok_json(200, %{"all" => %{"summary_metrics" => %{"IMPRESSION" => 7}}})
          end
        end
      )

      assert {:ok, %{"IMPRESSION" => 7}} = Pinterest.pin_analytics(user, "p1")
    end

    test "reports other failures as text", %{user: user} do
      Application.put_env(:mehungry, :pinterest_http_stub,
        get: fn _url, _headers -> {:ok, %HTTPoison.Response{status_code: 403, body: "no"}} end
      )

      assert {:error, "Pinterest HTTP 403: no"} = Pinterest.pin_analytics(user, "p1")
    end
  end

  describe "get_boards/1 refresh-on-401" do
    test "refreshes once and retries on a 401", %{user: user} do
      user = set_token(user, %{"access_token" => "stale", "refresh_token" => "r"})
      test_pid = self()

      Application.put_env(:mehungry, :pinterest_http_stub,
        get: fn _url, headers ->
          token = bearer(headers)
          send(test_pid, {:get_called, token})

          if token == "stale" do
            {:ok, %HTTPoison.Response{status_code: 401, body: "{}"}}
          else
            ok_json(200, %{"items" => [%{"id" => "b1", "name" => "Board"}]})
          end
        end,
        post: fn _url, _body, _headers ->
          ok_json(200, %{"access_token" => "fresh", "expires_in" => 2_592_000})
        end
      )

      assert {:ok, [%{"id" => "b1"}]} = Pinterest.get_boards(user)
      assert_received {:get_called, "stale"}
      assert_received {:get_called, "fresh"}
      assert reload_token(user)["access_token"] == "fresh"
    end

    test "returns the 401 error when refresh itself fails", %{user: user} do
      user = set_token(user, %{"access_token" => "stale", "refresh_token" => "dead"})

      Application.put_env(:mehungry, :pinterest_http_stub,
        get: fn _url, _headers -> {:ok, %HTTPoison.Response{status_code: 401, body: "nope"}} end,
        post: fn _url, _body, _headers -> ok_json(400, %{"error" => "invalid_grant"}) end
      )

      assert {:error, {:http_error, 401, "nope"}} = Pinterest.get_boards(user)
    end

    test "not_connected when no token", %{user: user} do
      assert {:error, :not_connected} = Pinterest.get_boards(user)
    end
  end

  describe "create_pin/3 body" do
    test "a search-friendly title, then ingredients, steps and the credit; no hashtags", %{
      user: user
    } do
      user = set_token(user, %{"access_token" => "tok", "refresh_token" => "r"})
      test_pid = self()

      recipe = %Mehungry.Food.Recipe{
        id: 42,
        title: "Lemon Pasta",
        description: "Bright and zesty.",
        cooking_time_lower_limit: 20,
        image_url: "https://img.example/lemon.jpg",
        recipe_ingredients: [
          %Mehungry.Food.RecipeIngredient{
            quantity: 200,
            measurement_unit: %{name: "g"},
            ingredient: %{name: "Spaghetti"}
          },
          %Mehungry.Food.RecipeIngredient{
            quantity: 1,
            measurement_unit: %{name: "piece"},
            ingredient: %{name: "Lemon"}
          }
        ],
        steps: [
          %Mehungry.Food.Step{index: 0, title: "Boil", description: "Boil the pasta."},
          %Mehungry.Food.Step{index: 1, description: "Toss with lemon."}
        ],
        recipe_hashtags: [
          %Mehungry.Food.RecipeHashtag{hashtag: %{title: "pasta night"}},
          %Mehungry.Food.RecipeHashtag{hashtag: %{title: "vegetarian"}}
        ],
        author: "UniTools — theunitools.com",
        original_url: "https://theunitools.com/r/1",
        license: "CC BY-SA 4.0"
      }

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, body, _headers ->
          send(test_pid, {:pin_body, Jason.decode!(body)})
          ok_json(201, %{"id" => "pin_1"})
        end
      )

      assert {:ok, %{"id" => "pin_1"}} = Pinterest.create_pin(user, recipe, "board_1")

      assert_received {:pin_body, pin}
      assert pin["title"] == "Lemon Pasta – Vegetarian, 20 min"

      assert pin["link"] =~
               "/en/browse/42?utm_source=pinterest&utm_medium=social&utm_campaign=recipe"

      assert pin["media_source"]["url"] == "https://img.example/lemon.jpg"

      description = pin["description"]
      assert String.starts_with?(description, "Bright and zesty.\nVegetarian · 20 min\n")
      assert description =~ "build your own recipes and meal plans"
      assert description =~ "Ingredients\n200 g Spaghetti\n1 piece Lemon"
      assert description =~ "Method\nBoil the pasta.\nToss with lemon."
      # Pinterest reads sentences, not hashtags.
      refute description =~ "#"

      assert description =~ "Source: UniTools — theunitools.com · Licensed under CC BY-SA 4.0"
      assert description =~ "https://theunitools.com/r/1"
    end

    test "the credit survives when a long pin is cut to fit", %{user: user} do
      user = set_token(user, %{"access_token" => "tok", "refresh_token" => "r"})
      test_pid = self()

      recipe = %Mehungry.Food.Recipe{
        id: 8,
        title: "Long",
        description: String.duplicate("very long text ", 100),
        image_url: "https://img.example/x.jpg",
        recipe_ingredients: [],
        recipe_hashtags: [],
        steps: [],
        user: %Mehungry.Accounts.User{id: 1, name: "Maria"}
      }

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, body, _headers ->
          send(test_pid, {:pin_body, Jason.decode!(body)})
          ok_json(201, %{"id" => "pin_3"})
        end
      )

      assert {:ok, _pin} = Pinterest.create_pin(user, recipe, "board_1")
      assert_received {:pin_body, pin}

      assert String.length(pin["description"]) <= 800
      assert pin["description"] =~ "Recipe by Maria"
    end

    test "a recipe whose ingredients and hashtags are not loaded still makes a pin", %{user: user} do
      user = set_token(user, %{"access_token" => "tok", "refresh_token" => "r"})
      test_pid = self()

      recipe = %Mehungry.Food.Recipe{
        id: 7,
        title: "Plain",
        description: "Simple.",
        image_url: "https://img.example/x.jpg",
        recipe_ingredients: %Ecto.Association.NotLoaded{},
        recipe_hashtags: %Ecto.Association.NotLoaded{},
        steps: []
      }

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, body, _headers ->
          send(test_pid, {:pin_body, Jason.decode!(body)})
          ok_json(201, %{"id" => "pin_2"})
        end
      )

      assert {:ok, _} = Pinterest.create_pin(user, recipe, "board_1")
      assert_received {:pin_body, pin}
      assert pin["title"] == "Plain"
      assert String.starts_with?(pin["description"], "Simple.\n")
      refute pin["description"] =~ "#"
    end
  end

  defp bearer(headers) do
    case Enum.find(headers, fn {k, _} -> k == "Authorization" end) do
      {_, "Bearer " <> token} -> token
      _ -> nil
    end
  end
end
