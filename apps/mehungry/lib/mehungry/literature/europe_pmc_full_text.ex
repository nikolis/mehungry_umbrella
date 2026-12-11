defmodule Mehungry.Literature.EuropePmcFullText do
  @moduledoc """
  Full text of a saved paper, fetched from Europe PMC — **only when its licence
  allows reuse** (CC0 / CC BY / CC BY-SA, `Mehungry.Literature.License.reusable?/1`).

  Every other paper keeps just its PubMed record (title, authors, journal,
  abstract) and a link; nothing of its full text is fetched or stored.

  The JATS XML is turned into the `sections` shape the nutritionist reader already
  renders (`StudyFullText.sections`: `section_id`, `index`, `title`, `start_char`,
  `end_char`, `paragraphs: [%{paragraph_id, start_char, end_char, text}]`, offsets
  into `body`), so the same reader, anchors and highlight-to-note work.

  Provenance: the PMCID comes from Europe PMC's own lookup of the paper's PMID, so
  the text is the cited paper's own (not an `elink` neighbour) and the row is
  stored `integrity_status: "verified"`.
  """

  require Logger

  import Ecto.Query, warn: false

  alias Mehungry.Repo
  alias Mehungry.Literature.{FullTextIntegrity, License, ScientificStudy, StudyFullText}

  @paragraph_sep "\n\n"

  @type access :: %{
          license: String.t(),
          allowed?: boolean(),
          full_text?: boolean(),
          pmcid: String.t() | nil,
          checked?: boolean()
        }

  @doc """
  What the nutritionist may see of a paper. A stored, displayable full text answers
  without a network call; otherwise Europe PMC is asked for the paper's licence.
  `checked?: false` means the licence lookup failed (treated as not allowed).
  """
  @spec access(ScientificStudy.t()) :: access()
  def access(%ScientificStudy{} = study) do
    case displayable(study.id) do
      %StudyFullText{} = ft ->
        %{license: ft.license, allowed?: true, full_text?: true, pmcid: ft.pmcid, checked?: true}

      nil ->
        v = FullTextIntegrity.verify(study.pmid)

        %{
          license: v.license,
          allowed?: allowed?(v),
          full_text?: false,
          pmcid: v.pmcid,
          checked?: v.found?
        }
    end
  end

  @doc """
  Make sure a reusable paper's full text is stored. Idempotent.

    * `{:ok, %StudyFullText{}}` — stored (now or before) and displayable;
    * `{:not_allowed, license}` — the licence does not allow reuse; nothing stored;
    * `{:error, reason}` — Europe PMC could not be reached, or had no body.

  A displayable, verified row that is already there (e.g. from the older
  pipeline) is never overwritten.
  """
  @spec ensure(ScientificStudy.t()) ::
          {:ok, %StudyFullText{}} | {:not_allowed, String.t()} | {:error, term()}
  def ensure(%ScientificStudy{} = study) do
    case displayable(study.id) do
      %StudyFullText{} = ft -> {:ok, ft}
      nil -> fetch_and_store(study)
    end
  end

  defp fetch_and_store(%ScientificStudy{pmid: pmid} = study) when is_integer(pmid) do
    v = FullTextIntegrity.verify(pmid)

    cond do
      not v.found? ->
        {:error, :unavailable}

      not allowed?(v) ->
        {:not_allowed, v.license}

      true ->
        with {:ok, xml} <- client_fetch(v.pmcid),
             %{sections: [_ | _]} = parsed <- parse(xml) do
          # The article's own licence statement wins when it names a CC licence;
          # if that one does not allow reuse, nothing is stored.
          license = if cc?(parsed.license), do: parsed.license, else: v.license

          if License.reusable?(license) do
            store(study, v.pmcid, license, parsed)
          else
            {:not_allowed, license}
          end
        else
          %{sections: []} -> {:error, :no_body}
          {:error, reason} -> {:error, reason}
        end
    end
  end

  defp fetch_and_store(_study), do: {:error, :no_pmid}

  defp allowed?(v), do: v.oa? and License.reusable?(v.license) and is_binary(v.pmcid)

  defp cc?(license), do: license not in ["unknown", "other", nil]

  defp client_fetch(pmcid) do
    client = FullTextIntegrity.client()

    if function_exported?(client, :full_text_xml, 1) do
      client.full_text_xml(pmcid)
    else
      {:error, :unsupported}
    end
  end

  defp store(study, pmcid, license, parsed) do
    attrs = %{
      study_id: study.id,
      pmcid: pmcid,
      source: "europepmc",
      body: parsed.body,
      sections: parsed.sections,
      retrieved_at: DateTime.truncate(DateTime.utc_now(), :second),
      license: license,
      license_url: parsed.license_url,
      full_text_displayable: true,
      integrity_status: "verified"
    }

    (Repo.get_by(StudyFullText, study_id: study.id) || %StudyFullText{})
    |> StudyFullText.changeset(attrs)
    |> Repo.insert_or_update()
  end

  defp displayable(study_id) do
    Repo.one(
      from(ft in StudyFullText,
        where:
          ft.study_id == ^study_id and ft.full_text_displayable == true and
            ft.integrity_status == "verified" and
            fragment("jsonb_array_length(?) > 0", ft.sections)
      )
    )
  end

  # ── JATS → reader sections ──────────────────────────────────────────────────

  @doc """
  Parse a JATS article into `%{body, sections, license, license_url}`. The
  abstract becomes the first section; every `<sec>` (nested ones flattened in
  reading order) becomes a section of its own direct paragraphs and list items.
  """
  @spec parse(String.t()) :: %{
          body: String.t(),
          sections: [map()],
          license: String.t(),
          license_url: String.t() | nil
        }
  def parse(xml) when is_binary(xml) do
    tree =
      xml
      |> String.replace(~r/<\?xml[^>]*\?>/i, "")
      |> String.replace(~r/<!DOCTYPE[^>]*>/i, "")
      |> Floki.parse_document!()

    raw_sections = abstract_sections(tree) ++ body_sections(tree)
    {license, license_url} = license_of(tree)

    {sections, body} = with_offsets(raw_sections)
    %{body: body, sections: sections, license: license, license_url: license_url}
  rescue
    error ->
      Logger.warning("[EuropePmcFullText] could not parse JATS: #{inspect(error)}")
      %{body: "", sections: [], license: "unknown", license_url: nil}
  end

  defp abstract_sections(tree) do
    tree
    |> Floki.find("article-meta > abstract")
    |> Enum.reject(&(Floki.attribute(&1, "abstract-type") != []))
    |> Enum.take(1)
    |> Enum.flat_map(fn {_, _, children} = abstract ->
      direct = paragraphs_of(children)
      nested = children |> elements("sec") |> Enum.flat_map(&flatten_sec(&1, 2))

      if direct == [] and nested == [] do
        [
          %{
            title: "Abstract",
            level: 1,
            paragraphs: abstract |> Floki.text() |> clean() |> List.wrap()
          }
        ]
      else
        [%{title: "Abstract", level: 1, paragraphs: direct} | nested]
      end
    end)
  end

  defp body_sections(tree) do
    case Floki.find(tree, "body") do
      [{_, _, children} | _] ->
        loose = paragraphs_of(children)
        secs = children |> elements("sec") |> Enum.flat_map(&flatten_sec/1)
        if loose == [], do: secs, else: [%{title: nil, level: 1, paragraphs: loose} | secs]

      _ ->
        []
    end
  end

  # A <sec> and its nested <sec>s, in reading order, each with its own text.
  defp flatten_sec(sec, level \\ 1)

  defp flatten_sec({"sec", _attrs, children}, level) do
    title =
      case elements(children, "title") do
        [t | _] -> t |> Floki.text() |> clean()
        [] -> nil
      end

    nested = children |> elements("sec") |> Enum.flat_map(&flatten_sec(&1, level + 1))
    [%{title: title, level: level, paragraphs: paragraphs_of(children)} | nested]
  end

  defp paragraphs_of(children) do
    Enum.flat_map(children, fn
      {"p", _, _} = p ->
        p |> Floki.text() |> clean() |> List.wrap()

      {"list", _, items} ->
        items
        |> elements("list-item")
        |> Enum.map(&("• " <> clean(Floki.text(&1))))

      {"disp-quote", _, _} = q ->
        q |> Floki.text() |> clean() |> List.wrap()

      _ ->
        []
    end)
    |> Enum.reject(&(&1 in ["", "• "]))
  end

  defp elements(children, tag) do
    Enum.filter(children, &match?({^tag, _, _}, &1))
  end

  defp clean(text), do: text |> String.replace(~r/\s+/u, " ") |> String.trim()

  # Assign ids + absolute offsets into the joined body text.
  defp with_offsets(raw_sections) do
    # A heading with only subsections under it ("Methods") is kept as a heading.
    raw_sections = Enum.reject(raw_sections, &(&1.paragraphs == [] and &1.title in [nil, ""]))

    {sections, {_cursor, _pcount, texts}} =
      raw_sections
      |> Enum.with_index()
      |> Enum.map_reduce({0, 0, []}, fn {sec, index}, {cursor, pcount, texts} ->
        {paragraphs, {cursor2, pcount2, texts2}} =
          Enum.map_reduce(sec.paragraphs, {cursor, pcount, texts}, fn text, {c, n, acc} ->
            c = if acc == [], do: c, else: c + String.length(@paragraph_sep)
            stop = c + String.length(text)

            {%{
               "paragraph_id" => "p#{n + 1}",
               "start_char" => c,
               "end_char" => stop,
               "text" => text
             }, {stop, n + 1, [text | acc]}}
          end)

        section = %{
          "section_id" => "s#{index + 1}",
          "index" => index,
          "title" => sec.title,
          "level" => sec.level,
          "start_char" =>
            case paragraphs do
              [first | _] -> first["start_char"]
              [] -> cursor
            end,
          "end_char" => cursor2,
          "paragraphs" => paragraphs
        }

        {section, {cursor2, pcount2, texts2}}
      end)

    {sections, texts |> Enum.reverse() |> Enum.join(@paragraph_sep)}
  end

  # The article's licence: the CC deed URL (xlink:href or <ali:license_ref>), else
  # the license-type attribute, else the licence wording.
  defp license_of(tree) do
    licenses = find_tag(tree, "license")
    refs = find_tag(tree, "ali:license_ref")

    hrefs =
      Enum.flat_map(licenses, &Floki.attribute(&1, "xlink:href")) ++
        Enum.map(refs, &clean(Floki.text(&1)))

    candidates =
      hrefs ++
        Enum.flat_map(licenses, &Floki.attribute(&1, "license-type")) ++
        Enum.map(licenses, &clean(Floki.text(&1)))

    normalized = Enum.map(candidates, &License.normalize/1)

    license =
      Enum.find(normalized, &cc?/1) ||
        if(candidates == [], do: "unknown", else: "other")

    url = Enum.find(hrefs, &String.contains?(&1, "creativecommons.org"))
    {license, url}
  end

  # Floki selectors read "ali:license_ref" as a pseudo-class, so walk the tree.
  defp find_tag(nodes, tag) when is_list(nodes), do: Enum.flat_map(nodes, &find_tag(&1, tag))

  defp find_tag({name, _attrs, children} = node, tag) do
    own = if name == tag, do: [node], else: []
    own ++ find_tag(children, tag)
  end

  defp find_tag(_other, _tag), do: []
end
