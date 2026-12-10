defmodule Mehungry.FactMining.QueryTranslation do
  @moduledoc """
  Greek research queries in English (worklist 7-F). The mined findings and the
  papers are English, so "ψευδάργυρος" or "ινοσιτόλη" matched nothing while
  "zinc" and "inositol" did.

  Each Greek word is looked up by stem (so inflected forms match:
  "ψευδαργύρου", "ινοσιτόλης") in a curated list of nutrition-research terms —
  nutrients, supplements, compounds, conditions, diets — then in the Greek
  ingredient names (`Food.GreekFoodNames`). Latin words and numbers pass
  through ("βιταμίνη D" → "vitamin D", "ωμέγα 3" → "omega 3"). Deterministic and
  fast: the search runs on every keystroke, so there is no AI call here.
  """

  alias Mehungry.Food.GreekFoodNames

  # {stem, English}. Stems are lower case, without accents, with ς as σ; a word
  # matches the longest stem it starts with.
  @terms [
    # Minerals and vitamins
    {"ψευδαργυρ", "zinc"},
    {"σιδηρ", "iron"},
    {"μαγνησι", "magnesium"},
    {"ασβεστι", "calcium"},
    {"καλι", "potassium"},
    {"νατρι", "sodium"},
    {"αλατ", "salt"},
    {"σεληνι", "selenium"},
    {"ιωδι", "iodine"},
    {"χαλκ", "copper"},
    {"χρωμι", "chromium"},
    {"φωσφορ", "phosphorus"},
    {"μαγγανι", "manganese"},
    {"φυλλικ", "folic"},
    {"φολικ", "folate"},
    {"βιταμιν", "vitamin"},
    {"βιοτιν", "biotin"},
    {"θειαμιν", "thiamine"},
    {"ριβοφλαβιν", "riboflavin"},
    {"νιασιν", "niacin"},
    {"κοβαλαμιν", "cobalamin"},
    {"ασκορβικ", "ascorbic"},
    {"τοκοφερολ", "tocopherol"},
    {"καροτεν", "carotene"},
    # Supplements and compounds
    {"μυοινοσιτολ", "myo-inositol"},
    {"ινοσιτολ", "inositol"},
    {"καρνιτιν", "carnitine"},
    {"κρεατιν", "creatine"},
    {"κουρκουμιν", "curcumin"},
    {"κουρκουμα", "turmeric"},
    {"ωμεγα", "omega"},
    {"λιπαρ", "fatty"},
    {"οξε", "acid"},
    {"οξυ", "acid"},
    {"ινεσ", "fiber"},
    {"ινων", "fiber"},
    {"πρωτειν", "protein"},
    {"υδατανθρακ", "carbohydrate"},
    {"λιπωδ", "fatty"},
    {"λιπ", "fat"},
    {"ζαχαρ", "sugar"},
    {"σακχαρ", "sugar"},
    {"φρουκτοζ", "fructose"},
    {"λακτοζ", "lactose"},
    {"γλουτεν", "gluten"},
    {"καφειν", "caffeine"},
    {"αλκοολ", "alcohol"},
    {"προβιοτικ", "probiotic"},
    {"πρεβιοτικ", "prebiotic"},
    {"πολυφαινολ", "polyphenol"},
    {"φλαβονοειδ", "flavonoid"},
    {"αντιοξειδωτικ", "antioxidant"},
    {"οξειδωτικ", "oxidative"},
    {"στρεσ", "stress"},
    {"μελατονιν", "melatonin"},
    {"κολλαγον", "collagen"},
    {"ελαιολαδ", "olive oil"},
    # Markers and conditions
    {"χοληστερ", "cholesterol"},
    {"τριγλυκεριδ", "triglyceride"},
    {"ινσουλινοαντιστασ", "insulin resistance"},
    {"ινσουλιν", "insulin"},
    {"γλυκοζ", "glucose"},
    {"γλυκαιμ", "glycemic"},
    {"ζαχαροδιαβητ", "diabetes"},
    {"διαβητ", "diabetes"},
    {"παχυσαρκ", "obesity"},
    {"υπερτασ", "hypertension"},
    {"κυησ", "pregnancy"},
    {"εγκυμοσυν", "pregnancy"},
    {"θηλασμ", "breastfeeding"},
    {"εμμηνοπαυσ", "menopause"},
    {"πολυκυστικ", "polycystic"},
    {"ωοθηκ", "ovary"},
    {"συνδρομ", "syndrome"},
    {"φλεγμον", "inflammation"},
    {"ευερεθιστ", "irritable"},
    {"εντερ", "bowel"},
    {"κολιτιδ", "colitis"},
    {"κοιλιοκ", "celiac"},
    {"νεφρ", "kidney"},
    {"ηπατ", "liver"},
    {"ηπαρ", "liver"},
    {"καρδι", "heart"},
    {"αναιμι", "anemia"},
    {"οστεοπορωσ", "osteoporosis"},
    {"θυρεοειδ", "thyroid"},
    {"ποδαγρ", "gout"},
    {"αρθριτιδ", "arthritis"},
    {"ημικρανι", "migraine"},
    {"καταθλιψ", "depression"},
    {"αγχ", "anxiety"},
    {"υπν", "sleep"},
    {"καρκιν", "cancer"},
    {"μικροβιωμ", "microbiome"},
    {"αλλεργι", "allergy"},
    {"δυσανεξι", "intolerance"},
    # Diets and habits
    {"ασκησ", "exercise"},
    {"διαλειμματικ", "intermittent"},
    {"νηστει", "fasting"},
    {"μεσογειακ", "mediterranean"},
    {"διατροφ", "diet"},
    {"διαιτ", "diet"},
    {"κετογον", "ketogenic"},
    {"χορτοφαγ", "vegetarian"},
    {"θερμιδ", "calorie"},
    {"βαρ", "weight"},
    {"απωλει", "loss"}
  ]
  @terms Enum.sort_by(@terms, fn {stem, _} -> -String.length(stem) end)

  # Greek words that carry no search meaning.
  @stopwords ~w(και η ο οι το τα του τησ των τον την σε στο στη στην στον στα στουσ στισ για με απο ωσ ή κατα)

  @doc """
  `{:ok, english}` when every Greek word was found, `{:untranslated, words}`
  (the Greek words that were not) otherwise, and `:not_greek` for a query with
  no Greek letters.
  """
  def to_english(query) do
    q = String.trim(query || "")

    if greek?(q) do
      words =
        q
        |> String.split(~r/[\s,;\/]+/u, trim: true)
        |> Enum.map(fn word -> {word, translate(word)} end)
        |> Enum.reject(fn {_word, english} -> english == :skip end)

      case for({word, nil} <- words, do: word) do
        [] -> {:ok, words |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.join(" ")}
        missing -> {:untranslated, missing}
      end
    else
      :not_greek
    end
  end

  defp greek?(text), do: Regex.match?(~r/\p{Greek}/u, text)

  # A word's English: itself when it isn't Greek, :skip for a Greek stopword,
  # nil when unknown.
  defp translate(word) do
    if greek?(word) do
      norm = normalize(word)

      cond do
        norm in @stopwords -> :skip
        english = term(norm) -> english
        true -> food(word)
      end
    else
      word
    end
  end

  defp term(norm) do
    Enum.find_value(@terms, fn {stem, english} ->
      if String.starts_with?(norm, stem), do: english
    end)
  end

  defp food(word) do
    case GreekFoodNames.english_words(word) do
      [english | _] -> String.downcase(english)
      [] -> nil
    end
  end

  @doc false
  def normalize(word) do
    word
    |> String.downcase()
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace("ς", "σ")
  end
end
