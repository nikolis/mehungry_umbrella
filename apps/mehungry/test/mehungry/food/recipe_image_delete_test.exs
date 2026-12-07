defmodule Mehungry.Food.RecipeImageDeleteTest do
  # Swaps the global :storage_impl, so not async.
  use Mehungry.DataCase, async: false

  alias Mehungry.{AccountsFixtures, Food, FoodFixtures, Repo}
  alias Mehungry.Food.Recipe

  # Records deletes in the calling process's mailbox (the storage delete runs
  # in the process that deletes the recipe).
  defmodule RecordingImpl do
    @behaviour Mehungry.Storage.Behaviour
    def put(key, _bin, _opts), do: {:ok, %{key: key, url: "stub://#{key}"}}
    def get(_key, _opts), do: {:ok, "bytes"}

    def delete(key, _opts) do
      send(self(), {:storage_deleted, key})
      {:ok, :deleted}
    end

    def list(_prefix), do: {:ok, []}
    def public_url(key, _opts), do: "stub://#{key}"
    def signed_url(key, _expires_in, _opts), do: {:ok, "stub://#{key}"}
    def signed_urls(keys, _expires_in, _opts), do: {:ok, Map.new(keys, &{&1, "stub://#{&1}"})}
    def signed_upload(key, _opts), do: {:ok, %{method: "PUT", url: "stub://u", key: key}}
  end

  @photo "https://b.s3.amazonaws.com/recipe_images/shared.jpg"

  setup do
    prev = Application.get_env(:mehungry, :storage_impl)
    Application.put_env(:mehungry, :storage_impl, RecordingImpl)

    on_exit(fn ->
      if prev,
        do: Application.put_env(:mehungry, :storage_impl, prev),
        else: Application.delete_env(:mehungry, :storage_impl)
    end)

    owner = AccountsFixtures.user_fixture()
    {recipe, _ids} = FoodFixtures.macro_recipe_fixture(owner)
    from(r in Recipe, where: r.id == ^recipe.id) |> Repo.update_all(set: [image_url: @photo])

    adapter = AccountsFixtures.user_fixture()

    {:ok, copy, _} =
      Food.save_adapted_copy(
        recipe.id,
        %{kcal: 500, protein_pct: 45, carbs_pct: 30, fat_pct: 25},
        adapter.id
      )

    %{recipe: recipe, copy: copy, owner: owner, adapter: adapter}
  end

  test "the adapted copy shows its original's photo", %{copy: copy} do
    assert Repo.get!(Recipe, copy.id).image_url == @photo
  end

  test "deleting an adapted copy keeps the photo its original still shows", %{
    copy: copy,
    adapter: adapter
  } do
    assert {:ok, _} = Food.delete_user_recipe(adapter, copy.id)
    refute_received {:storage_deleted, _}
  end

  test "deleting the original keeps the photo while a copy still shows it", %{
    recipe: recipe,
    owner: owner
  } do
    assert {:ok, _} = Food.delete_user_recipe(owner, recipe.id)
    refute_received {:storage_deleted, _}
  end

  test "the photo is deleted with the last recipe that shows it", %{
    recipe: recipe,
    copy: copy,
    owner: owner,
    adapter: adapter
  } do
    assert {:ok, _} = Food.delete_user_recipe(adapter, copy.id)
    assert {:ok, _} = Food.delete_user_recipe(owner, recipe.id)
    assert_received {:storage_deleted, "recipe_images/shared.jpg"}
  end
end
