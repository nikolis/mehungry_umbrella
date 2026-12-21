defmodule Mehungry.Progress.PhotoShare do
  @moduledoc """
  A progress photo the client chose to share with their nutritionist (outside
  review D-4): one row per photo and nutritionist (`professional_id`).

  Written and deleted only by `Mehungry.Progress`; every field is set by the
  server, never cast from user params. The rows go when the client stops
  sharing, when the nutritionist link ends or changes, or when the client
  withdraws the health-data consent; the photo, entry or account going removes
  them by cascade.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "progress_photo_shares" do
    belongs_to :photo, Mehungry.Progress.Photo, foreign_key: :progress_photo_id
    belongs_to :professional, Mehungry.Accounts.User
    belongs_to :user, Mehungry.Accounts.User

    timestamps(updated_at: false, type: :utc_datetime)
  end

  @doc false
  def new(photo_id, professional_id, user_id) do
    %__MODULE__{}
    |> change(progress_photo_id: photo_id, professional_id: professional_id, user_id: user_id)
    |> foreign_key_constraint(:progress_photo_id)
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:user_id)
    |> unique_constraint([:progress_photo_id, :professional_id])
  end
end
