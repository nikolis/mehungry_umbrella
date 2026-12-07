defmodule Mehungry.InsightVideoTest do
  # async: false — pins the global `:storage_impl` seam and the client stub's config.
  use Mehungry.DataCase, async: false
  use Oban.Testing, repo: Mehungry.Repo

  import Mehungry.AccountsFixtures
  import Mehungry.FoodFixtures

  alias Mehungry.{Food, InsightVideo, Repo}
  alias Mehungry.InsightVideo.{ClientStub, Video}
  alias Mehungry.ObanWorkers.RecipeInsightVideoWorker

  defmodule StorageStub do
    def put(key, _bin, opts), do: {:ok, %{key: key, url: "stub://#{key}?#{opts[:content_type]}"}}
  end

  setup do
    prev_storage = Application.get_env(:mehungry, :storage_impl)
    Application.put_env(:mehungry, :storage_impl, StorageStub)

    on_exit(fn ->
      if prev_storage,
        do: Application.put_env(:mehungry, :storage_impl, prev_storage),
        else: Application.delete_env(:mehungry, :storage_impl)

      Application.delete_env(:mehungry, :insight_video_stub_result)
      Application.delete_env(:mehungry, :insight_video_stub_last_card)
    end)

    recipe = recipe_fixture(user_fixture(), %{title: "Chicken and eggs", servings: 2})
    %{recipe: recipe}
  end

  # The fixture's nutrients come from a made-up ingredient; set known ones.
  defp with_nutrition(recipe, badges \\ []) do
    nutrients = %{
      "Energy" => %{"amount" => 1212.0},
      "Protein" => %{"amount" => 93.8},
      "Carbohydrates" => %{"amount" => 24.6},
      "Total Fat" => %{"amount" => 77.6}
    }

    recipe
    |> Ecto.Changeset.change(nutrients: nutrients, badges: badges)
    |> Repo.update!()

    Food.get_recipe_no_caching!(recipe.id)
  end

  defp badge(nutrient, percent, level \\ "high"),
    do: %{"nutrient" => nutrient, "percent_nrv" => percent, "level" => level}

  describe "card/1" do
    test "carries the recipe's per-serving macros and its photo", %{recipe: recipe} do
      recipe = with_nutrition(recipe)

      assert {:ok, card} = InsightVideo.card(recipe)
      assert card.recipe_id == recipe.id
      assert card.photo == recipe.image_url
      assert card.macros == %{calories: 606, protein_g: 46.9, carbs_g: 12.3, fat_g: 38.8}
      assert card.standout == "protein"
    end

    test "uses the newest graphic's headline, with the recipe title above it", %{recipe: recipe} do
      recipe = with_nutrition(recipe)

      {:ok, _} =
        Food.create_recipe_social_graphic(%{
          recipe_id: recipe.id,
          image_url: "https://x/g.jpg",
          insight_type: "macro",
          headline: "High Protein Powerhouse"
        })

      assert {:ok, card} = InsightVideo.card(recipe)
      assert card.headline == "High Protein Powerhouse"
      assert card.title == "Chicken and eggs"
    end

    test "a 'balanced' graphic headline is replaced by the recipe title", %{recipe: recipe} do
      recipe = with_nutrition(recipe)

      {:ok, _} =
        Food.create_recipe_social_graphic(%{
          recipe_id: recipe.id,
          image_url: "https://x/g.jpg",
          insight_type: "balanced",
          headline: "Balanced Macros, All In"
        })

      assert {:ok, card} = InsightVideo.card(recipe)
      assert card.headline == "Chicken and eggs"
      assert card.title == nil
    end

    test "claims: the three highest 'high' badges, implausible ones left out, names shortened",
         %{recipe: recipe} do
      recipe =
        with_nutrition(recipe, [
          badge("Vitamin D", 2079),
          badge("Vitamin B2 (Riboflavin)", 36),
          badge("Phosphorus", 81),
          badge("Selenium", 63),
          badge("Vitamin B12", 41),
          badge("Iron", 28, "source")
        ])

      assert {:ok, card} = InsightVideo.card(recipe)
      assert card.claims == ["Phosphorus", "Selenium", "Vitamin B12"]
    end

    test "carries the recipe for the ingredients and method scenes", %{recipe: recipe} do
      recipe =
        recipe
        |> Ecto.Changeset.change()
        |> Ecto.Changeset.put_embed(:steps, [
          %Mehungry.Food.Step{index: 1, description: "Boil the eggs.\n\nPeel them."},
          %Mehungry.Food.Step{index: 2, description: String.duplicate("a", 900)}
        ])
        |> Repo.update!()
        |> Map.get(:id)
        |> Food.get_recipe_no_caching!()

      assert {:ok, card} = InsightVideo.card(recipe)
      assert card.servings == 2
      assert [line] = card.ingredients
      assert line =~ ~r/^5 /
      # Whitespace collapsed; a step longer than the service takes is cut to 800.
      assert [first, second] = card.steps
      assert first == "Boil the eggs. Peel them."
      assert String.length(second) == 800
    end

    test "a recipe without steps has an empty method", %{recipe: recipe} do
      assert {:ok, card} = InsightVideo.card(Food.get_recipe_no_caching!(recipe.id))
      assert card.steps == []
    end

    test "a recipe without a cover photo has no card", %{recipe: recipe} do
      assert {:error, :no_image} = InsightVideo.card(%{recipe | image_url: nil})
    end
  end

  describe "generate/1" do
    test "sends the card to the service, stores the MP4 and records the video", %{recipe: recipe} do
      recipe = with_nutrition(recipe)

      assert {:ok, %Video{} = video} = InsightVideo.generate(recipe.id)
      assert video.recipe_id == recipe.id
      assert video.video_url =~ "stub://recipe_insight_videos/#{recipe.id}-"
      assert video.video_url =~ "video/mp4"
      assert video.source_image_url == recipe.image_url
      assert InsightVideo.latest_video(recipe.id).id == video.id
    end

    test "renders it a second time without the m3hungry mark", %{recipe: recipe} do
      recipe = with_nutrition(recipe)

      assert {:ok, branded} = InsightVideo.card(recipe)
      assert branded.brand == true
      assert {:ok, %{brand: false}} = InsightVideo.card(recipe, brand: false)

      assert {:ok, %Video{} = video} = InsightVideo.generate(recipe.id)
      # The unmarked render is the second one the service is asked for.
      assert %{recipe_id: id, brand: false} = ClientStub.last_card()
      assert id == recipe.id
      assert video.plain_video_url =~ "-plain.mp4"
      assert video.plain_video_url != video.video_url
    end

    test "a failed render records nothing", %{recipe: recipe} do
      Application.put_env(:mehungry, :insight_video_stub_result, {:error, {:http, 500, "boom"}})

      assert {:error, {:http, 500, "boom"}} = InsightVideo.generate(recipe.id)
      assert InsightVideo.latest_video(recipe.id) == nil
    end
  end

  describe "RecipeInsightVideoWorker" do
    test "broadcasts the finished video", %{recipe: recipe} do
      Phoenix.PubSub.subscribe(Mehungry.PubSub, InsightVideo.topic(recipe.id))

      assert :ok = perform_job(RecipeInsightVideoWorker, %{recipe_id: recipe.id})
      assert_receive {:recipe_insight_video, id, {:ok, %Video{}}}
      assert id == recipe.id
    end

    test "snoozes while the service is busy, without reporting a failure", %{recipe: recipe} do
      Application.put_env(:mehungry, :insight_video_stub_result, {:error, {:rate_limited, 60}})
      Phoenix.PubSub.subscribe(Mehungry.PubSub, InsightVideo.topic(recipe.id))

      assert {:snooze, 60} = perform_job(RecipeInsightVideoWorker, %{recipe_id: recipe.id})
      refute_receive {:recipe_insight_video, _, _}, 50
    end

    test "reports any other failure and lets Oban retry", %{recipe: recipe} do
      Application.put_env(
        :mehungry,
        :insight_video_stub_result,
        {:error, {:network, :econnrefused}}
      )

      Phoenix.PubSub.subscribe(Mehungry.PubSub, InsightVideo.topic(recipe.id))

      assert {:error, {:network, :econnrefused}} =
               perform_job(RecipeInsightVideoWorker, %{recipe_id: recipe.id})

      assert_receive {:recipe_insight_video, _, {:error, {:network, :econnrefused}}}
    end
  end

  describe "connection/0" do
    test "defaults to the local service, then follows the saved settings" do
      assert {"http://127.0.0.1:8822", nil} = InsightVideo.connection()

      assert :ok =
               InsightVideo.update_connection(%{
                 "base_url" => "https://video.example.com/",
                 "auth_token" => "secret"
               })

      assert {"https://video.example.com", "secret"} = InsightVideo.connection()

      # A blank token keeps the saved one; the checkbox removes it.
      assert :ok = InsightVideo.update_connection(%{"base_url" => "https://video.example.com"})
      assert {_, "secret"} = InsightVideo.connection()

      assert :ok =
               InsightVideo.update_connection(%{
                 "base_url" => "https://video.example.com",
                 "clear_token" => "true"
               })

      assert {_, nil} = InsightVideo.connection()
    end

    test "refuses a URL that is not http(s)" do
      assert {:error, :invalid_url} = InsightVideo.update_connection(%{"base_url" => "ftp://x"})
    end
  end
end
