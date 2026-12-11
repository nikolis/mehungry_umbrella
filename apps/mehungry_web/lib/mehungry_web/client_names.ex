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

  # A file named by an email (a file made for a self-registered client before
  # a name was known, 9-F) gives way to the account's own name when there is one.
  def name(user, full_name) when is_binary(full_name) do
    cond do
      String.trim(full_name) == "" -> name(user, nil)
      email_like?(full_name) and real_name?(Map.get(user || %{}, :name)) -> user.name
      true -> full_name
    end
  end

  def name(%{name: name}, _) when is_binary(name) and name != "", do: name

  def name(%{email: email}, _) when is_binary(email) do
    if Accounts.placeholder_email?(email), do: gettext("Client"), else: email
  end

  def name(_user, _), do: gettext("Client")

  @doc """
  Whether the client has no name yet (9-F): neither the file nor the account
  holds one — only an email, or "Client". Every self-registered client starts
  like this; the workspace then asks for a name instead of showing the email
  as one.
  """
  def missing?(user, file \\ nil) do
    file_name =
      case file do
        %{full_name: n} -> n
        n when is_binary(n) -> n
        _ -> nil
      end

    not real_name?(file_name) and not real_name?(Map.get(user || %{}, :name))
  end

  @doc "The client's name, or `fallback` (\"the client\") when they have none (9-F)."
  def name_or(user, file, fallback) do
    if missing?(user, file), do: fallback, else: name(user, file)
  end

  defp real_name?(name) when is_binary(name) do
    trimmed = String.trim(name)
    trimmed != "" and not email_like?(trimmed) and trimmed not in ["Client", gettext("Client")]
  end

  defp real_name?(_), do: false

  defp email_like?(text), do: String.contains?(text, "@")

  @doc "The client's real email address, or nil (no login yet / placeholder)."
  def email(%{email: email} = user) when is_binary(email) do
    if Accounts.placeholder_email?(email) or Accounts.managed_unclaimed?(user),
      do: nil,
      else: email
  end

  def email(_), do: nil
end
