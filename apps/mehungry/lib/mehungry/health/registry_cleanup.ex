defmodule Mehungry.Health.RegistryCleanup do
  @moduledoc """
  One-off, idempotent tidy-up of the condition registry (worklist P2-06), run by
  hand (`run(dry_run: false)`) once per environment:

    1. **Merge duplicates** into their canonical name: every row that references
       an alias (client links, advice, mined facts, research notes, identifiers…)
       is moved to the canonical condition, then the alias is deleted. When only an
       alias exists, it is renamed to the canonical name instead.
    2. **Fix casing**: categories (`renal` → `Renal`, `gastrointestinal` →
       `Digestive`…) and names that start in lower case ("chronic inflammation").
    3. **Delete test rows** left by end-to-end runs ("Worker E2E 4294"), with the
       rows that reference them.
    4. **Re-seed** from the bundled catalogue (`ConditionSeeder.seed/1`), which
       carries the ICD-10 codes and the canonical names/synonyms.

  References are found from the database's own foreign keys, so a table added
  later is covered without editing this module. Where moving a reference would
  break a unique index (the client is already linked to the canonical
  condition), the duplicate reference is dropped instead.

  `run/1` defaults to a dry run that only reports what it would do.
  """

  import Ecto.Query

  alias Mehungry.Repo
  alias Mehungry.Health.{Condition, ConditionSeeder}

  # canonical name => aliases folded into it
  @merges [
    {"Irritable Bowel Syndrome", ["IBS"]},
    {"Kidney Stones", ["Renal Calculi"]}
  ]

  @category_fixes %{
    "renal" => "Renal",
    "gastrointestinal" => "Digestive",
    "bowel" => "Digestive",
    "immune" => "Immune"
  }

  @test_name ~r/^(worker e2e|e2e |test condition|zz test)/i

  @doc """
  Runs the tidy-up. Options: `dry_run: true` (default) reports without writing;
  `seed: false` skips the re-seed. Returns a report map.
  """
  def run(opts \\ []) do
    dry_run = Keyword.get(opts, :dry_run, true)

    report = %{
      merges: planned_merges(),
      category_fixes: planned_category_fixes(),
      name_fixes: Enum.map(lowercase_names(), &{&1.name, capitalize(&1.name)}),
      test_rows: test_rows() |> Enum.map(&{&1.id, &1.name})
    }

    if dry_run do
      Map.put(report, :dry_run, true)
    else
      {:ok, _} =
        Repo.transaction(fn ->
          Enum.each(@merges, fn {canonical, aliases} -> fold(canonical, aliases) end)
          fix_categories()
          fix_names()
          Enum.each(test_rows(), &delete_with_references(&1.id))
        end)

      seeded = if Keyword.get(opts, :seed, true), do: ConditionSeeder.seed(), else: :skipped
      Map.merge(report, %{dry_run: false, seeded: seeded})
    end
  end

  @doc """
  Moves every reference from condition `from_id` to `into_id` and deletes
  `from_id`. Duplicate references (a unique index would clash) are dropped.
  """
  def merge(from_id, into_id) when from_id != into_id do
    for {table, column} <- referencing_columns() do
      for others <- unique_sets(table, column) do
        drop_clashing(table, column, others, from_id, into_id)
      end

      Repo.query!(~s(UPDATE "#{table}" SET "#{column}" = $1 WHERE "#{column}" = $2), [
        into_id,
        from_id
      ])
    end

    Repo.delete_all(from(c in Condition, where: c.id == ^from_id))
    :ok
  end

  # ── steps ────────────────────────────────────────────────────────────────────

  defp planned_merges do
    for {canonical, aliases} <- @merges do
      %{canonical: canonical, present: Enum.filter([canonical | aliases], &by_name/1)}
    end
  end

  defp fold(canonical, aliases) do
    present = Enum.flat_map(aliases, &List.wrap(by_name(&1)))

    case {by_name(canonical), present} do
      {_, []} ->
        :ok

      {nil, [first | rest]} ->
        first |> Ecto.Changeset.change(name: canonical) |> Repo.update!()
        Enum.each(rest, &merge(&1.id, first.id))

      {%Condition{id: into_id}, aliases} ->
        Enum.each(aliases, &merge(&1.id, into_id))
    end
  end

  defp planned_category_fixes do
    from(c in Condition,
      where: c.category in ^Map.keys(@category_fixes),
      select: {c.name, c.category}
    )
    |> Repo.all()
  end

  defp fix_categories do
    for {from_cat, to_cat} <- @category_fixes do
      from(c in Condition, where: c.category == ^from_cat)
      |> Repo.update_all(set: [category: to_cat])
    end
  end

  defp lowercase_names do
    Condition
    |> Repo.all()
    |> Enum.filter(
      &((&1.name && &1.name =~ ~r/^\p{Ll}/u) and not Regex.match?(@test_name, &1.name))
    )
  end

  # Upper-case the first letter only ("chronic inflammation" → "Chronic inflammation").
  defp capitalize(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest

  defp fix_names do
    for condition <- lowercase_names() do
      name = capitalize(condition.name)

      # A properly cased twin already exists: fold this one into it.
      case by_name(name) do
        nil -> condition |> Ecto.Changeset.change(name: name) |> Repo.update!()
        twin -> merge(condition.id, twin.id)
      end
    end
  end

  defp test_rows do
    Condition
    |> Repo.all()
    |> Enum.filter(&Regex.match?(@test_name, &1.name || ""))
  end

  defp delete_with_references(id) do
    for {table, column} <- referencing_columns() do
      Repo.query!(~s(DELETE FROM "#{table}" WHERE "#{column}" = $1), [id])
    end

    Repo.delete_all(from(c in Condition, where: c.id == ^id))
  end

  defp by_name(name), do: Repo.get_by(Condition, name: name)

  # ── foreign keys and unique indexes, read from the catalog ──────────────────

  # Every {table, column} with a foreign key to conditions.id.
  defp referencing_columns do
    Repo.query!("""
    SELECT cl.relname, att.attname
    FROM pg_constraint con
    JOIN pg_class cl ON cl.oid = con.conrelid
    JOIN pg_attribute att ON att.attrelid = con.conrelid AND att.attnum = ANY (con.conkey)
    WHERE con.contype = 'f' AND con.confrelid = 'conditions'::regclass
    """).rows
    |> Enum.map(fn [table, column] -> {table, column} end)
    |> Enum.uniq()
  end

  # For each unique index on `table` that includes `column`: the other columns
  # of that index (possibly none).
  defp unique_sets(table, column) do
    Repo.query!(
      """
      SELECT array_agg(a.attname::text)
      FROM pg_index i
      JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey)
      WHERE i.indrelid = $1::text::regclass AND i.indisunique AND NOT i.indisprimary
      GROUP BY i.indexrelid
      """,
      [table]
    ).rows
    |> Enum.map(fn [cols] -> cols end)
    |> Enum.filter(&(column in &1))
    |> Enum.map(&List.delete(&1, column))
  end

  # Delete `from` rows that would duplicate an existing `into` row on this index.
  defp drop_clashing(table, column, others, from_id, into_id) do
    same = Enum.map_join(others, "", &~s( AND a."#{&1}" IS NOT DISTINCT FROM b."#{&1}"))

    Repo.query!(
      ~s(DELETE FROM "#{table}" a USING "#{table}" b WHERE a."#{column}" = $1 AND b."#{column}" = $2#{same}),
      [from_id, into_id]
    )
  end
end
