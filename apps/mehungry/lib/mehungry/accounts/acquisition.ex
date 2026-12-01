defmodule Mehungry.Accounts.Acquisition do
  @moduledoc """
  First-touch marketing attribution — "which ad / campaign brought this user?"

  The web layer (`MehungryWeb.Plugs.CaptureAcquisition`) stashes the first
  tagged landing (UTM labels, ad click ids, landing path, referrer host) in the
  session; at sign-up the registration/OAuth controllers hand it to
  `record_signup/3`, which writes one `user_acquisitions` row. This is the
  server-side source of truth for "sign-ups per campaign": unlike GA4 it does
  not depend on the visitor accepting cookies.

  Privacy: UTM labels, landing path and referrer host are campaign labels, not
  identifiers. Ad click ids are dropped unless the caller passes
  `consent: true` (the visitor accepted cookies), because they can be matched
  back to an ad-platform profile.
  """

  import Ecto.Query, warn: false
  require Logger

  alias Mehungry.Repo
  alias Mehungry.Accounts.{User, UserAcquisition}

  @click_id_fields ~w(gclid gbraid wbraid fbclid)

  @doc """
  Records where `user` came from. `data` is the string-keyed map the capture
  plug stored in the session (may be nil/empty — then only the sign-up method
  is recorded, so every sign-up is counted). Never raises; a failure is logged
  and returns `{:error, changeset}` so sign-up is never blocked by attribution.

  Options: `consent: boolean` — keep ad click ids (default false).
  """
  def record_signup(%User{id: user_id}, method, data, opts \\ []) do
    data = if is_map(data), do: data, else: %{}

    data =
      if Keyword.get(opts, :consent, false),
        do: data,
        else: Map.drop(data, @click_id_fields)

    attrs =
      data
      |> Map.take(Enum.map(UserAcquisition.string_fields(), &to_string/1) ++ ["first_seen_at"])
      |> Map.merge(%{"user_id" => user_id, "signup_method" => to_string(method)})

    %UserAcquisition{}
    |> UserAcquisition.changeset(attrs)
    |> Repo.insert(on_conflict: :nothing, conflict_target: :user_id)
    |> case do
      {:ok, _} = ok ->
        ok

      {:error, changeset} = error ->
        Logger.warning("user acquisition not recorded: #{inspect(changeset.errors)}")
        error
    end
  end

  @doc "The acquisition row for a user, or nil."
  def get_for_user(user_id), do: Repo.get_by(UserAcquisition, user_id: user_id)

  @doc """
  Sign-ups in the last `days` days grouped by source / medium / campaign,
  with how many of them already confirmed their email and how many hold a
  paid (or trialing) subscription. Untagged sign-ups appear as
  `source: nil` ("direct / organic").
  """
  def signups_by_source(days \\ 30) do
    since = DateTime.utc_now() |> DateTime.add(-days * 86_400, :second)

    from(a in UserAcquisition,
      join: u in User,
      on: u.id == a.user_id,
      left_join: s in "user_subscriptions",
      on:
        s.user_id == u.id and s.tier != "free" and
          s.status in ["active", "trialing"],
      where: a.inserted_at >= ^DateTime.to_naive(since),
      group_by: [a.utm_source, a.utm_medium, a.utm_campaign],
      select: %{
        source: a.utm_source,
        medium: a.utm_medium,
        campaign: a.utm_campaign,
        signups: count(a.id, :distinct),
        confirmed:
          fragment("count(distinct ?) filter (where ? is not null)", u.id, u.confirmed_at),
        subscribed: fragment("count(distinct ?) filter (where ? is not null)", u.id, s.id)
      },
      order_by: [desc: count(a.id, :distinct)]
    )
    |> Repo.all()
  end
end
