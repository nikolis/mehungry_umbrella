defmodule Mehungry.Professionals.ClientFoodPreferenceNote do
  @moduledoc """
  A nutritionist's own note on a client's food preferences, kept in the
  nutritionist's file — never a change to the client's answers.

    * `kind: "limit"` with a `preference_food_id` — "limit this food" (the AI
      draft is told to limit it, e.g. feta for a lipid patient);
    * `kind: "note"` — free text, optionally about one food ("eats eggs only boiled");
    * `kind: "avoid"` (8-G) — foods to keep out, a curated food and/or food words
      in `text` ("μπανάνα, πορτοκάλι"), with a `strength`: `"hard"` is enforced
      like an allergy (⚠ on every view, kept out of AI drafts and the exchange
      printout, a draft holding one needs "Approve anyway"); `"soft"` keeps it
      out of AI drafts and warns when one is added by hand.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @kinds ~w(limit note avoid)
  @strengths ~w(hard soft)

  schema "client_food_preference_notes" do
    field :kind, :string, default: "note"
    field :text, :string
    field :strength, :string

    belongs_to :professional_client, Mehungry.Professionals.ProfessionalClient
    belongs_to :professional, Mehungry.Accounts.User
    belongs_to :preference_food, Mehungry.Food.PreferenceFood

    timestamps()
  end

  def kinds, do: @kinds
  def strengths, do: @strengths

  def changeset(note, attrs) do
    note
    |> cast(attrs, [
      :professional_client_id,
      :professional_id,
      :preference_food_id,
      :kind,
      :text,
      :strength
    ])
    |> update_change(:text, &(&1 && String.trim(&1)))
    |> validate_required([:professional_client_id, :professional_id, :kind])
    |> validate_inclusion(:kind, @kinds)
    |> validate_length(:text, max: 500)
    |> validate_limit_or_text()
    |> validate_avoid()
  end

  # An avoid note names a food (curated or typed) and is hard or soft.
  defp validate_avoid(changeset) do
    if get_field(changeset, :kind) == "avoid" do
      changeset
      |> validate_required([:strength])
      |> validate_inclusion(:strength, @strengths)
      |> then(fn cs ->
        if is_nil(get_field(cs, :preference_food_id)) and get_field(cs, :text) in [nil, ""],
          do: add_error(cs, :text, "name a food to avoid"),
          else: cs
      end)
    else
      put_change(changeset, :strength, nil)
    end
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
