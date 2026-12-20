defmodule Mehungry.Professionals.ClientFoodNotes do
  @moduledoc """
  A nutritionist's own limits and notes on a client's food preferences
  (`ClientFoodPreferenceNote`), kept in the nutritionist's file for that client.
  The client's answers themselves are never edited by the nutritionist.

  Limits reach the nutritionist's AI drafts through `ClientMealContext`
  ("limit feta").
  """

  import Ecto.Query

  alias Mehungry.Repo
  alias Mehungry.Professionals
  alias Mehungry.Professionals.{AccessLog, ClientFoodPreferenceNote}

  @doc "The notes on a client file, oldest first, with their food preloaded."
  def list_notes(nil), do: []

  def list_notes(professional_client_id) do
    from(n in ClientFoodPreferenceNote,
      where: n.professional_client_id == ^professional_client_id,
      order_by: [asc: n.inserted_at, asc: n.id],
      preload: [:preference_food]
    )
    |> Repo.all()
  end

  @doc """
  Adds a note (`%{"kind" => "limit" | "note", "preference_food_id", "text"}`) for
  the nutritionist's client `client_user_id`, creating the client file on first
  write (`Professionals.ensure_client_record/2`). Only a current client:
  `{:error, :not_client}` otherwise.
  """
  def add_note(professional_id, client_user_id, attrs) do
    with %{} <-
           Professionals.get_assignment(professional_id, client_user_id) || {:error, :not_client},
         user = Mehungry.Accounts.get_user!(client_user_id),
         {:ok, record} <- Professionals.ensure_client_record(professional_id, user) do
      attrs =
        attrs
        |> Map.new(fn {k, v} -> {to_string(k), v} end)
        |> Map.merge(%{
          "professional_client_id" => record.id,
          "professional_id" => professional_id
        })
        |> Map.update("preference_food_id", nil, &blank_to_nil/1)

      %ClientFoodPreferenceNote{}
      |> ClientFoodPreferenceNote.changeset(attrs)
      |> Repo.insert()
      |> log_change()
    end
  end

  @doc "Deletes one of the nutritionist's own notes. `{:error, :not_found}` for anyone else's."
  def delete_note(professional_id, note_id) do
    case Repo.get_by(ClientFoodPreferenceNote, id: note_id, professional_id: professional_id) do
      nil -> {:error, :not_found}
      note -> note |> Repo.delete() |> log_change()
    end
  end

  # The access log (D-8) says the notes changed, never what they say.
  defp log_change({:ok, note} = result) do
    AccessLog.log_record(note.professional_client_id, "food_notes_changed")
    result
  end

  defp log_change(result), do: result

  @doc """
  The foods the client file says to avoid (8-G): `[%{label, strength, terms}]`,
  one per "avoid" note — `label` the curated food's name in `locale` or the
  typed words, `strength` `"hard"` | `"soft"`, `terms` the words to match dish
  and food names against (the curated food's match stems, and each typed word,
  its Greek stem and the English catalogue words it translates to).
  """
  def avoid_foods(professional_client_id, locale \\ "el")
  def avoid_foods(nil, _locale), do: []

  def avoid_foods(professional_client_id, locale) do
    professional_client_id
    |> list_notes()
    |> Enum.filter(&(&1.kind == "avoid" and &1.strength in ["hard", "soft"]))
    |> Enum.map(fn note ->
      food = note.preference_food
      words = typed_words(note.text)

      %{
        label: avoid_label(food, note.text, locale),
        strength: note.strength,
        terms:
          ((food && food.match_terms) || [])
          |> Kernel.++(words)
          |> Kernel.++(Enum.map(words, &Mehungry.Food.GreekFoodNames.stem/1))
          |> Kernel.++(Mehungry.Food.GreekFoodNames.english_words(words))
          |> Enum.map(&String.downcase/1)
          |> Enum.reject(&(String.length(&1) < 3))
          |> Enum.uniq()
      }
    end)
    |> Enum.reject(&(&1.terms == []))
  end

  @doc """
  The **soft** avoid foods as an allergies-shaped map for
  `CalendarAllergens.hits_for/5` (nothing ticked, just the food words), so a
  hand edit that adds one can be warned about (8-G); nil when there are none.
  """
  def soft_avoid_check(professional_client_id, locale \\ "el") do
    case Enum.filter(avoid_foods(professional_client_id, locale), &(&1.strength == "soft")) do
      [] ->
        nil

      soft ->
        labels = for f <- soft, t <- f.terms, into: %{}, do: {t, f.label}

        %{
          allergens: [],
          intolerances: [],
          unchecked_terms: Map.keys(labels),
          unchecked_labels: labels
        }
    end
  end

  defp avoid_label(%{label_el: el}, _text, "el") when is_binary(el), do: el
  defp avoid_label(%{label_en: en}, _text, _locale) when is_binary(en), do: en
  defp avoid_label(_food, text, _locale), do: String.trim(text || "")

  # "μπανάνα, πορτοκάλι" → ["μπανάνα", "πορτοκάλι"]; a food may be two words.
  defp typed_words(nil), do: []

  defp typed_words(text) do
    text
    |> String.split(~r/[,;\n\/]+/u, trim: true)
    |> Enum.flat_map(&String.split(&1, ~r/\s+/u, trim: true))
    |> Enum.map(&String.downcase/1)
    |> Enum.reject(&(String.length(&1) < 3))
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value
end
