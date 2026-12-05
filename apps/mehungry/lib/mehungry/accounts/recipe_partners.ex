defmodule Mehungry.Accounts.RecipePartners do
  @moduledoc """
  Recipe partners: small groups of accounts (e.g. a household) that share their
  created recipes with each other.

  Every member of a group sees the others' recipes — private ones included — on
  their own "Created" tab (web profile + `GET /api/v1/me/recipes?tab=created`),
  may open them, edit them, make their insight video and post them to social
  networks from their own accounts (`Mehungry.Social.check_share/3`). A
  partner's edit keeps the original author; deleting stays with the author.

  The owner account's group (`config :mehungry, :admin_email`) is also who every
  `:owner_only` social switch is on for — Instagram, TikTok, post tracking and
  video posting (`Mehungry.Social`, `grouped_with?/2`).

  Groups are configured by email, never in code:

      config :mehungry, :recipe_partner_groups, [["a@example.com", "b@example.com"]]

  `config/runtime.exs` reads it from the `RECIPE_PARTNER_GROUPS` env var
  (`"a@x.com,b@y.com;c@z.com,d@w.com"` — groups split by `;`, members by `,`).
  Emails are matched on their canonical form, so Gmail aliases resolve too.
  """

  import Ecto.Query, warn: false

  alias Mehungry.Accounts.User
  alias Mehungry.Repo

  @doc """
  The ids of every account whose created recipes `user_id` shares — always
  including `user_id` itself. With no group configured, just `[user_id]`.
  """
  def shared_user_ids(nil), do: []

  def shared_user_ids(user_id) do
    case group_emails_for(user_id) do
      [] -> [user_id]
      emails -> Enum.uniq([user_id | ids_for_canonical_emails(emails)])
    end
  end

  @doc "Whether `user` is `author_id` or one of `author_id`'s recipe partners."
  def partner?(_author_id, nil), do: false
  def partner?(author_id, %{id: user_id}), do: partner?(author_id, user_id)

  def partner?(author_id, user_id) when is_integer(user_id) do
    author_id == user_id or author_id in shared_user_ids(user_id)
  end

  def partner?(_author_id, _user), do: false

  @doc """
  Whether `user` shares a recipe-partner group with the account whose email is
  `email` (or is that account). Read from config alone, no query — used to
  extend an owner-only rollout to the owner's partners (`Social.post_tracking_enabled?/1`).
  """
  def grouped_with?(%{email: user_email}, email)
      when is_binary(user_email) and is_binary(email) do
    own = User.canonical_email(user_email)
    other = User.canonical_email(email)

    own == other or Enum.any?(groups(), &(own in &1 and other in &1))
  end

  def grouped_with?(_user, _email), do: false

  defp groups do
    Application.get_env(:mehungry, :recipe_partner_groups, [])
    |> Enum.map(fn group -> Enum.map(group, &User.canonical_email/1) end)
  end

  # The canonical emails of the group(s) `user_id` belongs to (empty if none).
  defp group_emails_for(user_id) do
    case groups() do
      [] ->
        []

      groups ->
        case Repo.one(from u in User, where: u.id == ^user_id, select: u.canonical_email) do
          nil ->
            []

          own ->
            groups
            |> Enum.filter(&(own in &1))
            |> List.flatten()
        end
    end
  end

  defp ids_for_canonical_emails(emails) do
    Repo.all(from u in User, where: u.canonical_email in ^emails, select: u.id)
  end
end
