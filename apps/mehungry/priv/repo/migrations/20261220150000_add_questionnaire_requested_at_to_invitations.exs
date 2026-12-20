defmodule Mehungry.Repo.Migrations.AddQuestionnaireRequestedAtToInvitations do
  use Ecto.Migration

  # "Invite and send questionnaire" (outside review D-6): when the nutritionist
  # sent their questionnaire together with the invitation. Nullable, no default —
  # code that does not know the column keeps working.
  def change do
    alter table(:tutor_invitations) do
      add :questionnaire_requested_at, :utc_datetime
    end

    alter table(:client_join_invitations) do
      add :questionnaire_requested_at, :utc_datetime
    end
  end
end
