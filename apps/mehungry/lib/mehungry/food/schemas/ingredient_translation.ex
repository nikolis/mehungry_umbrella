defmodule Mehungry.Food.IngredientTranslation do
  @moduledoc """
  A translated ingredient name.

  `status` is the admin gate: a translation written by an AI run lands as
  `"ai_draft"` and is **not shown to users** until an admin verifies it in the
  translations hub (`/professional/translations`). Every user-facing lookup goes
  through `live/1`; only admin tooling reads drafts.
  """

  use Ecto.Schema
  import Ecto.Changeset
  import Ecto.Query, only: [from: 2]

  @live_status "verified"

  schema "ingredient_translations" do
    field :name, :string
    field :description, :string
    field :url, :string

    field :status, :string, default: "verified"
    field :verified_at, :utc_datetime
    field :verified_by_id, :id

    belongs_to :ingredient, Mehungry.Food.Ingredient

    belongs_to :language, Mehungry.Languages.Language,
      references: :name,
      foreign_key: :language_name,
      type: :string

    timestamps()
  end

  @doc """
  Narrows a query over this schema to the translations users may see (verified
  ones). With no argument it is the query for all of them — usable as a preload
  query: `preload(ingredient_translation: ^IngredientTranslation.live())`.
  """
  def live(query \\ __MODULE__) do
    from t in query, where: t.status == @live_status
  end

  @spec changeset(
          {map(), map()}
          | %{
              :__struct__ => atom() | %{:__changeset__ => map(), optional(any()) => any()},
              optional(atom()) => any()
            },
          :invalid | %{optional(:__struct__) => none(), optional(atom() | binary()) => any()}
        ) :: Ecto.Changeset.t()
  def changeset(ingredient_translation, attrs) do
    ingredient_translation
    |> cast(attrs, [
      :name,
      :language_name,
      :description,
      :url,
      :ingredient_id,
      :status,
      :verified_at,
      :verified_by_id
    ])
    |> validate_required([:name, :language_name])
    |> validate_inclusion(:status, ["ai_draft", "verified"])
    |> unique_constraint(:name)
  end
end
