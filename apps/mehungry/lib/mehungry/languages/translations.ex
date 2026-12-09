defmodule Mehungry.Languages.Translations do
  @moduledoc """
  Generic, descriptor-driven read/write operations over any `*_translation`
  table. Given a `Mehungry.Languages.TranslationRegistry` descriptor it can list
  base rows paired with their translation for a locale, upsert a translation
  (ISO write code, `status`/verification stamped), and flip a draft to verified —
  without any per-resource code. Powers the professional translation hub.
  """

  import Ecto.Query, warn: false

  alias Mehungry.Repo
  alias Mehungry.Languages
  alias Mehungry.Languages.Locale

  @default_limit 50

  @doc """
  The locales this resource can be translated *into*.

  For a resource whose base rows are all in the source language (the default),
  that's every locale but the source. For a `:source_language_field` resource
  (recipes) the base rows can be in any locale, so every locale is a valid
  target — a Greek recipe is translated into English and vice-versa.
  """
  def target_locales(descriptor) do
    if descriptor[:source_language_field], do: Locale.locales(), else: Locale.targets()
  end

  @doc "Total number of base rows for a resource."
  def count_total(descriptor), do: Repo.aggregate(descriptor.base_schema, :count)

  @doc """
  List `%{base: base_row, translation: translation | nil}` pairs for a locale.

  Options: `:filter` (`:all` | `:missing` | `:ai_draft` | `:verified`),
  `:limit`, `:offset`.
  """
  def list_items(descriptor, locale, opts \\ []) do
    codes = Locale.data_codes(locale)
    filter = Keyword.get(opts, :filter, :all)
    limit = Keyword.get(opts, :limit, @default_limit)
    offset = Keyword.get(opts, :offset, 0)

    bases =
      descriptor
      |> base_query(codes, filter)
      |> order_by([b], asc: b.id)
      |> limit(^limit)
      |> offset(^offset)
      |> Repo.all()

    ids = Enum.map(bases, & &1.id)
    tmap = translations_map(descriptor, codes, ids)

    Enum.map(bases, fn base -> %{base: base, translation: Map.get(tmap, base.id)} end)
  end

  @doc "Count base rows matching a filter (for pagination)."
  def count_items(descriptor, locale, filter) do
    codes = Locale.data_codes(locale)

    descriptor
    |> base_query(codes, filter)
    |> Repo.aggregate(:count)
  end

  @doc """
  All base-row ids that still lack a translation for a locale. `:limit` caps the
  result (used to bound a bulk AI-translate run).
  """
  def missing_ids(descriptor, locale, opts \\ []) do
    codes = Locale.data_codes(locale)

    query =
      descriptor
      |> base_query(codes, :missing)
      |> select([b], b.id)

    query =
      case Keyword.get(opts, :limit) do
        nil -> query
        limit -> limit(query, ^limit)
      end

    query =
      case Keyword.get(opts, :ids) do
        nil -> query
        ids -> where(query, [b], b.id in ^ids)
      end

    Repo.all(query)
  end

  @doc """
  Queues AI-draft translations into `locale` for those of `ids` (rows of the
  registry resource `key`, e.g. `"ingredients"`, `"recipes"`) that have none yet
  — so the foods on a plan a nutritionist prints or shows in Greek reach the
  translation hub first (worklist 5-C). Drafts still wait for an admin to verify
  them there. A no-op for the source locale or when nothing is missing; a page
  opened twice before the job runs doesn't queue it twice.
  """
  def request_missing(key, locale, ids) when is_list(ids) do
    descriptor = Mehungry.Languages.TranslationRegistry.get(key)

    missing =
      if descriptor && ids != [] && locale not in [nil, "en"],
        do: missing_ids(descriptor, locale, ids: Enum.uniq(ids)),
        else: []

    jobs =
      missing
      |> Enum.sort()
      |> Enum.chunk_every(25)
      |> Enum.map(fn chunk ->
        %{resource: key, language: locale, ids: chunk}
        # At most once an hour per chunk — finished jobs count too, because the
        # worker completes even when a row fails to translate, and a row that
        # always fails would otherwise be re-sent on every week opened. Lower
        # priority than a nutritionist's own AI draft on the shared queue.
        |> Mehungry.ObanWorkers.ResourceTranslationWorker.new(
          priority: 5,
          unique: [
            period: 3600,
            states: [:available, :scheduled, :executing, :retryable, :completed]
          ]
        )
        |> Oban.insert()
      end)

    {:ok, Enum.count(jobs, &match?({:ok, %{conflict?: false}}, &1))}
  end

  @doc "Load a single base row (no translation) — e.g. to read its source language."
  def get_base(descriptor, base_id), do: Repo.get(descriptor.base_schema, base_id)

  @doc "Load a single base row and its preferred translation for a locale."
  def get_pair(descriptor, base_id, locale) do
    codes = Locale.data_codes(locale)
    base = Repo.get(descriptor.base_schema, base_id)
    translation = base && preferred_translation(descriptor, codes, base_id)
    %{base: base, translation: translation}
  end

  @doc """
  Upsert the translation for `(base_id, locale)`.

  `field_values` is a map of the descriptor's translatable fields to translated
  text. Options: `:status` (`"verified"` default | `"ai_draft"`) and
  `:verified_by_id`. On `"verified"` the verification audit fields are stamped.
  Writes under the locale's canonical ISO code.
  """
  def upsert(descriptor, base_id, locale, field_values, opts \\ []) do
    status = Keyword.get(opts, :status, "verified")
    write_code = Locale.write_code(locale)
    Languages.ensure_language(write_code)

    attrs =
      field_values
      |> Map.new(fn {k, v} -> {k, v} end)
      |> Map.put(descriptor.fk, base_id)
      |> Map.put(:language_name, write_code)
      |> Map.put(:status, status)
      |> stamp_verification(status, opts)

    struct =
      get_translation(descriptor, base_id, write_code) ||
        struct(descriptor.translation_schema)

    struct
    |> descriptor.translation_schema.changeset(attrs)
    |> Repo.insert_or_update()
  end

  @doc """
  Update the **source-language** base row's translatable fields in place — the
  "edit the original" side of the hub editor.

  `field_values` is a map of the descriptor's `:fields` to new text. Only those
  fields are cast (a targeted `cast/3`, not the base schema's full changeset), so
  a partial edit can't trip unrelated required-field validations on the base row.

  `opts[:steps]`, when given (recipe descriptor only), is a list of step param
  maps — each carrying the existing embed's `"id"` so `cast_embed/3` updates it
  in place rather than replacing the collection.
  """
  def update_base(descriptor, base, field_values, opts \\ []) do
    step_params = Keyword.get(opts, :steps)

    params =
      case step_params do
        nil -> field_values
        steps -> Map.put(field_values, :steps, steps)
      end

    base
    |> Ecto.Changeset.cast(params, descriptor.fields)
    |> maybe_cast_steps(step_params)
    |> Repo.update()
  end

  defp maybe_cast_steps(changeset, nil), do: changeset
  defp maybe_cast_steps(changeset, _steps), do: Ecto.Changeset.cast_embed(changeset, :steps)

  @doc "Mark the existing translation for `(base_id, locale)` verified."
  def verify(descriptor, base_id, locale, opts \\ []) do
    codes = Locale.data_codes(locale)

    case preferred_translation(descriptor, codes, base_id) do
      nil ->
        {:error, :not_found}

      translation ->
        attrs = stamp_verification(%{status: "verified"}, "verified", opts)

        translation
        |> descriptor.translation_schema.changeset(attrs)
        |> Repo.update()
    end
  end

  # ── internals ──────────────────────────────────────────────────────────────

  defp stamp_verification(attrs, "verified", opts) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    attrs
    |> Map.put(:verified_at, now)
    |> Map.put(:verified_by_id, Keyword.get(opts, :verified_by_id))
  end

  defp stamp_verification(attrs, _status, _opts), do: attrs

  defp base_query(descriptor, codes, filter) do
    descriptor
    |> base_query_for(codes, filter)
    |> exclude_same_language(descriptor, codes)
  end

  defp base_query_for(descriptor, _codes, :all), do: from(b in descriptor.base_schema)

  defp base_query_for(descriptor, codes, :missing) do
    sub = translated_ids_query(descriptor, codes, nil)
    from(b in descriptor.base_schema, where: b.id not in subquery(sub))
  end

  defp base_query_for(descriptor, codes, status) when status in [:ai_draft, :verified] do
    sub = translated_ids_query(descriptor, codes, Atom.to_string(status))
    from(b in descriptor.base_schema, where: b.id in subquery(sub))
  end

  # For a `:source_language_field` resource, drop base rows that are already in
  # the target locale — a Greek recipe must never be offered for translation
  # *into* Greek. An untagged/`nil` source is treated as the source locale
  # (English), so legacy recipes still appear under the non-English locales.
  defp exclude_same_language(query, descriptor, codes) do
    case descriptor[:source_language_field] do
      nil ->
        query

      field_name ->
        default = Locale.write_code(Locale.source())

        from(b in query,
          where: fragment("coalesce(?, ?)", field(b, ^field_name), ^default) not in ^codes
        )
    end
  end

  defp translated_ids_query(descriptor, codes, nil) do
    fk = descriptor.fk

    from(t in descriptor.translation_schema,
      where: t.language_name in ^codes,
      select: field(t, ^fk)
    )
  end

  defp translated_ids_query(descriptor, codes, status) do
    fk = descriptor.fk

    from(t in descriptor.translation_schema,
      where: t.language_name in ^codes and t.status == ^status,
      select: field(t, ^fk)
    )
  end

  defp translations_map(_descriptor, _codes, []), do: %{}

  defp translations_map(descriptor, codes, ids) do
    fk = descriptor.fk

    from(t in descriptor.translation_schema,
      where: t.language_name in ^codes and field(t, ^fk) in ^ids
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn t, acc ->
      key = Map.get(t, fk)

      case Map.get(acc, key) do
        nil -> Map.put(acc, key, t)
        existing -> if prefer?(t, existing, codes), do: Map.put(acc, key, t), else: acc
      end
    end)
  end

  # Prefer the row whose code is earlier in `codes` (ISO canonical over legacy).
  defp prefer?(candidate, existing, codes) do
    rank(candidate.language_name, codes) < rank(existing.language_name, codes)
  end

  defp rank(code, codes) do
    Enum.find_index(codes, &(&1 == code)) || length(codes)
  end

  defp preferred_translation(descriptor, codes, base_id) do
    fk = descriptor.fk

    rows =
      from(t in descriptor.translation_schema,
        where: t.language_name in ^codes and field(t, ^fk) == ^base_id
      )
      |> Repo.all()

    case rows do
      [] -> nil
      rows -> Enum.min_by(rows, &rank(&1.language_name, codes))
    end
  end

  defp get_translation(descriptor, base_id, code) do
    Repo.get_by(descriptor.translation_schema, [{descriptor.fk, base_id}, {:language_name, code}])
  end
end
