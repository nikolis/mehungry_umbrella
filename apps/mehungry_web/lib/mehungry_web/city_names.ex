defmodule MehungryWeb.CityNames do
  @moduledoc """
  A city as the page's language writes it (worklist 6-G): the Greek directory
  said "Rethymno". A nutritionist types their city freely, in either script, so
  the main Greek cities are known in both and shown in the locale's; any other
  city is shown as typed. Display only: filters and links keep the stored value.
  """

  # {English, Greek}
  @cities [
    {"Athens", "Αθήνα"},
    {"Thessaloniki", "Θεσσαλονίκη"},
    {"Patras", "Πάτρα"},
    {"Heraklion", "Ηράκλειο"},
    {"Larissa", "Λάρισα"},
    {"Volos", "Βόλος"},
    {"Ioannina", "Ιωάννινα"},
    {"Chania", "Χανιά"},
    {"Rethymno", "Ρέθυμνο"},
    {"Agios Nikolaos", "Άγιος Νικόλαος"},
    {"Kalamata", "Καλαμάτα"},
    {"Kavala", "Καβάλα"},
    {"Serres", "Σέρρες"},
    {"Chalkida", "Χαλκίδα"},
    {"Lamia", "Λαμία"},
    {"Kozani", "Κοζάνη"},
    {"Alexandroupoli", "Αλεξανδρούπολη"},
    {"Corfu", "Κέρκυρα"},
    {"Rhodes", "Ρόδος"},
    {"Tripoli", "Τρίπολη"},
    {"Katerini", "Κατερίνη"},
    {"Trikala", "Τρίκαλα"},
    {"Karditsa", "Καρδίτσα"},
    {"Agrinio", "Αγρίνιο"},
    {"Xanthi", "Ξάνθη"},
    {"Komotini", "Κομοτηνή"},
    {"Drama", "Δράμα"},
    {"Veria", "Βέροια"},
    {"Piraeus", "Πειραιάς"},
    {"Glyfada", "Γλυφάδα"},
    {"Marousi", "Μαρούσι"},
    {"Kifisia", "Κηφισιά"},
    {"Peristeri", "Περιστέρι"},
    {"Nafplio", "Ναύπλιο"},
    {"Mytilene", "Μυτιλήνη"},
    {"Chios", "Χίος"},
    {"Syros", "Σύρος"},
    {"Nicosia", "Λευκωσία"},
    {"Limassol", "Λεμεσός"},
    {"Larnaca", "Λάρνακα"},
    {"Paphos", "Πάφος"}
  ]

  # Other ways the same city is written in Latin letters.
  @aliases %{
    "athina" => "Athens",
    "iraklio" => "Heraklion",
    "iraklion" => "Heraklion",
    "irakleio" => "Heraklion",
    "larisa" => "Larissa",
    "rethimno" => "Rethymno",
    "rethymnon" => "Rethymno",
    "kerkyra" => "Corfu",
    "kerkira" => "Corfu",
    "rodos" => "Rhodes",
    "chalkis" => "Chalkida",
    "halkida" => "Chalkida",
    "veroia" => "Veria",
    "pireas" => "Piraeus",
    "kifissia" => "Kifisia",
    "maroussi" => "Marousi",
    "patra" => "Patras",
    "lefkosia" => "Nicosia",
    "lemesos" => "Limassol"
  }

  @by_key (for {en, el} <- @cities, key <- [en, el], into: %{} do
             {key |> String.downcase() |> Mehungry.Food.Allergens.strip_accents(), {en, el}}
           end)

  @doc "`city` in `locale` (\"el\" → Greek, else English); unknown cities as typed."
  def localize(nil, _locale), do: nil

  def localize(city, locale) when is_binary(city) do
    key = city |> String.trim() |> String.downcase() |> Mehungry.Food.Allergens.strip_accents()
    key = with en when is_binary(en) <- @aliases[key], do: String.downcase(en), else: (_ -> key)

    case @by_key[key] do
      {_en, el} when locale == "el" -> el
      {en, _el} -> en
      nil -> city
    end
  end

  @doc "`localize/2` in the current Gettext locale."
  def localize(city), do: localize(city, Gettext.get_locale(MehungryWeb.Gettext))
end
