defmodule Mehungry.Professionals.ClientAttachment do
  @moduledoc """
  A document attached to a client file (outside review D-1): a lab result, a
  referral or another PDF or image the nutritionist keeps with the file.

  The bytes live in the **private** bucket at `storage_key` (never a URL) and
  are read only through a short-lived signed link
  (`Mehungry.Professionals.ClientAttachments.signed_url/2`). The original file
  name is not stored: it can carry personal data the title does not need.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Accounts.User
  alias Mehungry.Professionals.ProfessionalClient

  @kinds ~w(lab_result referral other)
  @content_types ~w(application/pdf image/jpeg image/png image/webp)
  @max_bytes 10_000_000

  schema "professional_client_attachments" do
    field :title, :string
    field :kind, :string, default: "other"
    field :document_date, :date
    field :storage_key, :string
    field :content_type, :string
    field :byte_size, :integer

    belongs_to :professional_client, ProfessionalClient
    belongs_to :professional, User

    timestamps(type: :utc_datetime)
  end

  @doc "The kinds of document."
  def kinds, do: @kinds

  @doc "The file types a document may be."
  def content_types, do: @content_types

  @doc "The largest document, in bytes (10 MB)."
  def max_bytes, do: @max_bytes

  @doc false
  def changeset(attachment, attrs) do
    attachment
    |> cast(attrs, [:title, :kind, :document_date, :storage_key, :content_type, :byte_size])
    |> update_change(:title, &String.trim/1)
    |> validate_required([:title, :kind, :storage_key, :content_type, :byte_size])
    |> validate_length(:title, min: 1, max: 200)
    |> validate_inclusion(:kind, @kinds)
    |> validate_inclusion(:content_type, @content_types)
    |> validate_number(:byte_size, greater_than: 0, less_than_or_equal_to: @max_bytes)
    |> unique_constraint(:storage_key)
    |> foreign_key_constraint(:professional_client_id)
    |> foreign_key_constraint(:professional_id)
  end
end
