defmodule MehungryWeb.PracticeLabels do
  @moduledoc """
  Display labels for the practice details on a nutritionist's profile (P2-07):
  specialties (the waitlist's topic vocabulary, so they reuse
  `MehungryWeb.PublicNutritionistLive.WaitlistForm.topic_label/1`), consultation
  languages, in-person / online, and the public register lookup a client can use
  to check a registration number. Shared by the profile editor, the public
  profile, the directory card and filters.
  """
  use Gettext, backend: MehungryWeb.Gettext

  alias MehungryWeb.PublicNutritionistLive.WaitlistForm

  @doc "Label for a specialty (a waitlist topic)."
  def specialty_label(topic), do: WaitlistForm.topic_label(topic)

  # Endonyms: each language is named in itself, which is how people look for
  # "a nutritionist who speaks Deutsch", and needs no translation.
  @language_names %{
    "el" => "Ελληνικά",
    "en" => "English",
    "de" => "Deutsch",
    "fr" => "Français",
    "it" => "Italiano",
    "es" => "Español",
    "ru" => "Русский",
    "bg" => "Български",
    "ro" => "Română",
    "sq" => "Shqip",
    "uk" => "Українська",
    "ar" => "العربية",
    "tr" => "Türkçe",
    "nl" => "Nederlands",
    "pl" => "Polski",
    "pt" => "Português"
  }

  @doc "A language code's own name (\"el\" → \"Ελληνικά\")."
  def language_label(code), do: Map.get(@language_names, code, code)

  @doc "\"In person\" / \"Online\" / both, or nil when neither is set."
  def modality_label(%{consults_in_person: in_person, consults_online: online}) do
    case {in_person == true, online == true} do
      {true, true} -> gettext("In person and online")
      {true, false} -> gettext("In person")
      {false, true} -> gettext("Online")
      {false, false} -> nil
    end
  end

  def modality_label(_), do: nil

  @doc "Directory filter options for the consultation mode."
  def mode_options, do: [{gettext("In person"), "in_person"}, {gettext("Online"), "online"}]

  # Public registers with a lookup page a client can search by name or number.
  # Only registers whose lookup we know; others show the number without a link.
  @register_lookups [
    {~r/\bhcpc\b/i, "https://www.hcpc-uk.org/check-the-register/"}
  ]

  @doc "The public lookup page for a register (by its name), or nil."
  def register_lookup_url(body) when is_binary(body) do
    Enum.find_value(@register_lookups, fn {pattern, url} ->
      if Regex.match?(pattern, body), do: url
    end)
  end

  def register_lookup_url(_), do: nil
end
