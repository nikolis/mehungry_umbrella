defmodule Mehungry.Professionals.ProfessionalClient do
  @moduledoc """
  A nutritionist-owned client file ("patient record").

  Like `TutorClientAssignment`, a `ProfessionalClient` is always anchored to a
  registered platform `User` (`user_id`) — a record is **never headless**. On
  top of that association it holds the client's dietary-history PII directly
  (name, contact, anthropometrics, consultation notes).
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Professionals.{ClientIntake, ConsultationNote, ClientCondition}

  schema "professional_clients" do
    field(:full_name, :string)
    field(:date_of_birth, :date)
    field(:email, :string)
    field(:phone, :string)
    field(:address, :string)
    field(:postal_code, :string)
    field(:work_schedule, :string)

    # Past clients (P2-04). A file is "past" when there is no live connection
    # between its nutritionist and client; these only record when that started
    # and whether the client asked for deletion. Set by `Professionals`, never cast.
    field(:archived_at, :utc_datetime)
    field(:deletion_requested_at, :utc_datetime)

    # A clinical dietary phase AI drafts must respect (P2-05), see
    # `Mehungry.Professionals.DietaryPhase`; nil when none applies.
    field(:dietary_phase, :string)
    # Daily nutrient limits for a renal plan (8-G, `Professionals.NutrientLimits`).
    field(:nutrient_limits, :map, default: %{})
    # The vitamins/minerals (MicronutrientReference keys) the nutritionist
    # watches on the Plan — only these are reported as low. nil = the default.
    field(:focus_micronutrients, {:array, :string})
    # Allergies the nutritionist records (5-B): EU-14 allergen and intolerance
    # codes (`Mehungry.Food.Allergens`) plus free text. AI drafts always follow
    # them — they are the nutritionist's own record, not the client's
    # consent-gated answers. See `Professionals.ClientAllergies`.
    field(:allergens, {:array, :string}, default: [])
    field(:intolerances, {:array, :string}, default: [])
    field(:allergy_notes, :string)
    # Allergy suggestions the nutritionist dismissed (6-A): "allergen:nuts", "entry:kiwi".
    field(:allergy_dismissed, {:array, :string}, default: [])

    # Daily exchanges per group (`Mehungry.Food.Exchanges`), e.g. %{"starch" => 6.0}.
    field(:exchange_plan, :map, default: %{})
    # The day's exchanges split per meal (5-G): %{meal_type => %{group => n}}.
    field(:exchange_meals, :map, default: %{})

    # Filled by `list_past_clients/1` and `past_files_for_client/1`.
    field(:last_visit, :date, virtual: true)
    field(:nutritionist_name, :string, virtual: true)

    belongs_to(:professional, Mehungry.Accounts.User)
    belongs_to(:user, Mehungry.Accounts.User)

    has_many(:intakes, ClientIntake)
    has_many(:consultation_notes, ConsultationNote)

    # Structured links to existing Health.Condition entities (nutritionist-only).
    has_many(:client_conditions, ClientCondition)
    many_to_many(:conditions, Mehungry.Health.Condition, join_through: ClientCondition)

    timestamps()
  end

  @doc """
  New file: the only changeset that sets the owners (`professional_id`,
  `user_id`). Callers pass server-side values — `ensure_client_record/2` and the
  CSV importer — never form params.
  """
  def create_changeset(client, attrs) do
    client
    |> cast(attrs, [:professional_id, :user_id])
    |> changeset(attrs)
  end

  @doc """
  Edits a file. Never casts `professional_id` / `user_id`: the client file form
  sends raw socket params here, and a forged owner id would move the file (with
  its visits and weights) onto another account (security worklist S1-04).
  """
  def changeset(client, attrs) do
    client
    |> cast(attrs, [
      :full_name,
      :date_of_birth,
      :email,
      :phone,
      :address,
      :postal_code,
      :work_schedule
    ])
    # A login-less client's internal stand-in address is not theirs (5-D / 6-D).
    |> update_change(:email, fn email ->
      if Mehungry.Accounts.placeholder_email?(email), do: nil, else: email
    end)
    |> validate_required([:professional_id, :user_id, :full_name])
    |> foreign_key_constraint(:professional_id)
    |> foreign_key_constraint(:user_id)
    # One file per nutritionist + client (6-N).
    |> unique_constraint([:professional_id, :user_id],
      name: :professional_clients_professional_id_user_id_index
    )
  end

  @doc "The nutritionist's recorded allergies, intolerances and allergy note."
  def allergies_changeset(client, attrs) do
    client
    |> cast(attrs, [:allergens, :intolerances, :allergy_notes])
    |> update_change(:allergy_notes, &(&1 && String.trim(&1)))
    |> validate_subset(:allergens, Mehungry.Food.Allergens.codes())
    |> validate_subset(:intolerances, Mehungry.Food.Allergens.intolerance_codes())
    |> validate_length(:allergy_notes, max: 1000)
  end
end
