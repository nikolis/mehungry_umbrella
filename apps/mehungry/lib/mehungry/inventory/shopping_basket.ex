defmodule Mehungry.Inventory.ShoppingBasket do
  @moduledoc false

  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Inventory.BasketIngredient
  alias Mehungry.Inventory.BasketItem
  alias Mehungry.Inventory.BasketMember

  alias Mehungry.Accounts.User

  schema "shopping_baskets" do
    field :end_dt, :naive_datetime
    field :start_dt, :naive_datetime
    field :title, :string

    belongs_to :user, User

    has_many :basket_ingredients, BasketIngredient, defaults: [], on_replace: :delete
    has_many :basket_items, BasketItem, defaults: [], on_replace: :delete
    # People the list is shared with (the owner is `user`, not a member row).
    has_many :members, BasketMember

    timestamps()
  end

  @doc false
  def changeset(shoping_basket, attrs) do
    shoping_basket
    |> cast(attrs, [:start_dt, :end_dt, :user_id, :title])
    |> cast_assoc(:basket_ingredients, with: &BasketIngredient.changeset/2)
    |> validate_required([:user_id, :title])
    # A user's list titles are unique (index `shopping_baskets_title_user_id_index`):
    # a clash is a changeset error, not a raised constraint violation.
    |> unique_constraint([:title, :user_id])
  end
end
