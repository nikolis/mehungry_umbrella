defmodule MehungryWeb.TrustLive do
  @moduledoc """
  The public **trust pages** — who runs M3Hungry and how its numbers are made.

    * `/:locale/about` (`:about`) — who is behind the site, the editorial
      approach, the medical disclaimer (`#disclaimer`) and how to report an error
      (`#corrections`).
    * `/:locale/methodology` (`:methodology`) — where every nutrient number,
      badge, research finding, recipe and image comes from.
    * `/:locale/features` (`:features`) — what the product does, as plain
      question-and-answer statements read from `MehungryWeb.ProductFacts` (the
      same list `/llms.txt` serves). It exists so search engines and AI
      assistants have one checkable source for "does M3Hungry have X?"; see
      `docs/growth/ai_assistants.md`.

  Health and nutrition pages are judged by search engines (and readers) on who
  stands behind them. M3Hungry is run by one developer with no in-house
  dietitian, so these pages say exactly that and earn trust from a documented,
  checkable method instead of claimed authority. **Every statement here must stay
  true to the code** — when the data pipeline changes (`Food.NutrientClaims`,
  `FactMining.Relevance`, the recipe importers, …), update the matching
  paragraph. The operator details mirror `/legal` (`LegalNoticeHTML`).

  The prose is long-form editorial text, so each locale is its own function
  component (`about_en/1`, `about_el/1`, …) rather than dozens of gettext strings.
  Rendered synchronously, so the dead render crawlers index carries everything.
  """
  use MehungryWeb, :live_view

  alias MehungryWeb.ProductFacts
  alias MehungryWeb.SeoUrls

  @operator "Nikolaos Galerakis"
  @email "nikolisgal@gmail.com"
  @updated "2026-11-30"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:operator, @operator)
     |> assign(:email, @email)
     |> assign(:updated, @updated)}
  end

  @impl true
  def handle_params(_params, _url, socket) do
    {:noreply, assign_seo(socket, socket.assigns.live_action)}
  end

  defp assign_seo(socket, :about) do
    locale = socket.assigns[:locale]
    url = SeoUrls.url(locale, "/about")

    socket
    |> assign(:page_title, gettext("About M3Hungry"))
    |> assign(
      :page_description,
      gettext(
        "Who runs M3Hungry, how the content is made, the medical disclaimer, and how to report an error."
      )
    )
    |> assign(:canonical_path, "/about")
    |> assign(:structured_data, [
      %{
        "@type" => "AboutPage",
        "@id" => url,
        "url" => url,
        "name" => gettext("About M3Hungry"),
        "inLanguage" => locale,
        "dateModified" => @updated,
        "isPartOf" => %{"@id" => SeoUrls.base_url() <> "/#website"},
        "about" => SeoUrls.organization_ref(),
        "author" => person()
      }
    ])
  end

  defp assign_seo(socket, :methodology) do
    locale = socket.assigns[:locale]
    url = SeoUrls.url(locale, "/methodology")

    socket
    |> assign(:page_title, gettext("How our data works"))
    |> assign(
      :page_description,
      gettext(
        "Where M3Hungry's nutrition numbers, nutrient badges, research findings, recipes and images come from — and their limits."
      )
    )
    |> assign(:canonical_path, "/methodology")
    |> assign(:structured_data, [
      %{
        "@type" => "WebPage",
        "@id" => url,
        "url" => url,
        "name" => gettext("How our data works"),
        "inLanguage" => locale,
        "dateModified" => @updated,
        "isPartOf" => %{"@id" => SeoUrls.base_url() <> "/#website"},
        "author" => person(),
        "publisher" => SeoUrls.organization_ref()
      }
    ])
  end

  defp assign_seo(socket, :features) do
    locale = socket.assigns[:locale]
    url = SeoUrls.url(locale, "/features")
    facts = ProductFacts.facts(locale)
    app_id = SeoUrls.base_url() <> "/#software"

    socket
    |> assign(:facts, facts)
    |> assign(:updated, ProductFacts.updated())
    |> assign(:page_title, gettext("What M3Hungry does"))
    |> assign(
      :page_description,
      gettext(
        "M3Hungry in plain facts: iPhone and Android apps, online payments, Google Calendar sync, booking, client records, meal plans and pricing."
      )
    )
    |> assign(:canonical_path, "/features")
    |> assign(:structured_data, [
      %{
        "@type" => "FAQPage",
        "@id" => url,
        "url" => url,
        "name" => gettext("What M3Hungry does"),
        "inLanguage" => locale,
        "dateModified" => ProductFacts.updated(),
        "isPartOf" => %{"@id" => SeoUrls.base_url() <> "/#website"},
        "about" => %{"@id" => app_id},
        "publisher" => SeoUrls.organization_ref(),
        "mainEntity" =>
          Enum.map(facts, fn fact ->
            %{
              "@type" => "Question",
              "name" => fact.question,
              "acceptedAnswer" => %{"@type" => "Answer", "text" => fact.answer}
            }
          end)
      },
      %{
        "@type" => "SoftwareApplication",
        "@id" => app_id,
        "name" => "M3Hungry",
        "alternateName" => ["m3hungry", "Mehungry"],
        "url" => SeoUrls.base_url() <> "/",
        "applicationCategory" => "HealthApplication",
        "operatingSystem" => "Web, iOS, Android",
        "installUrl" => [
          Mehungry.AppLinks.ios_base_url(),
          Mehungry.AppLinks.android_base_url()
        ],
        "inLanguage" => ["en", "el"],
        "featureList" => Enum.map(facts, & &1.feature),
        "offers" => %{"@type" => "Offer", "price" => "0", "priceCurrency" => "EUR"},
        "publisher" => SeoUrls.organization_ref()
      }
    ])
  end

  defp person do
    %{"@type" => "Person", "name" => @operator, "jobTitle" => "Software developer"}
  end

  # ── View ───────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <article class="max-w-3xl mx-auto px-4 py-10 text-parchment trust-page">
      <nav class="mb-6 flex flex-wrap gap-4 text-sm" aria-label={gettext("About this site")}>
        <.link
          navigate={"/#{@locale}/about"}
          class={tab_class(@live_action == :about)}
        >
          {gettext("About")}
        </.link>
        <.link
          navigate={"/#{@locale}/methodology"}
          class={tab_class(@live_action == :methodology)}
        >
          {gettext("How our data works")}
        </.link>
        <.link
          navigate={"/#{@locale}/features"}
          class={tab_class(@live_action == :features)}
        >
          {gettext("What M3Hungry does")}
        </.link>
      </nav>

      <%= case {@live_action, @locale} do %>
        <% {:features, _} -> %>
          <.features facts={@facts} locale={@locale} />
        <% {:about, "el"} -> %>
          <.about_el operator={@operator} email={@email} locale={@locale} />
        <% {:about, _} -> %>
          <.about_en operator={@operator} email={@email} locale={@locale} />
        <% {:methodology, "el"} -> %>
          <.methodology_el email={@email} locale={@locale} />
        <% {:methodology, _} -> %>
          <.methodology_en email={@email} locale={@locale} />
      <% end %>

      <p class="mt-12 text-xs text-parchment-dim">
        {gettext("Last updated")}: <time datetime={@updated}>{@updated}</time>
      </p>
    </article>
    """
  end

  defp tab_class(true), do: "font-medium text-paprika border-b-2 border-paprika pb-1"

  defp tab_class(false),
    do: "text-parchment-dim hover:text-parchment border-b-2 border-transparent pb-1"

  # Shared typography for the prose sections.
  attr :id, :string, default: nil
  attr :title, :string, required: true
  slot :inner_block, required: true

  defp section(assigns) do
    ~H"""
    <section id={@id} class="mt-10 scroll-mt-6">
      <h2 class="text-xl font-display font-medium text-parchment mb-3">{@title}</h2>
      <div class="space-y-3 text-[15px] leading-relaxed text-parchment/90 [&_a]:text-paprika [&_a:hover]:underline [&_ul]:list-disc [&_ul]:pl-5 [&_ul]:space-y-1.5 [&_strong]:text-parchment">
        {render_slot(@inner_block)}
      </div>
    </section>
    """
  end

  # ── What M3Hungry does ───────────────────────────────────────────────────────

  # Every answer is plain text in the dead render, under a heading that is the
  # question itself — the form search engines and AI assistants quote from.
  attr :facts, :list, required: true
  attr :locale, :string, required: true

  defp features(assigns) do
    ~H"""
    <h1 class="text-3xl font-display font-medium">{gettext("What M3Hungry does")}</h1>
    <p class="mt-4 text-[15px] leading-relaxed text-parchment/90">
      {gettext(
        "The plain facts about M3Hungry, one question at a time. Each answer describes the product as it works today."
      )}
    </p>
    <.section :for={fact <- @facts} id={fact.id} title={fact.question}>
      <p>{fact.answer}</p>
    </.section>
    <.section id="more" title={gettext("Where to go next")}>
      <ul>
        <li>
          <.link navigate={"/#{@locale}/for-nutritionists"}>
            {gettext("M3Hungry for nutritionists")}
          </.link>
        </li>
        <li>
          <a href={"/#{@locale}/for-nutritionists#pricing"}>
            {gettext("Pricing for nutritionists")}
          </a>
        </li>
        <li>
          <.link navigate={"/#{@locale}/nutritionists"}>{gettext("Find a nutritionist")}</.link>
        </li>
        <li>
          <a href={Mehungry.AppLinks.ios_url("web", "features", @locale)}>
            {gettext("M3Hungry for iPhone on the App Store")}
          </a>
        </li>
        <li>
          <a href={Mehungry.AppLinks.android_url("web", "features", @locale)}>
            {gettext("M3Hungry for Android on Google Play")}
          </a>
        </li>
        <li>
          <a href="/llms.txt">{gettext("The same answers as plain text (llms.txt)")}</a>
        </li>
      </ul>
    </.section>
    """
  end

  # ── About — English ──────────────────────────────────────────────────────────

  attr :operator, :string, required: true
  attr :email, :string, required: true
  attr :locale, :string, required: true

  defp about_en(assigns) do
    ~H"""
    <h1 class="text-3xl font-display font-medium">About M3Hungry</h1>
    <p class="mt-4 text-lg text-parchment-dim leading-relaxed">
      M3Hungry helps people who need to watch what they eat — mostly for health reasons — understand
      their food, and find a professional nutritionist to work with.
    </p>

    <.section title="Who runs this site">
      <p>
        M3Hungry is an independent project built and run by <strong>{@operator}</strong>, a software
        developer in Greece. I am <strong>not</strong>
        a dietitian, nutritionist or doctor, and there is
        no clinical team behind the site. That is deliberate in how the site is built: instead of
        writing nutrition advice myself, I build tools that show you primary data — official
        food-composition tables and published studies — with their sources, and that connect you with
        qualified professionals.
      </p>
      <p>
        Formal operator details are in the <a href="/legal">Legal notice</a>.
      </p>
    </.section>

    <.section title="How the content is made">
      <ul>
        <li>
          <strong>Nutrition numbers</strong> come from the USDA's FoodData Central database, not from
          my own estimates.
        </li>
        <li>
          <strong>Research findings</strong>
          on food pages are claims taken from PubMed-indexed studies,
          each linked to its paper and labelled with how well other studies support it.
        </li>
        <li>
          <strong>AI is used, and labelled as such:</strong> some recipes, meal-plan drafts and
          translations are produced with AI models, and an AI pass filters off-topic research findings.
          None of it is presented as a professional's advice.
        </li>
        <li>
          <strong>Nutritionist profiles and articles</strong> are written by the nutritionists
          themselves. M3Hungry does not yet independently verify professional registrations — if that
          matters for your decision, check with the relevant professional body.
        </li>
      </ul>
      <p>
        The full method, with its limits, is on <a href={"/#{@locale}/methodology"}>How our data works</a>.
      </p>
    </.section>

    <.section id="disclaimer" title="Medical disclaimer">
      <p>
        Everything on M3Hungry is general information, <strong>not medical advice</strong>, diagnosis
        or treatment. Nutrient values are estimates, research findings summarize studies rather than
        tell you what to do, and AI-generated plans are drafts. If you have a medical condition, are
        pregnant, take medication or plan a significant change in diet, talk to a doctor or a registered
        dietitian or nutritionist first — <a href={"/#{@locale}/nutritionists"}>you can find one here</a>.
      </p>
    </.section>

    <.section id="corrections" title="Found an error?">
      <p>
        Wrong numbers on a health site matter, and I fix them. Email
        <a href={"mailto:#{@email}?subject=Correction"}>{@email}</a>
        with the subject "Correction", the page address and what looks wrong. I read every message,
        and when a correction changes how values are calculated, every affected page is recalculated —
        not just the one you reported.
      </p>
    </.section>

    <.section title="Contact">
      <p>
        For anything else — feedback, partnerships, data questions — write to
        <a href={"mailto:#{@email}"}>{@email}</a>
        or use the <a href={"/#{@locale}/feedback"}>feedback form</a>.
      </p>
    </.section>
    """
  end

  # ── About — Greek ────────────────────────────────────────────────────────────

  attr :operator, :string, required: true
  attr :email, :string, required: true
  attr :locale, :string, required: true

  defp about_el(assigns) do
    ~H"""
    <h1 class="text-3xl font-display font-medium">Σχετικά με το M3Hungry</h1>
    <p class="mt-4 text-lg text-parchment-dim leading-relaxed">
      Το M3Hungry βοηθά όσους χρειάζεται να προσέχουν τη διατροφή τους — κυρίως για λόγους υγείας — να
      καταλαβαίνουν τι τρώνε και να βρίσκουν επαγγελματία διατροφολόγο για να συνεργαστούν.
    </p>

    <.section title="Ποιος βρίσκεται πίσω από τον ιστότοπο">
      <p>
        Το M3Hungry είναι ανεξάρτητο έργο που αναπτύσσει και διαχειρίζεται ο <strong>{@operator}</strong>, προγραμματιστής λογισμικού στην Ελλάδα.
        <strong>Δεν</strong>
        είμαι διαιτολόγος, διατροφολόγος ή γιατρός και δεν υπάρχει κλινική ομάδα πίσω από τον ιστότοπο.
        Αυτό καθορίζει και τον τρόπο που είναι φτιαγμένος: αντί να γράφω ο ίδιος διατροφικές συμβουλές,
        φτιάχνω εργαλεία που σας δείχνουν πρωτογενή δεδομένα — επίσημους πίνακες σύστασης τροφίμων και
        δημοσιευμένες μελέτες — μαζί με τις πηγές τους, και που σας φέρνουν σε επαφή με
        πιστοποιημένους επαγγελματίες.
      </p>
      <p>
        Τα επίσημα στοιχεία του διαχειριστή βρίσκονται στο <a href="/legal">Νομικό σημείωμα</a>.
      </p>
    </.section>

    <.section title="Πώς δημιουργείται το περιεχόμενο">
      <ul>
        <li>
          <strong>Οι διατροφικές τιμές</strong>
          προέρχονται από τη βάση FoodData Central του Υπουργείου
          Γεωργίας των ΗΠΑ (USDA) και όχι από δικές μου εκτιμήσεις.
        </li>
        <li>
          <strong>Τα ερευνητικά ευρήματα</strong> στις σελίδες τροφίμων είναι ισχυρισμοί από μελέτες
          καταχωρημένες στο PubMed, καθένας με σύνδεσμο προς τη δημοσίευση και ένδειξη για το πόσο τον
          στηρίζουν άλλες μελέτες.
        </li>
        <li>
          <strong>Χρησιμοποιείται τεχνητή νοημοσύνη, και το δηλώνουμε:</strong> ορισμένες συνταγές,
          προσχέδια προγραμμάτων διατροφής και μεταφράσεις δημιουργούνται με μοντέλα ΤΝ, ενώ ένας
          έλεγχος ΤΝ φιλτράρει άσχετα ερευνητικά ευρήματα. Τίποτα από αυτά δεν παρουσιάζεται ως συμβουλή
          επαγγελματία.
        </li>
        <li>
          <strong>Τα προφίλ και τα άρθρα διατροφολόγων</strong> τα γράφουν οι ίδιοι οι διατροφολόγοι.
          Το M3Hungry δεν επαληθεύει ακόμη ανεξάρτητα την επαγγελματική τους εγγραφή — αν αυτό μετράει
          για την απόφασή σας, επικοινωνήστε με τον αρμόδιο επαγγελματικό φορέα.
        </li>
      </ul>
      <p>
        Η πλήρης μεθοδολογία, μαζί με τους περιορισμούς της, βρίσκεται στο <a href={"/#{@locale}/methodology"}>Πώς λειτουργούν τα δεδομένα μας</a>.
      </p>
    </.section>

    <.section id="disclaimer" title="Ιατρική αποποίηση ευθύνης">
      <p>
        Όλο το περιεχόμενο του M3Hungry είναι γενική πληροφόρηση και <strong>όχι ιατρική συμβουλή</strong>,
        διάγνωση ή θεραπεία. Οι διατροφικές τιμές είναι εκτιμήσεις, τα ερευνητικά ευρήματα συνοψίζουν
        μελέτες και δεν σας λένε τι να κάνετε, και τα προγράμματα που δημιουργεί η ΤΝ είναι προσχέδια.
        Αν έχετε κάποια πάθηση, είστε έγκυος, παίρνετε φάρμακα ή σχεδιάζετε σημαντική αλλαγή στη
        διατροφή σας, μιλήστε πρώτα με γιατρό ή πιστοποιημένο διαιτολόγο-διατροφολόγο — <a href={"/#{@locale}/nutritionists"}>μπορείτε να βρείτε έναν εδώ</a>.
      </p>
    </.section>

    <.section id="corrections" title="Βρήκατε κάποιο λάθος;">
      <p>
        Τα λάθη σε έναν ιστότοπο υγείας έχουν σημασία, και τα διορθώνω. Στείλτε email στο
        <a href={"mailto:#{@email}?subject=Correction"}>{@email}</a>
        με θέμα «Διόρθωση», τη διεύθυνση της σελίδας και τι φαίνεται λάθος. Διαβάζω κάθε μήνυμα, και
        όταν μια διόρθωση αλλάζει τον τρόπο υπολογισμού, επαναϋπολογίζονται όλες οι σελίδες που
        επηρεάζονται — όχι μόνο αυτή που αναφέρατε.
      </p>
    </.section>

    <.section title="Επικοινωνία">
      <p>
        Για οτιδήποτε άλλο — σχόλια, συνεργασίες, ερωτήσεις για τα δεδομένα — γράψτε στο
        <a href={"mailto:#{@email}"}>{@email}</a>
        ή χρησιμοποιήστε τη <a href={"/#{@locale}/feedback"}>φόρμα σχολίων</a>.
      </p>
    </.section>
    """
  end

  # ── Methodology — English ────────────────────────────────────────────────────

  attr :email, :string, required: true
  attr :locale, :string, required: true

  defp methodology_en(assigns) do
    ~H"""
    <h1 class="text-3xl font-display font-medium">How our data works</h1>
    <p class="mt-4 text-lg text-parchment-dim leading-relaxed">
      Every number and finding on M3Hungry comes from a named source by a fixed rule. This page lists
      them, together with their limits.
    </p>

    <.section id="nutrition" title="Nutrition values">
      <ul>
        <li>
          Food values come from <strong>USDA FoodData Central</strong>, the US Department of
          Agriculture's public food-composition database (mainly its Foundation Foods and SR Legacy
          datasets). Food pages show values <strong>per 100 g</strong>, as the USDA publishes them.
        </li>
        <li>
          A food page shows the plain raw form by default (not juice, paste, dried or cooked versions),
          and you can switch to the other forms the USDA lists.
        </li>
        <li>
          <strong>Recipe nutrition is calculated, not measured:</strong> each ingredient's USDA values
          are scaled to the quantity in the recipe (converting cups, spoons and pieces to grams with the
          USDA's portion weights) and summed, then divided by the number of servings.
        </li>
        <li>
          Where the USDA lists the same nutrient more than once (for example vitamin D in IU and in µg),
          one value is used, so nothing is double-counted.
        </li>
      </ul>
      <p>
        <strong>Limits:</strong> real foods vary by variety, season, brand and preparation; cooking
        losses are only reflected when a cooked USDA entry is used; and a recipe is only as accurate as
        its listed quantities. Treat the numbers as good estimates, not lab results.
      </p>
    </.section>

    <.section id="badges" title="“High in” and “Source of” badges">
      <p>
        Badges such as “High in iron” follow the European Union's labelling rules
        (Regulation (EU) No 1169/2011, Annex XIII reference intakes): a recipe is a
        <strong>source</strong>
        of a vitamin or mineral when one serving gives at least 15% of the reference intake, and
        <strong>high</strong>
        in it at 30% or more. They describe the amount, not a health benefit.
      </p>
    </.section>

    <.section id="research" title="Research findings">
      <ul>
        <li>
          Findings are mined from studies indexed in <strong>PubMed</strong>
          (and openly licensed full texts where available) by an automated pipeline built for
          M3Hungry. Every finding keeps a link to its paper (PMID).
        </li>
        <li>
          Each finding is then checked against the other studies found — a language-inference model
          compares the claims, and a fixed set of rules (not an AI's opinion) decides the label:
          <strong>Corroborated</strong>
          (supported by the wider evidence), <strong>Contradicted</strong>
          (other studies dispute it) or <strong>Unverified</strong>
          (for example only one study, only an abstract, or weak study quality). Only corroborated
          findings are shown by default; the others stay searchable so nothing is hidden.
        </li>
        <li>
          An AI review removes findings that aren't about the food as people eat it (for example the
          plant's genetics or ecology) and drops a study-type label when it would mislead.
        </li>
        <li>
          Study types (trial, cohort, lab study…) are shown so you can judge the strength yourself:
          lab and animal studies are kept in a separate, collapsed group.
        </li>
        <li>
          Verbatim quotes are only reproduced when the paper's licence allows it; otherwise you get the
          finding in our words plus the link.
        </li>
      </ul>
      <p>
        <strong>Limits:</strong>
        a finding is a summary of what studies report, not a recommendation,
        and automated extraction can still get things wrong — please
        <a href={"/#{@locale}/about#corrections"}>report it</a>
        if it does.
      </p>
    </.section>

    <.section id="recipes" title="Recipes and meal plans">
      <ul>
        <li>
          Recipes come from members of the community, from public-domain collections (USDA MyPlate
          Kitchen, Project Gutenberg cookbooks) and the CC BY-SA licensed UniTools collection. The site's
          own AI-generated recipe series is reviewed before it is published; members can also create
          recipes with AI help. Imported recipes credit their source.
        </li>
        <li>
          Missing preparation or cooking times may be estimated by AI.
        </li>
        <li>
          AI meal plans are drafts built from the recipes and foods above with fixed rules (calorie
          targets, your diet and the foods you avoid). Nutritionists can draft plans for their clients
          the same way and edit them before sharing.
        </li>
      </ul>
    </.section>

    <.section id="images" title="Images and translations">
      <p>
        Food photos come from Wikimedia Commons, only under reusable licences, and each is credited.
        Some recipe images are AI-generated. Greek and English versions are partly AI-translated and
        reviewed over time — if a translation reads wrong, <a href={"mailto:#{@email}"}>tell me</a>.
      </p>
    </.section>

    <.section title="Not medical advice">
      <p>
        See the <a href={"/#{@locale}/about#disclaimer"}>medical disclaimer</a>. For decisions about
        your health, work with a doctor or a <a href={"/#{@locale}/nutritionists"}>nutritionist</a>.
      </p>
    </.section>
    """
  end

  # ── Methodology — Greek ──────────────────────────────────────────────────────

  attr :email, :string, required: true
  attr :locale, :string, required: true

  defp methodology_el(assigns) do
    ~H"""
    <h1 class="text-3xl font-display font-medium">Πώς λειτουργούν τα δεδομένα μας</h1>
    <p class="mt-4 text-lg text-parchment-dim leading-relaxed">
      Κάθε αριθμός και κάθε εύρημα στο M3Hungry προέρχεται από συγκεκριμένη πηγή με σταθερό κανόνα.
      Εδώ θα τα βρείτε όλα, μαζί με τους περιορισμούς τους.
    </p>

    <.section id="nutrition" title="Διατροφικές τιμές">
      <ul>
        <li>
          Οι τιμές των τροφίμων προέρχονται από τη <strong>USDA FoodData Central</strong>, τη δημόσια
          βάση σύστασης τροφίμων του Υπουργείου Γεωργίας των ΗΠΑ (κυρίως τα σύνολα Foundation Foods και
          SR Legacy). Οι σελίδες τροφίμων δείχνουν τιμές <strong>ανά 100 g</strong>, όπως τις
          δημοσιεύει η USDA.
        </li>
        <li>
          Μια σελίδα τροφίμου δείχνει από προεπιλογή την απλή, ωμή μορφή του (όχι χυμό, πελτέ,
          αποξηραμένο ή μαγειρεμένο), και μπορείτε να επιλέξετε τις άλλες μορφές που καταγράφει η USDA.
        </li>
        <li>
          <strong>Η διατροφική αξία των συνταγών υπολογίζεται, δεν μετριέται:</strong>
          οι τιμές USDA κάθε υλικού προσαρμόζονται στην ποσότητα της συνταγής (φλιτζάνια, κουτάλια και
          τεμάχια μετατρέπονται σε γραμμάρια με τα βάρη μερίδων της USDA), αθροίζονται και διαιρούνται
          με τον αριθμό των μερίδων.
        </li>
        <li>
          Όπου η USDA καταγράφει το ίδιο θρεπτικό συστατικό περισσότερες από μία φορές (π.χ. βιταμίνη D
          σε IU και σε µg), χρησιμοποιείται μία τιμή, ώστε τίποτα να μη μετριέται διπλά.
        </li>
      </ul>
      <p>
        <strong>Περιορισμοί:</strong> τα πραγματικά τρόφιμα διαφέρουν ανά ποικιλία, εποχή, μάρκα και
        τρόπο παρασκευής· οι απώλειες από το μαγείρεμα αποτυπώνονται μόνο όταν χρησιμοποιείται
        μαγειρεμένη καταχώριση της USDA· και μια συνταγή είναι τόσο ακριβής όσο οι ποσότητες που
        αναγράφει. Θεωρήστε τους αριθμούς καλές εκτιμήσεις, όχι εργαστηριακά αποτελέσματα.
      </p>
    </.section>

    <.section
      id="badges"
      title="Ενδείξεις «Υψηλή περιεκτικότητα» και «Πηγή»"
    >
      <p>
        Ενδείξεις όπως «Υψηλή περιεκτικότητα σε σίδηρο» ακολουθούν τους κανόνες σήμανσης της Ευρωπαϊκής
        Ένωσης (Κανονισμός (ΕΕ) αριθ. 1169/2011, Παράρτημα XIII, τιμές αναφοράς πρόσληψης): μια συνταγή
        είναι <strong>πηγή</strong>
        μιας βιταμίνης ή ενός μετάλλου όταν μία μερίδα δίνει τουλάχιστον το 15% της τιμής αναφοράς, και
        έχει <strong>υψηλή περιεκτικότητα</strong>
        από 30% και πάνω. Περιγράφουν την ποσότητα, όχι κάποιο όφελος για την υγεία.
      </p>
    </.section>

    <.section id="research" title="Ερευνητικά ευρήματα">
      <ul>
        <li>
          Τα ευρήματα εξάγονται από μελέτες καταχωρημένες στο <strong>PubMed</strong>
          (και από ελεύθερα αδειοδοτημένα πλήρη κείμενα, όπου υπάρχουν) με αυτοματοποιημένη διαδικασία
          που αναπτύχθηκε για το M3Hungry. Κάθε εύρημα διατηρεί σύνδεσμο προς τη δημοσίευσή του (PMID).
        </li>
        <li>
          Στη συνέχεια κάθε εύρημα ελέγχεται απέναντι στις υπόλοιπες μελέτες — ένα μοντέλο γλωσσικής
          συνεπαγωγής συγκρίνει τους ισχυρισμούς και ένα σταθερό σύνολο κανόνων (όχι η «γνώμη» μιας ΤΝ)
          αποφασίζει τον χαρακτηρισμό: <strong>Επιβεβαιωμένο</strong>
          (το στηρίζουν τα ευρύτερα δεδομένα), <strong>Αμφισβητούμενο</strong>
          (άλλες μελέτες το αμφισβητούν) ή <strong>Μη επαληθευμένο</strong>
          (π.χ. μία μόνο μελέτη, μόνο περίληψη ή χαμηλή ποιότητα μελέτης). Από προεπιλογή εμφανίζονται
          μόνο τα επιβεβαιωμένα· τα υπόλοιπα παραμένουν διαθέσιμα στην αναζήτηση, ώστε να μην κρύβεται
          τίποτα.
        </li>
        <li>
          Ένας έλεγχος ΤΝ αφαιρεί ευρήματα που δεν αφορούν το τρόφιμο όπως το τρώμε (π.χ. τη γενετική ή
          την οικολογία του φυτού) και παραλείπει την ένδειξη τύπου μελέτης όταν θα παραπλανούσε.
        </li>
        <li>
          Ο τύπος μελέτης (κλινική δοκιμή, μελέτη κοορτής, εργαστηριακή μελέτη…) εμφανίζεται ώστε να
          κρίνετε μόνοι σας τη βαρύτητα: οι εργαστηριακές μελέτες και οι μελέτες σε ζώα βρίσκονται σε
          ξεχωριστή, κλειστή ομάδα.
        </li>
        <li>
          Αυτούσια αποσπάσματα αναπαράγονται μόνο όταν το επιτρέπει η άδεια της δημοσίευσης· αλλιώς
          βλέπετε το εύρημα με δικά μας λόγια και τον σύνδεσμο.
        </li>
      </ul>
      <p>
        <strong>Περιορισμοί:</strong>
        ένα εύρημα συνοψίζει τι αναφέρουν οι μελέτες, δεν είναι σύσταση,
        και η αυτόματη εξαγωγή μπορεί να κάνει λάθη —
        <a href={"/#{@locale}/about#corrections"}>αναφέρετέ το</a>
        αν το εντοπίσετε.
      </p>
    </.section>

    <.section id="recipes" title="Συνταγές και προγράμματα διατροφής">
      <ul>
        <li>
          Οι συνταγές προέρχονται από μέλη της κοινότητας, από συλλογές δημόσιου τομέα (USDA MyPlate
          Kitchen, βιβλία μαγειρικής του Project Gutenberg) και από τη συλλογή UniTools με άδεια CC BY-SA.
          Η σειρά συνταγών που δημιουργεί ο ίδιος ο ιστότοπος με ΤΝ ελέγχεται πριν δημοσιευτεί· τα μέλη
          μπορούν επίσης να δημιουργούν συνταγές με τη βοήθεια ΤΝ. Οι εισαγόμενες συνταγές αναφέρουν
          την πηγή τους.
        </li>
        <li>
          Όπου λείπει ο χρόνος προετοιμασίας ή μαγειρέματος, μπορεί να έχει εκτιμηθεί με ΤΝ.
        </li>
        <li>
          Τα προγράμματα διατροφής με ΤΝ είναι προσχέδια, φτιαγμένα από τις παραπάνω συνταγές και
          τρόφιμα με σταθερούς κανόνες (στόχος θερμίδων, η διατροφή σας και τα τρόφιμα που αποφεύγετε).
          Οι διατροφολόγοι μπορούν να ετοιμάζουν με τον ίδιο τρόπο προσχέδια για τους πελάτες τους και
          να τα διορθώνουν πριν τα μοιραστούν.
        </li>
      </ul>
    </.section>

    <.section id="images" title="Εικόνες και μεταφράσεις">
      <p>
        Οι φωτογραφίες τροφίμων προέρχονται από το Wikimedia Commons, μόνο με άδειες που επιτρέπουν την
        επαναχρησιμοποίηση, και αναφέρεται ο δημιουργός τους. Ορισμένες εικόνες συνταγών έχουν
        δημιουργηθεί με ΤΝ. Οι ελληνικές και αγγλικές εκδόσεις είναι εν μέρει μεταφρασμένες με ΤΝ και
        βελτιώνονται σταδιακά — αν μια μετάφραση δεν στέκει, <a href={"mailto:#{@email}"}>πείτε μου</a>.
      </p>
    </.section>

    <.section title="Δεν αποτελεί ιατρική συμβουλή">
      <p>
        Δείτε την <a href={"/#{@locale}/about#disclaimer"}>ιατρική αποποίηση ευθύνης</a>. Για αποφάσεις
        που αφορούν την υγεία σας, συνεργαστείτε με γιατρό ή <a href={"/#{@locale}/nutritionists"}>διατροφολόγο</a>.
      </p>
    </.section>
    """
  end
end
