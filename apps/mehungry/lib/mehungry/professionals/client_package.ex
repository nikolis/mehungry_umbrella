defmodule Mehungry.Professionals.ClientPackage do
  @moduledoc """
  A package of sessions a client bought from a nutritionist (outside review
  C-4). `name` and `sessions_total` are snapshots of the service at the time,
  so a later edit of the price list never rewrites a package already sold.
  `appointment_id` is the session whose payment bought it (nil when the
  nutritionist added the package by hand). Sessions counted against it carry
  `Appointment.client_package_id`. See `Mehungry.Professionals.ClientPackages`.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @max_sessions 200

  def max_sessions, do: @max_sessions

  schema "professional_client_packages" do
    field :name, :string
    field :sessions_total, :integer

    belongs_to :professional, Mehungry.Accounts.User
    belongs_to :client, Mehungry.Accounts.User

    belongs_to :service, Mehungry.Professionals.ProfessionalService,
      foreign_key: :professional_service_id

    belongs_to :appointment, Mehungry.Professionals.Appointment

    timestamps()
  end

  @doc "A package added by hand on the client file."
  def changeset(package, attrs) do
    package
    |> cast(attrs, [
      :professional_id,
      :client_id,
      :professional_service_id,
      :name,
      :sessions_total
    ])
    |> validate_required([:professional_id, :client_id, :name, :sessions_total])
    |> validate_length(:name, max: 120)
    |> validate_number(:sessions_total,
      greater_than_or_equal_to: 1,
      less_than_or_equal_to: @max_sessions
    )
    |> check_constraint(:sessions_total, name: :sessions_total_positive)
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:client_id)
    |> foreign_key_constraint(:professional_service_id)
  end
end
