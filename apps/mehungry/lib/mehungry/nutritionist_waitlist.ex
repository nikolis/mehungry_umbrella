defmodule Mehungry.NutritionistWaitlist do
  @moduledoc """
  The nutritionist match waitlist — the honest answer when the public
  `/nutritionists` directory has nobody for a diet-watcher yet.

  Instead of "No nutritionists found", the directory shows a short form: what
  the person wants help with (`Entry.topics/0`), where (city and/or online),
  and an explicit consent. Entries land here; an admin reviews them at
  `/professional/nutritionist-waitlist` and introduces each person by email once
  a matching nutritionist is on the platform. The aggregate
  (`demand_summary/0`) also tells us which cities/topics to recruit for.

  `topics` is GDPR Art. 9 health data: consent is versioned per row
  (`@consent_version` — bump it when the consent wording changes), entries are
  self-removable by token, and `purge_expired/0` (daily cron) deletes rows
  older than 12 months (counted from the latest consent).
  """
  import Ecto.Query

  alias Mehungry.Accounts.User
  alias Mehungry.NutritionistWaitlist.Entry
  alias Mehungry.Repo

  @consent_version "2026-12"
  @retention_months 12

  @doc """
  Public nutritionists who fit this request: a shared topic, and the request's
  city (in person) or online when the person is fine with online. Same-city
  first. See `Mehungry.Professionals.match_waitlist_entry/1`.
  """
  def matches(%Entry{} = entry), do: Mehungry.Professionals.match_waitlist_entry(entry)

  @doc "The consent wording version stamped on new entries."
  def consent_version, do: @consent_version

  def change_entry(attrs \\ %{}) do
    Entry.join_changeset(%Entry{}, attrs, @consent_version)
  end

  @doc """
  Join (or re-join) the waitlist. One row per canonical email: joining again
  refreshes the request and consent and puts it back to `waiting`, keeping the
  same removal token.
  """
  def join(attrs) do
    email = attrs["email"] || attrs[:email]

    existing =
      if is_binary(email),
        do: Repo.get_by(Entry, canonical_email: User.canonical_email(String.trim(email))),
        else: nil

    (existing || %Entry{})
    |> Entry.join_changeset(attrs, @consent_version)
    |> then(fn cs ->
      if existing, do: Ecto.Changeset.put_change(cs, :status, "waiting"), else: cs
    end)
    |> Repo.insert_or_update()
  end

  @doc """
  Entries, newest first. Filters: `status`, `topic` (entries containing it),
  `city` (case-insensitive exact).
  """
  def list_entries(filters \\ %{}) do
    Entry
    |> filter(:status, filters[:status])
    |> filter(:topic, filters[:topic])
    |> filter(:city, filters[:city])
    |> order_by([e], desc: e.inserted_at, desc: e.id)
    |> Repo.all()
  end

  defp filter(query, _key, value) when value in [nil, ""], do: query
  defp filter(query, :status, s), do: where(query, [e], e.status == ^s)
  defp filter(query, :topic, t), do: where(query, [e], ^t in e.topics)

  defp filter(query, :city, c),
    do: where(query, [e], fragment("lower(?)", e.city) == ^String.downcase(c))

  @doc "Count of entries still `waiting` (the admin nav badge)."
  def waiting_count do
    Entry |> where([e], e.status == "waiting") |> Repo.aggregate(:count)
  end

  @doc """
  Waiting demand per place × topic, largest first:
  `[%{city: "Athens" | "Online", topic: "blood_sugar", count: 4}]`. A row with
  no city but `online_ok` counts under "Online". Admin-only — never render
  these counts publicly below a k-anonymity floor.
  """
  def demand_summary do
    from(e in Entry, where: e.status == "waiting", select: {e.city, e.topics})
    |> Repo.all()
    |> Enum.flat_map(fn {city, topics} ->
      place =
        if city in [nil, ""], do: "Online", else: city |> String.trim() |> String.capitalize()

      Enum.map(topics, &{place, &1})
    end)
    |> Enum.frequencies()
    |> Enum.map(fn {{city, topic}, count} -> %{city: city, topic: topic, count: count} end)
    |> Enum.sort_by(&{-&1.count, &1.city, &1.topic})
  end

  def get_entry!(id), do: Repo.get!(Entry, id)

  def set_status(%Entry{} = entry, status) do
    entry |> Entry.status_changeset(status) |> Repo.update()
  end

  def delete_entry(%Entry{} = entry), do: Repo.delete(entry)

  @doc "Remove the entry for `token` (the email link). Returns the email, or nil."
  def remove_by_token(token) when is_binary(token) do
    case Repo.get_by(Entry, unsubscribe_token: token) do
      nil ->
        nil

      entry ->
        {:ok, _} = Repo.delete(entry)
        entry.email
    end
  end

  def remove_by_token(_), do: nil

  @doc "Delete entries whose consent is older than the retention window. Returns the count."
  def purge_expired(now \\ DateTime.utc_now()) do
    cutoff = now |> DateTime.add(-@retention_months * 30, :day) |> DateTime.truncate(:second)

    {count, _} = Entry |> where([e], e.consent_given_at < ^cutoff) |> Repo.delete_all()
    count
  end
end
