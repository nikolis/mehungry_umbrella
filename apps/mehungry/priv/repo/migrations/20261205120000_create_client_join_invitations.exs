defmodule Mehungry.Repo.Migrations.CreateClientJoinInvitations do
  use Ecto.Migration

  # An invitation to someone with no account yet: the nutritionist typed an
  # email, a login-less managed client was created for them and a claim link
  # emailed. Recorded so the invite shows under "Sent invitations" (pending
  # until the account is claimed). Existing-account invites stay in
  # tutor_invitations. See Professionals.onboard_client_by_email/4.
  def change do
    create table(:client_join_invitations) do
      add :professional_id, references(:users, on_delete: :delete_all), null: false
      add :client_id, references(:users, on_delete: :delete_all), null: false
      add :email, :string, null: false

      timestamps()
    end

    create unique_index(:client_join_invitations, [:client_id])
    create index(:client_join_invitations, [:professional_id])
  end
end
