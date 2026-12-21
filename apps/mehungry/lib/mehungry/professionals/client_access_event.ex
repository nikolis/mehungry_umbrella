defmodule Mehungry.Professionals.ClientAccessEvent do
  @moduledoc """
  One line of a client file's access log (outside review D-8): an account
  opened, changed or exported the file a nutritionist keeps about a client.
  Written only by `Mehungry.Professionals.AccessLog`; never updated.

  The row is keyed on the nutritionist ↔ client pair (`professional_id`,
  `client_id`) because a file is created lazily; `professional_client_id` is
  the file when there was one, and is cleared when the file is deleted.

  It holds **no health data**: no value, no condition, no field name, no
  answer, no document title, no lab marker or value. `details` carries at most
  `"on"` (a visit's, a document's or a lab reading's date) or `"week"` (the Monday of a plan week), both ISO dates.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Accounts.User

  # Opening a page: one row per actor, file, action and clock hour.
  @open_actions ~w(opened opened_record opened_progress_report opened_plan_print
                    viewed_shared_photos attachment_opened)

  @actions @open_actions ++
             ~w(file_created details_edited intake_added intake_edited visit_added visit_edited
                visit_deleted conditions_changed allergies_changed diet_settings_changed
                food_notes_changed questionnaire_changed csv_imported file_deleted
                plan_approved plan_sent
                exported_visits exported_client_list client_downloaded_copy
                attachment_added attachment_deleted
                lab_values_added lab_value_deleted exported_labs)

  @actor_roles ~w(professional client other)
  @detail_keys ~w(on week)

  schema "client_file_access_events" do
    field :professional_client_id, :id
    field :actor_role, :string
    field :action, :string
    field :details, :map, default: %{}
    field :bucket, :utc_datetime

    belongs_to :professional, User
    belongs_to :client, User
    belongs_to :actor, User

    timestamps(updated_at: false, type: :utc_datetime)
  end

  @doc "Every action the log can hold."
  def actions, do: @actions

  @doc "The actions recorded at most once per clock hour."
  def open_actions, do: @open_actions

  @doc false
  def changeset(event, attrs) do
    event
    |> cast(attrs, [
      :professional_id,
      :client_id,
      :professional_client_id,
      :actor_id,
      :actor_role,
      :action,
      :details,
      :bucket
    ])
    |> validate_required([:professional_id, :client_id, :actor_role, :action])
    |> validate_inclusion(:action, @actions)
    |> validate_inclusion(:actor_role, @actor_roles)
    |> update_change(:details, &clean_details/1)
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:client_id)
    |> foreign_key_constraint(:professional_client_id)
    |> foreign_key_constraint(:actor_id)
  end

  @doc "Keeps only the allowed keys of `details`, as strings."
  def clean_details(%{} = details) do
    for {key, value} <- details,
        key = to_string(key),
        key in @detail_keys,
        not is_nil(value),
        into: %{},
        do: {key, to_string(value)}
  end

  def clean_details(_details), do: %{}
end
