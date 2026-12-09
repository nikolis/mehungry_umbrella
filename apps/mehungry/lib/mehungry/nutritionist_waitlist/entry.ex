defmodule Mehungry.NutritionistWaitlist.Entry do
  @moduledoc """
  One person asking to be matched with a nutritionist — what they want help
  with (a fixed, deliberately broad `topics` vocabulary, not diagnoses), where
  (a `city` and/or `online_ok`), and the explicit consent they gave for us to
  store that (`consent_version` + `consent_given_at`; `topics` is GDPR Art. 9
  health data). `unsubscribe_token` backs the one-click removal link.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Mehungry.Accounts.User

  # PCOS added in 5-I (a common reason to see a dietitian).
  @topics ~w(weight blood_sugar pcos cholesterol_heart digestion kidney pregnancy
             food_allergies sports healthy_eating other)
  @statuses ~w(waiting contacted matched)
  @locales ~w(en el)
  @sources ~w(directory food_page)

  @doc "The selectable topics, in display order."
  def topics, do: @topics

  @doc "Lifecycle statuses: `waiting` → `contacted` → `matched`."
  def statuses, do: @statuses

  schema "nutritionist_waitlist_entries" do
    field :email, :string
    field :canonical_email, :string
    field :unsubscribe_token, :string
    field :city, :string
    field :online_ok, :boolean, default: false
    field :locale, :string, default: "en"
    field :topics, {:array, :string}, default: []
    field :note, :string
    field :consent, :boolean, virtual: true
    field :consent_version, :string
    field :consent_given_at, :utc_datetime
    field :source, :string
    field :status, :string, default: "waiting"
    field :contacted_at, :utc_datetime

    timestamps()
  end

  @doc """
  The public join form. Consent must be ticked; it is stamped with
  `consent_version` (passed in by the context) and the current time.
  """
  def join_changeset(entry, attrs, consent_version) do
    entry
    |> cast(attrs, [:email, :city, :online_ok, :locale, :topics, :note, :consent, :source])
    |> update_change(:email, &String.trim/1)
    |> update_change(:city, &blank_to_nil/1)
    |> update_change(:note, &blank_to_nil/1)
    |> clean_topics()
    |> validate_required([:email])
    |> validate_format(:email, ~r/^[^\s]+@[^\s]+$/, message: "must be a valid email")
    |> validate_length(:email, max: 160)
    |> validate_length(:city, max: 80)
    |> validate_length(:note, max: 500)
    |> validate_subset(:topics, @topics)
    |> validate_some_topic()
    |> validate_inclusion(:locale, @locales)
    |> validate_inclusion(:source, @sources)
    |> validate_city_or_online()
    |> validate_acceptance(:consent, message: "is needed so we can store your request")
    |> put_consent(consent_version)
    |> put_canonical_email()
    |> put_unsubscribe_token()
    |> unique_constraint(:canonical_email)
    |> unique_constraint(:unsubscribe_token)
  end

  @doc "Admin status change (`contacted` stamps `contacted_at` once)."
  def status_changeset(entry, status) do
    entry
    |> change(status: status)
    |> validate_inclusion(:status, @statuses)
    |> then(fn cs ->
      if status == "contacted" and is_nil(entry.contacted_at),
        do: put_change(cs, :contacted_at, DateTime.utc_now(:second)),
        else: cs
    end)
  end

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  # The checkbox group sends a hidden "" so the key is always present.
  defp clean_topics(changeset) do
    case get_change(changeset, :topics) do
      nil ->
        changeset

      list ->
        put_change(changeset, :topics, list |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq())
    end
  end

  # Not validate_length: cleaning [""] to [] equals the [] default, so there is
  # no change for it to see. Check the field value instead.
  defp validate_some_topic(changeset) do
    if get_field(changeset, :topics) in [nil, []],
      do: add_error(changeset, :topics, "pick at least one"),
      else: changeset
  end

  defp validate_city_or_online(changeset) do
    if get_field(changeset, :city) in [nil, ""] and get_field(changeset, :online_ok) != true do
      add_error(changeset, :city, "tell us your city, or tick “online is fine”")
    else
      changeset
    end
  end

  defp put_consent(changeset, version) do
    if get_change(changeset, :consent) == true do
      changeset
      |> put_change(:consent_version, version)
      |> put_change(:consent_given_at, DateTime.utc_now(:second))
    else
      changeset
    end
  end

  defp put_canonical_email(changeset) do
    case get_field(changeset, :email) do
      email when is_binary(email) ->
        put_change(changeset, :canonical_email, User.canonical_email(email))

      _ ->
        changeset
    end
  end

  defp put_unsubscribe_token(changeset) do
    if get_field(changeset, :unsubscribe_token) do
      changeset
    else
      token = :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)
      put_change(changeset, :unsubscribe_token, token)
    end
  end
end
