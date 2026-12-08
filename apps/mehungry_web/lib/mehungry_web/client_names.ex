defmodule MehungryWeb.ClientNames do
  @moduledoc """
  How the nutritionist workspace names a client (worklist 5-D), in one place:
  the full name the nutritionist entered on the client file, else the account's
  name, else a real email address, else "Client" — never the internal
  `@clients.m3hungry.invalid` stand-in of a client with no login yet.
  """
  use Gettext, backend: MehungryWeb.Gettext

  alias Mehungry.Accounts

  @doc """
  The client's name. `file` is their client file, a full name, or nil (a map of
  `user_id => full name` from `Professionals.client_full_names/1` also works).
  """
  def name(user, file \\ nil)

  def name(user, %{full_name: full_name}), do: name(user, full_name)

  def name(%{id: id} = user, %{} = full_names) when not is_struct(full_names),
    do: name(user, Map.get(full_names, id))

  def name(user, full_name) when is_binary(full_name) do
    if String.trim(full_name) == "", do: name(user, nil), else: full_name
  end

  def name(%{name: name}, _) when is_binary(name) and name != "", do: name

  def name(%{email: email}, _) when is_binary(email) do
    if Accounts.placeholder_email?(email), do: gettext("Client"), else: email
  end

  def name(_user, _), do: gettext("Client")

  @doc "The client's real email address, or nil (no login yet / placeholder)."
  def email(%{email: email} = user) when is_binary(email) do
    if Accounts.placeholder_email?(email) or Accounts.managed_unclaimed?(user),
      do: nil,
      else: email
  end

  def email(_), do: nil
end
