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
  alias Mehungry.Professionals.ClientFoodPreferenceNote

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
    end
  end

  @doc "Deletes one of the nutritionist's own notes. `{:error, :not_found}` for anyone else's."
  def delete_note(professional_id, note_id) do
    case Repo.get_by(ClientFoodPreferenceNote, id: note_id, professional_id: professional_id) do
      nil -> {:error, :not_found}
      note -> Repo.delete(note)
    end
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value
end
