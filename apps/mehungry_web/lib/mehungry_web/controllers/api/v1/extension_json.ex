defmodule MehungryWeb.Api.V1.ExtensionJSON do
  @moduledoc "Serializers for the research browser extension (`/api/v1/extension`, spec §22)."

  import MehungryWeb.Api.V1.JSON.Helpers, only: [utc: 1]

  alias Mehungry.Professionals.ResearchNotes

  def account(user), do: %{name: user.name || user.email}

  @doc "A paper in the registry, with whether this nutritionist saved it."
  def paper(nil, _saved?), do: nil

  def paper(study, saved?) do
    %{
      study_id: study.id,
      pmid: study.pmid,
      doi: study.doi,
      title: study.title,
      journal: study.journal,
      publication_date: study.publication_date,
      authors: study.authors || [],
      saved: saved?,
      app_url: MehungryWeb.Endpoint.url() <> "/nutritionist/research/papers/#{study.id}"
    }
  end

  @doc """
  One of the nutritionist's notes. `quote` is the marked passage; `prefix` /
  `suffix` are the text around it on the page it was marked on (`page_url`),
  present only for notes made with the extension.
  """
  def note(note) do
    details = note.details || %{}

    %{
      id: note.id,
      kind: note.kind,
      body: note.body,
      quote: note.quoted_text,
      prefix: details["prefix"],
      suffix: details["suffix"],
      page_url: ResearchNotes.page_url(note),
      inserted_at: utc(note.inserted_at)
    }
  end
end
