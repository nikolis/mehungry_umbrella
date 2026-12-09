# :ai_eval tests call the live Anthropic API (cost + key). Excluded by default;
# run with `mix test --only ai_eval`.
ExUnit.start(exclude: [:ai_eval])
# Base languages every recipe and translation row points at (6-L). Some tests
# assumed them; they existed only because an earlier test happened to commit
# them, so a fresh per-checkout test database failed those tests by run order.
now = NaiveDateTime.utc_now(:second)

# `unboxed_run`: in an umbrella run the other app's helper may already have put
# the repo in manual sandbox mode.
Ecto.Adapters.SQL.Sandbox.unboxed_run(Mehungry.Repo, fn ->
  Mehungry.Repo.insert_all(
    "languages",
    for(name <- ~w(En Gr), do: %{name: name, inserted_at: now, updated_at: now}),
    on_conflict: :nothing
  )
end)

Ecto.Adapters.SQL.Sandbox.mode(Mehungry.Repo, :manual)
