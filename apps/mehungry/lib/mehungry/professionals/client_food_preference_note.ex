defmodule Mehungry.Professionals.ClientFoodPreferenceNote do
  @moduledoc """
  A nutritionist's own note on a client's food preferences, kept in the
  nutritionist's file — never a change to the client's answers.

    * `kind: "limit"` with a `preference_food_id` — "limit this food" (the AI
      draft is told to limit it, e.g. feta for a lipid patient);
    * `kind: "note"` — free text, optionally about one food ("eats eggs only boiled").
  """

  use Ecto.Schema

  import Ecto.Changeset

  @kinds ~w(limit note)

  schema "client_food_preference_notes" do
    field :kind, :string, default: "note"
    field :text, :string

    belongs_to :professional_client, Mehungry.Professionals.ProfessionalClient
    belongs_to :professional, Mehungry.Accounts.User
    belongs_to :preference_food, Mehungry.Food.PreferenceFood

    timestamps()
  end

  def kinds, do: @kinds

  def changeset(note, attrs) do
    note
    |> cast(attrs, [:professional_client_id, :professional_id, :preference_food_id, :kind, :text])
    |> update_change(:text, &(&1 && String.trim(&1)))
    |> validate_required([:professional_client_id, :professional_id, :kind])
    |> validate_inclusion(:kind, @kinds)
    |> validate_length(:text, max: 500)
    |> validate_limit_or_text()
  end

  # A limit needs a food; a note needs text.
  defp validate_limit_or_text(changeset) do
    case {get_field(changeset, :kind), get_field(changeset, :preference_food_id),
          get_field(changeset, :text)} do
      {"limit", nil, _} -> add_error(changeset, :preference_food_id, "choose a food to limit")
      {"note", _, text} when text in [nil, ""] -> add_error(changeset, :text, "can't be blank")
      _ -> changeset
    end
  end
end
