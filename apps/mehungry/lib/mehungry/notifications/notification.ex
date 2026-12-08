defmodule Mehungry.Notifications.Notification do
  @moduledoc """
  A single activity notification shown to `recipient` — e.g. "someone commented
  on your recipe" or "someone started following you".

  `actor` is who caused it (nil for system/AI events). `subject_type`/`subject_id`
  name the thing the notification points at and drive the mobile deep-link
  (`recipe` → recipe detail, `user` → that user's profile). `data` holds
  denormalized render bits (recipe title, comment preview) so the inbox needs no
  extra joins. `read_at` is nil until the recipient opens the inbox.

  See `docs/implementation/notifications_system.md`.
  """
  use Ecto.Schema

  import Ecto.Changeset

  alias Mehungry.Accounts.User

  # `content_removed` — a moderator removed the recipient's recipe or comment
  # (`Mehungry.Moderation.remove_content/2`). No actor and no subject: the
  # content is gone and the reporter is never revealed. `data` carries
  # `target_type`, `reason` and a short `preview`.
  #
  # `basket_invitation` — someone invited the recipient to share a shopping list
  # (subject `basket_invitation`/<invitation id>; `data.basket_title`).
  # `basket_joined` — someone accepted the recipient's invitation (subject
  # `basket`/<basket id>). See `docs/features/shared_basket.md`.
  #
  # `recipe_filter_failed` — the recipient's recipe did not pass the recipe
  # filter and was kept private (`Mehungry.Food.RecipeQuality`). No actor;
  # subject `recipe`/<recipe id>; `data` carries `recipe_title` and `reasons`
  # (reason codes).
  #
  # Nutritionist ↔ client (P1-11): `plan_published` — the nutritionist approved
  # an AI draft into the client's calendar (subject `meal_plan_week`, no id;
  # `data.start_date`, `data.meals_created`). `questionnaire_requested` — the
  # nutritionist asked the client to fill in their questionnaire (subject
  # `questionnaire`/<professional user id>). `appointment_request_expired` — the
  # client's booking request lapsed unanswered (subject `appointment`/<id>).
  # `appointment_cancelled` — sent to the nutritionist when the client cancels
  # (subject `appointment`/<id>, actor = the client).
  # `record_deletion_requested` (P2-04) — sent to a nutritionist when a past
  # client asks them to delete the file they keep (subject
  # `professional_client`/<file id>, actor = the client).
  # `food_preferences_requested` — the nutritionist asked the client to fill in
  # their food preferences (subject `food_preferences`/<professional user id>).
  # `consent_requested` (5-B) — the nutritionist asked the client for their
  # health-data consent (subject `clinical_consent`/<professional user id>).
  @types ~w(follow comment comment_answer ai_ready invitation content_removed
            basket_invitation basket_joined recipe_filter_failed message
            appointment_rescheduled appointment_reminder plan_published
            questionnaire_requested appointment_request_expired
            appointment_cancelled record_deletion_requested
            food_preferences_requested consent_requested)

  schema "notifications" do
    field :type, :string
    field :subject_type, :string
    field :subject_id, :integer
    field :data, :map, default: %{}
    field :read_at, :utc_datetime

    belongs_to :recipient, User
    belongs_to :actor, User

    timestamps()
  end

  @doc false
  def changeset(notification, attrs) do
    notification
    |> cast(attrs, [:recipient_id, :actor_id, :type, :subject_type, :subject_id, :data, :read_at])
    |> validate_required([:recipient_id, :type])
    |> validate_inclusion(:type, @types)
  end
end
