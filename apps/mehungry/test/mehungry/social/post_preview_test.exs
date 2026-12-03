defmodule Mehungry.Social.PostPreviewTest do
  use Mehungry.DataCase

  import Mehungry.AccountsFixtures

  alias Mehungry.Accounts
  alias Mehungry.Social
  alias Mehungry.Social.{Facebook, Instagram, Pinterest, PostPreview}
  alias Mehungry.Social.Instagram.Token

  defmodule EndpointStub do
    def url, do: "https://test.m3hungry.com"
  end

  setup do
    on_exit(fn ->
      Application.delete_env(:mehungry, :pinterest_http_stub)
      Application.delete_env(:mehungry, :instagram_stub)
      Application.delete_env(:mehungry, :endpoint_module)
    end)

    Application.put_env(:mehungry, :endpoint_module, EndpointStub)
    :ok
  end

  defp recipe(attrs \\ %{}) do
    struct!(
      %Mehungry.Food.Recipe{
        id: 42,
        title: "Lemon Pasta",
        description: "Bright and zesty.",
        servings: 2,
        cooking_time_lower_limit: 20,
        image_url: "https://img.example/lemon.jpg",
        recipe_ingredients: [
          %Mehungry.Food.RecipeIngredient{
            quantity: 200,
            measurement_unit: %{name: "g"},
            ingredient: %{name: "Spaghetti"}
          }
        ],
        steps: [%Mehungry.Food.Step{index: 0, description: "Boil the pasta."}],
        recipe_hashtags: [],
        nutrients: %{
          "e" => %{"name" => "Energy", "amount" => 500.0, "measurement_unit" => "kcal"}
        },
        user: %Mehungry.Accounts.User{id: 1, name: "Maria"}
      },
      attrs
    )
  end

  describe "build/2" do
    test "Facebook: the uncut caption, no limit" do
      recipe = recipe()
      preview = Social.preview_recipe(recipe, "facebook")

      assert %PostPreview{platform: "facebook", title: nil, link: nil, limit: nil} = preview
      assert preview.text == Facebook.caption(recipe)
      assert preview.text =~ "Lemon Pasta"
      assert preview.text =~ "Recipe by Maria"
      assert preview.image_url == "https://img.example/lemon.jpg"
      assert preview.length == String.length(preview.text)
    end

    test "Instagram: the caption cut to 2200 characters, credit kept" do
      recipe = recipe(%{description: String.duplicate("very long text ", 300)})
      preview = PostPreview.build(recipe, :instagram)

      assert preview.limit == 2200
      assert preview.length <= 2200
      assert preview.text =~ "Recipe by Maria"
      refute preview.text == Facebook.caption(recipe)
    end

    test "Pinterest: title, description and link, cut to 800 characters" do
      recipe = recipe(%{description: String.duplicate("very long text ", 100)})
      preview = PostPreview.build(recipe, "pinterest")

      assert preview.title == "Lemon Pasta – 20 min"

      assert preview.link ==
               "https://test.m3hungry.com/en/browse/42" <>
                 "?utm_source=pinterest&utm_medium=social&utm_campaign=recipe"

      assert preview.limit == 800
      assert preview.length <= 800
      assert preview.text =~ "Recipe by Maria"
    end
  end

  describe "final_text/3 (an author's edited text)" do
    test "no edit, or a blank one, means the generated text" do
      assert PostPreview.final_text(recipe(), "facebook", nil) == nil
      assert PostPreview.final_text(recipe(), "facebook", "  \n ") == nil
    end

    test "a person's own recipe: the text goes out as written, trimmed" do
      assert PostPreview.final_text(recipe(), "facebook", "  My salad.\n\nTry it!  ") ==
               "My salad.\n\nTry it!"
    end

    test "an imported recipe keeps its source credit" do
      imported =
        recipe(%{
          author: "UniTools — theunitools.com",
          original_url: "https://theunitools.com/r/1",
          license: "CC BY-SA 4.0"
        })

      credit = Mehungry.Social.RecipeCredit.required_text(imported)
      assert credit =~ "Licensed under CC BY-SA 4.0"

      # Removed: put back at the end.
      assert PostPreview.final_text(imported, "facebook", "My words.") ==
               "My words.\n\n" <> credit

      # Still there: left alone.
      kept = "My words.\n" <> credit <> "\n#salad"
      assert PostPreview.final_text(imported, "facebook", kept) == kept

      # The body gives way to the credit at the limit.
      long = PostPreview.final_text(imported, "pinterest", String.duplicate("word ", 400))
      assert String.length(long) <= 800
      assert String.ends_with?(long, credit)
    end

    test "is cut to the network's limit" do
      text = String.duplicate("a", 3000)
      assert PostPreview.final_text(recipe(), "facebook", text) == text
      assert String.length(PostPreview.final_text(recipe(), "instagram", text)) == 2200
      assert String.length(PostPreview.final_text(recipe(), "pinterest", text)) == 800
    end

    test "put_text/3 shows the edit as it will be sent" do
      preview = PostPreview.build(recipe(), "pinterest")
      edited = PostPreview.put_text(preview, recipe(), " Short and sweet. ")

      assert edited.text == "Short and sweet."
      assert edited.length == 16
      assert edited.title == preview.title
      assert PostPreview.put_text(preview, recipe(), "") == preview
    end
  end

  describe "the preview is what gets posted" do
    test "Instagram sends the previewed image and caption" do
      user = user_fixture()

      {:ok, user} =
        Accounts.update_user_tokens(user, %{
          "instagram_token" =>
            Token.build(
              %{"access_token" => "t", "token_type" => "bearer", "expires_in" => 5_184_000},
              "42"
            )
        })

      test_pid = self()

      Application.put_env(:mehungry, :instagram_stub,
        create_media_container: fn _user_id, _token, image_url, caption ->
          send(test_pid, {:sent, image_url, caption})
          {:ok, "container"}
        end
      )

      recipe = recipe()
      preview = PostPreview.build(recipe, "instagram")

      assert {:ok, _posted} = Instagram.post_recipe(user, recipe)
      assert_received {:sent, image_url, caption}
      assert image_url == preview.image_url
      assert caption == preview.text
    end

    test "Pinterest sends the previewed title, description, link and image" do
      user = user_fixture()

      {:ok, user} =
        Accounts.update_user_tokens(user, %{
          "pinterest_token" => %{"access_token" => "tok", "refresh_token" => "r"}
        })

      test_pid = self()

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, body, _headers ->
          send(test_pid, {:pin_body, Jason.decode!(body)})
          {:ok, %HTTPoison.Response{status_code: 201, body: Jason.encode!(%{"id" => "pin_1"})}}
        end
      )

      recipe = recipe()
      preview = PostPreview.build(recipe, "pinterest")

      assert {:ok, _pin} = Pinterest.create_pin(user, recipe, "board_1")
      assert_received {:pin_body, pin}

      assert pin["title"] == preview.title
      assert pin["description"] == preview.text
      assert pin["link"] == preview.link
      assert pin["media_source"]["url"] == preview.image_url
      assert pin["board_id"] == "board_1"
    end

    test "an edited text is what share_recipe/4 sends" do
      user = user_fixture()

      {:ok, user} =
        Accounts.update_user_tokens(user, %{
          "pinterest_token" => %{"access_token" => "tok", "refresh_token" => "r"}
        })

      test_pid = self()

      Application.put_env(:mehungry, :pinterest_http_stub,
        post: fn _url, body, _headers ->
          send(test_pid, {:pin_body, Jason.decode!(body)})
          {:ok, %HTTPoison.Response{status_code: 201, body: Jason.encode!(%{"id" => "pin_9"})}}
        end
      )

      recipe = Mehungry.FoodFixtures.recipe_fixture(user, %{author: nil})
      recipe = Mehungry.Food.get_recipe!(recipe.id)

      assert [{"Pinterest", {:ok, _post}}] =
               Social.share_recipe(user, recipe, "pinterest",
                 board_id: "b1",
                 board_name: "Salads",
                 text: "  In my own words.  "
               )

      assert_received {:pin_body, pin}
      assert pin["description"] == "In my own words."
      assert pin["title"] == PostPreview.build(recipe, "pinterest").title
    end
  end
end
