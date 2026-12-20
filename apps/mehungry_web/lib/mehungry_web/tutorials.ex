defmodule MehungryWeb.Tutorials do
  @moduledoc """
  The nutritionist workspace's video tutorials (the YouTube playlists
  "M3hungry english tutorials" and "Εκπαιδευτικά βίντεο m3hungry") and where
  each one is linked from:

    * `for_path/1` — the tutorials for a workspace page, shown as the
      "Watch how" link at the top of that page (`watch_how/1`, rendered once
      by the `nutritionist_live` layout);
    * `for_feature_group/1` — one tutorial per feature group of
      `/:locale/for-nutritionists` (`MehungryWeb.ProductFacts.practice_features/1`);
    * `playlist_url/1` — the whole series (sidebar "Tutorials" link, the public
      feature list, the `tutorials` product fact).

  Every tutorial is recorded in English and in Greek (a few in Greek only so
  far); a page links the recording in its own language. Links open YouTube in
  a new tab; nothing is embedded, so no YouTube cookie is set on our pages.

  A tutorial of a feature behind a switch (Google Calendar sync) is listed only
  while the switch is on. When a video is re-recorded, change its id here.
  See `docs/features/professionals/tutorial_videos.md`.
  """
  use Phoenix.Component
  use Gettext, backend: MehungryWeb.Gettext

  import MehungryWeb.CoreComponents, only: [icon: 1]

  # The English and the Greek series.
  @playlist_ids %{"en" => "PLHRZn4mQWOik", "el" => "PLMdHXMj8A_5I"}

  # {key, English video id, Greek video id, English title, Greek title}, in
  # playlist order. A `nil` id: no recording in that language yet, so the
  # tutorial is not listed there.
  @tutorials [
    {:profile, "MEIC8q3OMfI", "ojklqoaXhRQ", "Build and publish your public profile",
     "Φτιάξτε και δημοσιεύστε το δημόσιο προφίλ σας"},
    {:article, "KLHlzmZSj3A", "BRE_oHz4gHA", "Write and publish an article",
     "Γράψτε και δημοσιεύστε ένα άρθρο"},
    {:waitlist, "MR6kmnMWoZA", "oNATN3ZDHU4", "A visitor asks to be matched with a nutritionist",
     "Ένας επισκέπτης ζητά να του βρούμε διατροφολόγο"},
    {:availability, "avOya22sCjY", "jDTFe2md0ic", "Set your weekly hours and days off",
     "Ορίστε τις ώρες της εβδομάδας και τις ημέρες εκτός γραφείου"},
    {:booking, "YNh5KHy0owo", "XoR1Cl6NmRs", "A client books a session and you accept it",
     "Ο πελάτης κλείνει συνεδρία και την αποδέχεστε"},
    {:calendar, "T49miUXoWGQ", "8nscYHeSWSU", "Run your day from the appointment calendar",
     "Οργανώστε την ημέρα σας από το ημερολόγιο ραντεβού"},
    {:google_calendar, "rZ9aAK4BJhY", "31nX3zE0Sto", "Sync with Google Calendar",
     "Συγχρονισμός με το Google Calendar"},
    {:invite, "o1-6P_La0cI", "1U3xvYBd3Bs", "Invite a client", "Προσκαλέστε έναν πελάτη"},
    {:import, "NAVCa4BsG5U", "Dd8j0gIbUBk", "Import client records from a spreadsheet",
     "Εισαγωγή φακέλων πελατών από υπολογιστικό φύλλο"},
    {:questionnaire, nil, "YWr0zSTgP8I", "Send your intake questionnaire",
     "Στείλτε το ερωτηματολόγιό σας στον πελάτη"},
    {:messages, "irzX9YoDqF8", "q78D9dl5K6I", "Message your client",
     "Στείλτε μήνυμα στον πελάτη σας"},
    {:history, "A8OMaemBvek", "YHrRdN84U6s", "Open a client file and take a dietary history",
     "Ανοίξτε φάκελο πελάτη και πάρτε διατροφικό ιστορικό"},
    {:conditions, "ojKDu_1iDQ8", "yTOXFlVckMc", "Record the client's conditions",
     "Καταγράψτε τις παθήσεις του πελάτη"},
    {:allergies, "B8j0HCiA_sc", "fmkbg7yweN4", "Record allergies and food limits",
     "Καταγράψτε αλλεργίες και περιορισμούς τροφών"},
    {:nutrients, "9JNuEr7orFk", "YWNjON3P_CM", "Vitamins, minerals and limits",
     "Βιταμίνες, μέταλλα και όρια"},
    {:phase, "w2ur_KGtMvo", "z95Ogijc3bQ", "Set a dietary phase", "Ορίστε διατροφική φάση"},
    {:visit, "LskgxzbNxrM", "1NnbJEYVq74", "Record a visit and follow progress",
     "Καταγράψτε μια επίσκεψη και παρακολουθήστε την πρόοδο"},
    {:client_view, "V5HbylwnBEc", "uUc04TQWbes", "See what your client sees and print the file",
     "Δείτε ό,τι βλέπει ο πελάτης και τυπώστε τον φάκελο"},
    {:plan_by_hand, "SqwWg-5IIk8", "6jbw0egsjjE", "Plan a client's week by hand",
     "Φτιάξτε την εβδομάδα του πελάτη με το χέρι"},
    {:ai_draft, "9Jlej_OP3Fs", "MnygxbrggII", "Draft a week with AI and approve it",
     "Προσχέδιο εβδομάδας με τεχνητή νοημοσύνη και έγκριση"},
    {:exchanges, "AOyQBX8_Zn0", "1BIqN5sqoQs", "Plan with exchange lists",
     "Πλάνο με λίστες ισοδυνάμων"},
    {:adapt_recipe, "okfvaqlyTZY", "X-JpuDUfjo8", "Adapt a recipe to a calorie and macro target",
     "Προσαρμόστε μια συνταγή σε στόχο θερμίδων και μακροθρεπτικών"},
    {:print_plan, "VqN936QP5-0", "Eb2uLyJoSjU", "Print the plan and share it with the client",
     "Τυπώστε το πλάνο και δώστε το στον πελάτη"},
    {:evidence, "SThoBkEygBY", "envEIphUS_o", "Find the evidence for a condition",
     "Βρείτε τη βιβλιογραφία για μια πάθηση"},
    {:saved_papers, "4fEkBrakIwY", "N6m1U3t7I-Q", "Save any PubMed paper to your library",
     "Αποθηκεύστε οποιαδήποτε δημοσίευση του PubMed στη βιβλιοθήκη σας"},
    {:notes, "NuLuelYeT_k", "PJwUO9GPIw4", "Keep research notes and use them with clients",
     "Κρατήστε σημειώσεις βιβλιογραφίας και χρησιμοποιήστε τις με τους πελάτες"},
    {:today, "_mkYlP2tNEs", "OKxqG5oJ52g", "Start your day on Today",
     "Ξεκινήστε την ημέρα σας από το «Σήμερα»"},
    {:get_paid, "lI4mKP9ZfKA", "G9RNGc6f5YM",
     "Get paid: online payouts and payments at the practice",
     "Πληρωμές: online αποδόσεις και πληρωμές στο γραφείο"},
    {:earnings, "moVaRtAqJzo", "ucpUZURP_Jw", "Read your earnings and pipeline",
     "Διαβάστε τα έσοδα και τις εκκρεμότητές σας"},
    {:pro_plan, "pfDSVp-GD80", "jFEZrC81QPo", "Your Pro plan", "Το πρόγραμμα Pro"},
    {:notifications, nil, "52SBUJl6dJw", "Stay on top of notifications",
     "Μείνετε ενήμεροι με τις ειδοποιήσεις"},
    {:theme, nil, "DyPgSq91vno", "Light, dark and compact", "Φωτεινό, σκούρο και συμπαγές θέμα"}
  ]

  # Feature group id (`ProductFacts.practice_features/1`) → its tutorial.
  @feature_groups %{
    "records" => :history,
    "appointments" => :booking,
    "plans" => :ai_draft,
    "progress" => :visit,
    "payments" => :get_paid
  }

  @doc "The whole series on YouTube, in the language of `locale`."
  def playlist_url(locale \\ "en"),
    do: "https://www.youtube.com/playlist?list=#{playlist_id(locale)}"

  defp playlist_id("el"), do: @playlist_ids["el"]
  defp playlist_id(_locale), do: @playlist_ids["en"]

  @doc "How many tutorials are listed in a language (switched-off features left out)."
  def count(locale \\ "en"), do: length(all(locale))

  @doc """
  Every tutorial recorded in the language of `locale`, in playlist order: maps
  of `:key`, `:title` and `:url` (the video inside that language's playlist, so
  the next one follows).
  """
  def all(locale \\ "en") do
    for {key, en_id, el_id, en, el} <- @tutorials,
        id = if(locale == "el", do: el_id, else: en_id),
        available?(key) do
      %{
        key: key,
        title: if(locale == "el", do: el, else: en),
        url: "https://www.youtube.com/watch?v=#{id}&list=#{playlist_id(locale)}"
      }
    end
  end

  @doc "The tutorial with `key`, or `nil` (unknown, or its feature is off)."
  def get(key, locale \\ "en"), do: Enum.find(all(locale), &(&1.key == key))

  @doc "The tutorial linked from a feature group of the public page, or `nil`."
  def for_feature_group(group_id, locale \\ "en") do
    case Map.fetch(@feature_groups, group_id) do
      {:ok, key} -> get(key, locale)
      :error -> nil
    end
  end

  @doc """
  The tutorials for a workspace path (`:nav_path`), most useful first; `[]` for
  a page without one.
  """
  def for_path(path, locale \\ "en")
  def for_path(nil, _locale), do: []

  def for_path(path, locale) do
    keys = path |> String.trim_trailing("/") |> String.split("/", trim: true) |> keys_for()
    keys |> Enum.map(&get(&1, locale)) |> Enum.reject(&is_nil/1)
  end

  defp keys_for(["nutritionist"]), do: [:today]
  defp keys_for(["nutritionist", "appointments"]), do: [:booking, :calendar, :google_calendar]
  defp keys_for(["nutritionist", "availability"]), do: [:availability]
  defp keys_for(["nutritionist", "clients"]), do: [:invite, :import, :history]
  defp keys_for(["nutritionist", "clients", "import"]), do: [:import]
  defp keys_for(["nutritionist", "invitations"]), do: [:invite]
  defp keys_for(["nutritionist", "messages"]), do: [:messages]
  defp keys_for(["nutritionist", "onboarding-questions"]), do: [:questionnaire]
  defp keys_for(["nutritionist", "records", _id]), do: [:client_view]
  defp keys_for(["nutritionist", "clients", _id, "client-view"]), do: [:client_view]
  defp keys_for(["nutritionist", "clients", _id, "plan", "print"]), do: [:print_plan]

  defp keys_for(["nutritionist", "clients", _id, section | _])
       when section in ["plan", "calendar"],
       do: [:plan_by_hand, :ai_draft, :exchanges, :adapt_recipe, :print_plan]

  defp keys_for(["nutritionist", "clients", _id]),
    do: [:history, :conditions, :allergies, :nutrients, :phase, :visit, :client_view]

  defp keys_for(["nutritionist", "exchange-lists"]), do: [:exchanges]
  defp keys_for(["nutritionist", "research", "papers" | _]), do: [:saved_papers]
  defp keys_for(["nutritionist", "research", "notes"]), do: [:notes]
  defp keys_for(["nutritionist", "research", "extension"]), do: []
  defp keys_for(["nutritionist", "research" | _]), do: [:evidence, :saved_papers, :notes]
  defp keys_for(["nutritionist", "profile"]), do: [:profile, :waitlist]
  defp keys_for(["nutritionist", "articles" | _]), do: [:article]
  defp keys_for(["nutritionist", "payments"]), do: [:get_paid]
  defp keys_for(["nutritionist", "analytics"]), do: [:earnings]
  defp keys_for(_), do: []

  defp available?(:google_calendar),
    do: Application.get_env(:mehungry, :google_calendar_sync) == true

  defp available?(_key), do: true

  @doc """
  The "Watch how" link of a workspace page: one tutorial is a plain link,
  several open as a short list. Renders nothing for a page without a tutorial.
  Hidden in print.
  """
  attr :path, :string, default: nil
  attr :locale, :string, default: "en"

  def watch_how(assigns) do
    assigns = assign(assigns, :tutorials, for_path(assigns.path, assigns.locale))

    ~H"""
    <div :if={@tutorials != []} id="watch-how" class="mb-3 flex justify-end print:hidden">
      <%= case @tutorials do %>
        <% [tutorial] -> %>
          <a
            href={tutorial.url}
            target="_blank"
            rel="noopener"
            title={tutorial.title}
            class="inline-flex items-center gap-1.5 text-sm text-parchment-dim hover:text-parchment underline-offset-2 hover:underline"
          >
            <.icon name="hero-play-circle" class="h-4 w-4 flex-none" />
            {gettext("Watch how")}
          </a>
        <% tutorials -> %>
          <details class="relative text-sm">
            <summary class="inline-flex cursor-pointer list-none items-center gap-1.5 text-parchment-dim hover:text-parchment [&::-webkit-details-marker]:hidden">
              <.icon name="hero-play-circle" class="h-4 w-4 flex-none" />
              {gettext("Watch how")}
              <.icon name="hero-chevron-down" class="h-3 w-3 flex-none" />
            </summary>
            <div class="absolute right-0 z-20 mt-2 w-80 max-w-[calc(100vw-2rem)] rounded-xl border border-line bg-ink-panel p-2 shadow-lg">
              <ul>
                <li :for={tutorial <- tutorials}>
                  <a
                    href={tutorial.url}
                    target="_blank"
                    rel="noopener"
                    class="flex items-start gap-2 rounded-lg px-2 py-1.5 text-parchment hover:bg-ink-panel2"
                  >
                    <.icon name="hero-play-circle" class="mt-0.5 h-4 w-4 flex-none text-paprika" />
                    <span>{tutorial.title}</span>
                  </a>
                </li>
              </ul>
            </div>
          </details>
      <% end %>
    </div>
    """
  end
end
