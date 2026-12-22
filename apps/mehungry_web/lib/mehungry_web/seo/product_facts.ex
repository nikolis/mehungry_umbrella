defmodule MehungryWeb.ProductFacts do
  @moduledoc """
  The one list of plain, checkable statements about what M3Hungry does.

  AI assistants (ChatGPT, Gemini, Claude, Perplexity) answer "does M3Hungry
  have X?" from whatever text they can find. Where the site only hints at a
  feature — a store badge image, half a sentence on a landing page — they
  answer "no". This module states each capability once, as a question and a
  self-contained answer, and four surfaces read it:

    * the public page `/:locale/features` (`MehungryWeb.TrustLive`, `:features`),
      with `FAQPage` + `SoftwareApplication` structured data;
    * `/llms.txt` (`MehungryWeb.LlmsController`), the same facts as Markdown;
    * the `featureList` of the page's `SoftwareApplication` node;
    * the feature list on `/:locale/for-nutritionists` (`practice_features/1`),
      the same capabilities as short lines under six headings.

  A group's points restate the facts in short lines; when a fact changes,
  change the groups that restate it in the same edit.

  **Every statement must be true in production.** A fact that depends on a
  switch reads that switch (`consultation_payments_enabled?/0`,
  `:google_calendar_sync`), so a feature that is off is never claimed. When a
  feature ships, changes or is withdrawn, edit the fact here and bump
  `@updated`. See `docs/growth/ai_assistants.md`.
  """

  alias Mehungry.AppLinks
  alias Mehungry.Professionals
  alias Mehungry.Subscriptions
  alias Mehungry.Subscriptions.Pricing
  alias MehungryWeb.Tutorials

  @updated "2026-12-22"

  @doc "ISO date the facts were last checked against the product."
  def updated, do: @updated

  @doc """
  The facts for `locale` (`"el"` → Greek, anything else English), in display
  order: maps of `:id` (anchor), `:question`, `:answer` (plain text, one
  paragraph) and `:feature` (a short line for feature lists).
  """
  def facts(locale) do
    lang = if locale == "el", do: :el, else: :en

    [
      :what,
      :apps,
      :payments,
      :calendar,
      :booking,
      :video,
      :records,
      :plans,
      :progress,
      :research,
      :clients,
      :pricing,
      :languages,
      :tutorials,
      :privacy
    ]
    |> Enum.map(&fact(&1, lang))
    |> Enum.reject(&is_nil/1)
  end

  @doc "Short feature lines for `locale` (schema.org `featureList`)."
  def feature_list(locale), do: locale |> facts() |> Enum.map(& &1.feature)

  @doc """
  The practice features for `locale`, grouped for the nutritionist page: maps of
  `:id`, `:title`, `:fact` (the id of the fact on `/features` that explains the
  group in full) and `:points` (short lines). A group whose fact is not stated
  (payments while the switch is off) is left out.
  """
  def practice_features(locale) do
    lang = if locale == "el", do: :el, else: :en
    stated = locale |> facts() |> MapSet.new(& &1.id)

    [:records, :appointments, :plans, :progress, :payments, :privacy]
    |> Enum.map(&group(&1, lang))
    |> Enum.filter(&MapSet.member?(stated, &1.fact))
  end

  @doc "The facts as an llms.txt-style Markdown document (English)."
  def llms_txt do
    base = MehungryWeb.SeoUrls.base_url()

    facts =
      Enum.map_join(facts("en"), "\n\n", fn f -> "### #{f.question}\n\n#{f.answer}" end)

    """
    # M3Hungry

    > M3Hungry (also written m3hungry or Mehungry) is practice software for dietitians and nutritionists, with a free app for their clients. It runs on the web, on iPhone (App Store) and on Android (Google Play). Facts below were last checked on #{@updated}.

    ## Facts

    #{facts}

    ## Pages

    - [What M3Hungry does](#{base}/en/features): this list as a web page
    - [For nutritionists](#{base}/en/for-nutritionists): the practice software and its pricing
    - [Pricing for nutritionists](#{base}/en/for-nutritionists#pricing): the Pro plan price, and the free plan for clients
    - [Pricing for people planning their own meals](#{base}/en/eat-well#pricing): the free plan and M3Hungry Plus
    - [Find a nutritionist](#{base}/en/nutritionists): the public directory
    - [Foods](#{base}/en/foods): nutrition data per food, from USDA FoodData Central
    - [About](#{base}/en/about): who runs M3Hungry
    - [How our data works](#{base}/en/methodology): sources and limits of the data
    - [iPhone app](#{AppLinks.ios_base_url()})
    - [Android app](#{AppLinks.android_base_url()})
    """
  end

  # ── The facts ───────────────────────────────────────────────────────────────

  defp fact(:what, :en) do
    f(
      "what",
      "What is M3Hungry?",
      "M3Hungry (also written m3hungry or Mehungry) is practice software for dietitians and nutritionists, with a free app for their clients. A nutritionist gets a public profile page, online booking, client records, meal planning and a research assistant. A client follows the plan, logs meals and measurements, and books and pays for sessions. It runs in the browser at www.m3hungry.com and as an iPhone app and an Android app.",
      "Practice software for nutritionists with a free client app"
    )
  end

  defp fact(:what, :el) do
    f(
      "what",
      "Τι είναι το M3Hungry;",
      "Το M3Hungry (γράφεται και m3hungry ή Mehungry) είναι λογισμικό για το γραφείο του διαιτολόγου-διατροφολόγου, με δωρεάν εφαρμογή για τους πελάτες του. Ο διατροφολόγος έχει δημόσια σελίδα προφίλ, ηλεκτρονικές κρατήσεις, φακέλους πελατών, διατροφικά πλάνα και βοηθό βιβλιογραφίας. Ο πελάτης ακολουθεί το πλάνο, καταγράφει γεύματα και μετρήσεις, κλείνει και πληρώνει συνεδρίες. Λειτουργεί στον browser στο www.m3hungry.com και ως εφαρμογή για iPhone και Android.",
      "Λογισμικό γραφείου για διατροφολόγους με δωρεάν εφαρμογή πελάτη"
    )
  end

  defp fact(:apps, :en) do
    f(
      "apps",
      "Does M3Hungry have an iOS app and an Android app?",
      "Yes. M3Hungry has an iPhone (iOS) app on the Apple App Store (#{AppLinks.ios_base_url()}) and an Android app on Google Play (#{AppLinks.android_base_url()}). Both are free to download. The same account also works in any web browser.",
      "iPhone (iOS) app on the App Store, Android app on Google Play, and web"
    )
  end

  defp fact(:apps, :el) do
    f(
      "apps",
      "Έχει το M3Hungry εφαρμογή για iOS και Android;",
      "Ναι. Το M3Hungry έχει εφαρμογή για iPhone (iOS) στο App Store της Apple (#{AppLinks.ios_base_url()}) και εφαρμογή για Android στο Google Play (#{AppLinks.android_base_url()}). Και οι δύο κατεβαίνουν δωρεάν. Ο ίδιος λογαριασμός λειτουργεί και σε οποιονδήποτε browser.",
      "Εφαρμογή iPhone (iOS) στο App Store, εφαρμογή Android στο Google Play και web"
    )
  end

  defp fact(:payments, lang) do
    if Professionals.consultation_payments_enabled?(), do: payments(lang)
  end

  defp fact(:calendar, :en) do
    if google_calendar?() do
      f(
        "calendar",
        "Does M3Hungry sync with Google Calendar and other calendars?",
        "Yes. A nutritionist can connect Google Calendar for two-way sync: accepted appointments are added to their Google Calendar as events, with a Google Meet link for online sessions, and the times they are busy in Google Calendar are blocked so clients cannot book them. Every confirmed or rescheduled appointment also sends the client an email with a standard .ics calendar invite, which opens in Apple Calendar, Outlook and any other calendar app.",
        "Two-way Google Calendar sync, plus .ics invites for Apple Calendar and Outlook"
      )
    else
      f(
        "calendar",
        "Does M3Hungry work with my calendar app?",
        "Yes. Every confirmed or rescheduled appointment sends the client an email with a standard .ics calendar invite, which opens in Google Calendar, Apple Calendar, Outlook and any other calendar app.",
        ".ics calendar invites for Google Calendar, Apple Calendar and Outlook"
      )
    end
  end

  defp fact(:calendar, :el) do
    if google_calendar?() do
      f(
        "calendar",
        "Συγχρονίζεται το M3Hungry με το Google Calendar και άλλα ημερολόγια;",
        "Ναι. Ο διατροφολόγος μπορεί να συνδέσει το Google Calendar για αμφίδρομο συγχρονισμό: τα ραντεβού που αποδέχεται προστίθενται στο Google Calendar του ως συμβάντα, με σύνδεσμο Google Meet για τις διαδικτυακές συνεδρίες, και οι ώρες που είναι απασχολημένος στο Google Calendar κλειδώνουν ώστε να μην μπορούν να κλειστούν από πελάτες. Κάθε ραντεβού που επιβεβαιώνεται ή αλλάζει ώρα στέλνει επίσης στον πελάτη email με τυπική πρόσκληση .ics, που ανοίγει στο Apple Calendar, στο Outlook και σε κάθε άλλη εφαρμογή ημερολογίου.",
        "Αμφίδρομος συγχρονισμός με Google Calendar και προσκλήσεις .ics για Apple Calendar και Outlook"
      )
    else
      f(
        "calendar",
        "Συνεργάζεται το M3Hungry με την εφαρμογή ημερολογίου μου;",
        "Ναι. Κάθε ραντεβού που επιβεβαιώνεται ή αλλάζει ώρα στέλνει στον πελάτη email με τυπική πρόσκληση .ics, που ανοίγει στο Google Calendar, στο Apple Calendar, στο Outlook και σε κάθε άλλη εφαρμογή ημερολογίου.",
        "Προσκλήσεις .ics για Google Calendar, Apple Calendar και Outlook"
      )
    end
  end

  defp fact(:booking, :en) do
    f(
      "booking",
      "Can clients book appointments online?",
      "Yes. Each nutritionist has a public profile page that search engines can index, with their weekly availability. A client picks a free slot and sends a request; the nutritionist accepts or declines, and can let returning clients book instantly. The nutritionist gets an email for each request, the client gets a confirmation email, and both get a reminder 24 hours before the session. Appointments can be rescheduled by dragging them in the nutritionist's calendar. A client can move their own upcoming appointment to another free time, up to 24 hours before it and at most twice; the nutritionist accepts the new time unless the client may book instantly. An appointment paid online by card is moved by the nutritionist. A nutritionist can also turn on email reminders, each off until chosen: to themselves, a set number of hours after a session with a client that has no visit note yet; to a client who has given consent to share health information and has logged nothing on their calendar for a set number of days, once until they log again; and a monthly list of clients with no visit in 30 days or more.",
      "Public profile page with online appointment booking and 24-hour reminders"
    )
  end

  defp fact(:booking, :el) do
    f(
      "booking",
      "Μπορούν οι πελάτες να κλείσουν ραντεβού ηλεκτρονικά;",
      "Ναι. Κάθε διατροφολόγος έχει δημόσια σελίδα προφίλ, που εμφανίζεται στις μηχανές αναζήτησης, με την εβδομαδιαία διαθεσιμότητά του. Ο πελάτης διαλέγει ελεύθερη ώρα και στέλνει αίτημα· ο διατροφολόγος το αποδέχεται ή το απορρίπτει, και μπορεί να αφήνει τους παλιούς πελάτες να κλείνουν απευθείας. Ο διατροφολόγος λαμβάνει email για κάθε αίτημα, ο πελάτης λαμβάνει email επιβεβαίωσης, και οι δύο λαμβάνουν υπενθύμιση 24 ώρες πριν από τη συνεδρία. Ο διατροφολόγος αλλάζει ώρα σε ένα ραντεβού σύροντάς το στο ημερολόγιό του. Ο πελάτης μπορεί να αλλάξει ο ίδιος την ώρα ενός επερχόμενου ραντεβού του σε άλλη ελεύθερη ώρα, έως 24 ώρες πριν και το πολύ δύο φορές· ο διατροφολόγος αποδέχεται τη νέα ώρα, εκτός αν ο πελάτης μπορεί να κλείνει απευθείας. Την ώρα ενός ραντεβού που πληρώθηκε με κάρτα την αλλάζει ο διατροφολόγος. Ο διατροφολόγος μπορεί επίσης να ενεργοποιήσει υπενθυμίσεις με email, καθεμία ανενεργή μέχρι να την επιλέξει: στον ίδιο, ορισμένες ώρες μετά από συνεδρία με πελάτη που δεν έχει ακόμη σημειώσεις επίσκεψης· σε πελάτη που έχει δώσει συγκατάθεση να μοιράζεται πληροφορίες υγείας και δεν έχει καταγράψει τίποτα στο ημερολόγιό του για ορισμένες ημέρες, μία φορά μέχρι να καταγράψει ξανά· και μηνιαία λίστα με τους πελάτες χωρίς επίσκεψη εδώ και 30 ημέρες ή περισσότερο.",
      "Δημόσια σελίδα προφίλ με ηλεκτρονικές κρατήσεις και υπενθύμιση 24 ωρών"
    )
  end

  defp fact(:video, :en) do
    f(
      "video",
      "Does M3Hungry support online (video) consultations?",
      "Yes. A session can be in person or online. For an online session the nutritionist adds a video link, or lets M3Hungry create a Google Meet link when their Google Calendar is connected. The link is in the confirmation email, in the calendar invite and in the client's app.",
      "Online video sessions with a meeting link in the invite and the app"
    )
  end

  defp fact(:video, :el) do
    f(
      "video",
      "Υποστηρίζει το M3Hungry διαδικτυακές συνεδρίες (βιντεοκλήση);",
      "Ναι. Μια συνεδρία γίνεται στο γραφείο ή διαδικτυακά. Για διαδικτυακή συνεδρία ο διατροφολόγος βάζει έναν σύνδεσμο βιντεοκλήσης, ή αφήνει το M3Hungry να φτιάξει σύνδεσμο Google Meet όταν έχει συνδέσει το Google Calendar. Ο σύνδεσμος υπάρχει στο email επιβεβαίωσης, στην πρόσκληση ημερολογίου και στην εφαρμογή του πελάτη.",
      "Διαδικτυακές συνεδρίες με σύνδεσμο στην πρόσκληση και στην εφαρμογή"
    )
  end

  defp fact(:records, :en) do
    f(
      "records",
      "What client records does a nutritionist keep in M3Hungry?",
      "Each client has a file with their dietary history, intake questionnaire, diagnoses (chosen from a list of health conditions), allergies and intolerances, visit notes and body measurements per visit (weight, body fat, waist, muscle mass and circumferences). BMI, BMR and daily energy need are calculated automatically; for a child aged 2 to 17 the file uses WHO BMI-for-age and the IOM energy requirement, and in pregnancy it adds the IOM extra energy for the trimester. The nutritionist edits their own questionnaire (text, number and choice questions, in English and Greek) and clients fill it in themselves. The nutritionist can send the questionnaire together with the invitation; the client gives consent and then answers it. The client file has a timeline that lists visits, past appointments, plans sent, messages, payments, documents added, lab values recorded and questionnaire and consent events in one list, newest first. The nutritionist can attach documents to a client's file — lab results, referrals and other PDFs or images, up to 10 MB each — kept in private storage, opened only by that nutritionist through short-lived links, not shown to the client in the app or on printouts, and included, as links that work for 7 days, in the copy of the file a past client downloads. The nutritionist can record lab values for common markers (fasting and 1-hour glucose, HbA1c, cholesterol, LDL, HDL, triglycerides, creatinine, eGFR, potassium, phosphorus, ferritin, vitamin D, TSH and haemoglobin) by date, each in one fixed unit, and see a trend per marker; lab values are not shown to the client in the app or on printouts, and are included in the copy of the file a past client downloads. The file keeps an access log the nutritionist can read: when the file or one of its printable pages was opened, when it was changed or exported, and by which account, kept for 24 months. Existing records can be imported from a CSV file, and a file can be printed.",
      "Client records: dietary history, diagnoses, allergies, visit notes, measurements and an editable questionnaire"
    )
  end

  defp fact(:records, :el) do
    f(
      "records",
      "Τι φάκελο πελάτη κρατά ο διατροφολόγος στο M3Hungry;",
      "Κάθε πελάτης έχει φάκελο με διατροφικό ιστορικό, ερωτηματολόγιο λήψης ιστορικού, διαγνώσεις (από λίστα παθήσεων), αλλεργίες και δυσανεξίες, σημειώσεις επισκέψεων και σωματικές μετρήσεις ανά επίσκεψη (βάρος, λίπος, μέση, μυϊκή μάζα και περιφέρειες). Ο ΔΜΣ, ο βασικός μεταβολισμός και οι ημερήσιες ενεργειακές ανάγκες υπολογίζονται αυτόματα· για παιδί από 2 έως 17 ετών ο φάκελος χρησιμοποιεί τον ΔΜΣ ανά ηλικία κατά ΠΟΥ και τις ενεργειακές ανάγκες κατά IOM, και στην εγκυμοσύνη προσθέτει την επιπλέον ενέργεια του τριμήνου κατά IOM. Ο διατροφολόγος διαμορφώνει το δικό του ερωτηματολόγιο (ερωτήσεις κειμένου, αριθμού και επιλογών, στα Ελληνικά και στα Αγγλικά) και ο πελάτης το συμπληρώνει μόνος του. Ο διατροφολόγος μπορεί να στείλει το ερωτηματολόγιο μαζί με την πρόσκληση· ο πελάτης δίνει τη συγκατάθεσή του και μετά απαντά. Ο φάκελος έχει χρονικό που δείχνει σε μία λίστα, από το πιο πρόσφατο, τις επισκέψεις, τα ραντεβού που πέρασαν, τα πλάνα που στάλθηκαν, τα μηνύματα, τις πληρωμές, τα έγγραφα που προστέθηκαν, τις εργαστηριακές τιμές που καταγράφηκαν και τα γεγονότα ερωτηματολογίου και συγκατάθεσης. Ο διατροφολόγος μπορεί να επισυνάψει έγγραφα στον φάκελο του πελάτη — εργαστηριακές εξετάσεις, παραπεμπτικά και άλλα αρχεία PDF ή εικόνες, έως 10 MB το καθένα — που φυλάσσονται σε ιδιωτικό χώρο αποθήκευσης, ανοίγουν μόνο από αυτόν τον διατροφολόγο μέσω συνδέσμων σύντομης διάρκειας, δεν εμφανίζονται στον πελάτη μέσα στην εφαρμογή ούτε στις εκτυπώσεις, και περιλαμβάνονται, ως σύνδεσμοι που λειτουργούν για 7 ημέρες, στο αντίγραφο του φακέλου που κατεβάζει ένας πρώην πελάτης. Ο διατροφολόγος καταγράφει εργαστηριακές τιμές για συνήθεις δείκτες (γλυκόζη νηστείας και 1 ώρα μετά το γεύμα, HbA1c, χοληστερόλη, LDL, HDL, τριγλυκερίδια, κρεατινίνη, eGFR, κάλιο, φώσφορο, φερριτίνη, βιταμίνη D, TSH και αιμοσφαιρίνη) ανά ημερομηνία, ο καθένας σε μία σταθερή μονάδα, και βλέπει την πορεία κάθε δείκτη· οι εργαστηριακές τιμές δεν εμφανίζονται στον πελάτη μέσα στην εφαρμογή ούτε στις εκτυπώσεις, και περιλαμβάνονται στο αντίγραφο του φακέλου που κατεβάζει ένας πρώην πελάτης. Ο φάκελος κρατά ιστορικό πρόσβασης που διαβάζει ο διατροφολόγος: πότε άνοιξε ο φάκελος ή μια εκτυπώσιμη σελίδα του, πότε άλλαξε ή εξήχθη, και από ποιον λογαριασμό· κρατιέται για 24 μήνες. Υπάρχοντες φάκελοι εισάγονται από αρχείο CSV, και ο φάκελος τυπώνεται.",
      "Φάκελος πελάτη: διατροφικό ιστορικό, διαγνώσεις, αλλεργίες, σημειώσεις, μετρήσεις και ερωτηματολόγιο που διαμορφώνεται"
    )
  end

  defp fact(:plans, :en) do
    f(
      "plans",
      "How does meal planning work in M3Hungry?",
      "A nutritionist builds a client's week by hand, applies one of their saved templates, or asks the AI assistant for a draft. A week with meals can be saved as a template and applied to another client. The draft uses recipes whose nutrition is calculated from USDA FoodData Central, follows the client's diet and leaves out the allergies recorded on their file, as well as a recorded lactose intolerance or coeliac disease. The nutritionist can set a dietary phase on the file (low-residue, low-FODMAP, chronic kidney disease stages 3–4, gestational diabetes or low salt) and new drafts follow it. On the plan page the nutritionist sees each day's vitamins and minerals; for an adult client they are compared with European daily reference values (EFSA, or the EU food-label reference values when the client's sex is not on file), and the nutritionist chooses which ones to watch. The recipe catalogue includes everyday Greek dishes. An AI draft reaches the client only after the nutritionist approves it. Each week the nutritionist sends to a client is kept in a history on the client's file; the nutritionist can view a past week and reopen it as a new draft for another week. Once the client has given consent to share health information, the nutritionist sees on the client's file, for each of the last 8 weeks, how many of the meals they planned the client marked as eaten in the app. The plan appears on the client's calendar in the app and can be printed as a handout, with the client's food exchanges when the nutritionist has set them, under the practice's letterhead (the practice's logo when one is uploaded, name, registration number and contact details). When the nutritionist has set the client's food exchanges, on the web calendar the client can swap a food their nutritionist planned for another food from the same group of the nutritionist's exchange lists, in the amount that counts the same; once the client has given consent to share health information, the nutritionist sees what it replaced.",
      "Meal plans: templates, AI drafts the nutritionist approves, dietary phases, printable handout"
    )
  end

  defp fact(:plans, :el) do
    f(
      "plans",
      "Πώς φτιάχνονται τα διατροφικά πλάνα στο M3Hungry;",
      "Ο διατροφολόγος φτιάχνει την εβδομάδα του πελάτη με το χέρι, εφαρμόζει ένα από τα αποθηκευμένα πρότυπά του ή ζητά ένα προσχέδιο από τον βοηθό τεχνητής νοημοσύνης. Μια εβδομάδα με γεύματα αποθηκεύεται ως πρότυπο και εφαρμόζεται σε άλλον πελάτη. Το προσχέδιο χρησιμοποιεί συνταγές με διατροφική ανάλυση υπολογισμένη από το USDA FoodData Central, ακολουθεί τη διατροφή του πελάτη και αφήνει έξω τις αλλεργίες που είναι γραμμένες στον φάκελό του, όπως και τη δυσανεξία στη λακτόζη ή την κοιλιοκάκη όταν είναι σημειωμένες. Ο διατροφολόγος μπορεί να ορίσει στον φάκελο διατροφική φάση (χαμηλών υπολειμμάτων, χαμηλή σε FODMAP, χρόνια νεφρική νόσος σταδίων 3–4, διαβήτης κύησης ή χαμηλό αλάτι) και τα νέα προσχέδια την ακολουθούν. Στη σελίδα του πλάνου ο διατροφολόγος βλέπει τις βιταμίνες και τα μέταλλα κάθε ημέρας· για ενήλικο πελάτη συγκρίνονται με ευρωπαϊκές ημερήσιες τιμές αναφοράς (της EFSA, ή τις τιμές αναφοράς της ευρωπαϊκής επισήμανσης τροφίμων όταν το φύλο του πελάτη δεν είναι καταχωρισμένο), και ο διατροφολόγος διαλέγει ποια από αυτά θα παρακολουθεί. Ο κατάλογος συνταγών περιλαμβάνει καθημερινά ελληνικά φαγητά. Ένα προσχέδιο του βοηθού φτάνει στον πελάτη μόνο αφού το εγκρίνει ο διατροφολόγος. Κάθε εβδομάδα που στέλνει ο διατροφολόγος σε έναν πελάτη κρατιέται σε ιστορικό στον φάκελο του πελάτη· ο διατροφολόγος μπορεί να δει μια παλιά εβδομάδα και να την ανοίξει ξανά ως νέο προσχέδιο για άλλη εβδομάδα. Αφού ο πελάτης δώσει συγκατάθεση να μοιράζεται πληροφορίες υγείας, ο διατροφολόγος βλέπει στον φάκελό του, για καθεμία από τις τελευταίες 8 εβδομάδες, πόσα από τα γεύματα που προγραμμάτισε σημείωσε ο πελάτης ως φαγωμένα στην εφαρμογή. Το πλάνο εμφανίζεται στο ημερολόγιο του πελάτη στην εφαρμογή και τυπώνεται ως έντυπο, με τα ισοδύναμα του πελάτη όταν ο διατροφολόγος τα έχει ορίσει, και με τα στοιχεία του γραφείου στην κεφαλίδα (το λογότυπο του γραφείου όταν έχει ανέβει, όνομα, αριθμός μητρώου και στοιχεία επικοινωνίας). Όταν ο διατροφολόγος έχει ορίσει τα ισοδύναμα του πελάτη, στο ημερολόγιο του ιστότοπου ο πελάτης μπορεί να αλλάξει ένα τρόφιμο που προγραμμάτισε ο διατροφολόγος με άλλο τρόφιμο της ίδιας ομάδας από τους πίνακες ισοδυνάμων του διατροφολόγου, στην ποσότητα που μετρά το ίδιο· αφού ο πελάτης δώσει συγκατάθεση να μοιράζεται πληροφορίες υγείας, ο διατροφολόγος βλέπει τι αντικατέστησε.",
      "Διατροφικά πλάνα: πρότυπα, προσχέδια AI που εγκρίνει ο διατροφολόγος, διατροφικές φάσεις, εκτυπώσιμο έντυπο"
    )
  end

  defp fact(:progress, :en) do
    f(
      "progress",
      "How does a nutritionist follow client progress?",
      "The measurements entered on the client's file, at the intake and at each visit, build a history: a card for each measurement with the change since the first reading, and a chart over time. While a new visit is being entered, each measurement shows the change since the last visit. The nutritionist records the client's goal on the file: a goal in words, whether the aim is to lose, maintain or gain weight, and an ideal weight. The weight chart draws the ideal weight as a goal line and reads the change against that aim. On the client's calendar the nutritionist sees the meals the client logged themselves, marked apart from the planned ones, once the client has given consent to share health information (without it, only the meals the nutritionist planned and the client has not changed), and each day's energy against the client's calorie target, and its protein, carbohydrate and fat against the macro targets the nutritionist set. The nutritionist can print a progress report for the client, or save it as PDF: the goal, a chart for each measurement and the change from visit to visit, in English or Greek, under the practice's letterhead. A client who has given consent sees the measurements their nutritionist recorded in their own account, and a client who tracks measurements on their own can choose to share that record with the nutritionist. A client can also choose to share individual progress photos with their nutritionist, after agreeing to share health data, and stop sharing them at any time.",
      "Progress: measurement history and charts, goals, and the client's logged meals against the calorie target"
    )
  end

  defp fact(:progress, :el) do
    f(
      "progress",
      "Πώς παρακολουθεί ο διατροφολόγος την πρόοδο του πελάτη;",
      "Οι μετρήσεις που καταχωρίζονται στον φάκελο του πελάτη, στη λήψη ιστορικού και σε κάθε επίσκεψη, φτιάχνουν ιστορικό: μια κάρτα για κάθε μέτρηση με τη μεταβολή από την πρώτη καταγραφή, και διάγραμμα της πορείας στον χρόνο. Την ώρα που καταχωρίζεται μια νέα επίσκεψη, κάθε μέτρηση δείχνει τη μεταβολή από την προηγούμενη επίσκεψη. Ο διατροφολόγος γράφει στον φάκελο τον στόχο του πελάτη: τον στόχο με λόγια, αν ζητούμενο είναι η απώλεια, η διατήρηση ή η αύξηση βάρους, και το ιδανικό βάρος. Το διάγραμμα βάρους δείχνει το ιδανικό βάρος ως γραμμή στόχου και διαβάζει τη μεταβολή με βάση αυτή την κατεύθυνση. Στο ημερολόγιο του πελάτη ο διατροφολόγος βλέπει τα γεύματα που κατέγραψε ο ίδιος ο πελάτης, σημειωμένα ξεχωριστά από τα προγραμματισμένα, αφού ο πελάτης δώσει συγκατάθεση να μοιράζεται πληροφορίες υγείας (χωρίς αυτήν, μόνο τα γεύματα που προγραμμάτισε ο διατροφολόγος και δεν άλλαξε ο πελάτης), και για κάθε ημέρα την ενέργεια σε σχέση με τον θερμιδικό στόχο του πελάτη, και τις πρωτεΐνες, τους υδατάνθρακες και τα λιπαρά σε σχέση με τους στόχους μακροθρεπτικών που όρισε ο διατροφολόγος. Ο διατροφολόγος τυπώνει ή αποθηκεύει ως PDF μια αναφορά προόδου για τον πελάτη: τον στόχο, ένα διάγραμμα για κάθε μέτρηση και την αλλαγή από επίσκεψη σε επίσκεψη, στα ελληνικά ή τα αγγλικά, με τα στοιχεία του γραφείου. Ο πελάτης που έχει δώσει τη συγκατάθεσή του βλέπει στον λογαριασμό του τις μετρήσεις που κατέγραψε ο διατροφολόγος, και όποιος πελάτης κρατά δικές του μετρήσεις μπορεί να τις μοιραστεί με τον διατροφολόγο. Ο πελάτης μπορεί επίσης, αφού συμφωνήσει να μοιράζεται δεδομένα υγείας, να κοινοποιήσει στον διατροφολόγο του όποιες φωτογραφίες προόδου διαλέξει και να σταματήσει την κοινοποίηση όποτε θέλει.",
      "Πρόοδος: ιστορικό μετρήσεων και διαγράμματα, στόχοι, και τα γεύματα που κατέγραψε ο πελάτης σε σχέση με τον θερμιδικό στόχο"
    )
  end

  defp fact(:research, :en) do
    f(
      "research",
      "Does M3Hungry help with scientific evidence?",
      "Yes. The research assistant shows findings from PubMed papers for a health condition, grouped by paper and ordered by study type, each linked to its source. A nutritionist can search any PubMed paper, save it, tag it with conditions and keep notes, and a Chrome extension saves notes while reading on PubMed, PMC or a journal site.",
      "Research assistant: PubMed findings by condition, saved papers and notes"
    )
  end

  defp fact(:research, :el) do
    f(
      "research",
      "Βοηθά το M3Hungry με την επιστημονική τεκμηρίωση;",
      "Ναι. Ο βοηθός βιβλιογραφίας δείχνει ευρήματα από δημοσιεύσεις του PubMed για μια πάθηση, ομαδοποιημένα ανά δημοσίευση και ταξινομημένα κατά είδος μελέτης, το καθένα με σύνδεσμο στην πηγή του. Ο διατροφολόγος αναζητά οποιαδήποτε δημοσίευση του PubMed, την αποθηκεύει, της βάζει παθήσεις και κρατά σημειώσεις, ενώ μια επέκταση Chrome αποθηκεύει σημειώσεις την ώρα που διαβάζει στο PubMed, στο PMC ή στη σελίδα ενός περιοδικού.",
      "Βοηθός βιβλιογραφίας: ευρήματα PubMed ανά πάθηση, αποθηκευμένες δημοσιεύσεις και σημειώσεις"
    )
  end

  defp fact(:clients, :en) do
    f(
      "clients",
      "What does the client get?",
      "A free account on the web, iPhone and Android. The client sees the week their nutritionist planned, logs meals with a full nutrient breakdown, tracks weight and other measurements, books sessions, and keeps a shopping list that can be shared with their household. Client and nutritionist exchange messages inside M3Hungry. On a phone with the app installed, a new message, a ready meal plan, an appointment the nutritionist moved and the reminder before a session arrive as push notifications. If a message is still unread two minutes later, an email notice is sent as well.",
      "Free client app: plan, meal log, measurements, messages with push and email notices, shared shopping list"
    )
  end

  defp fact(:clients, :el) do
    f(
      "clients",
      "Τι έχει ο πελάτης;",
      "Δωρεάν λογαριασμό στο web, στο iPhone και στο Android. Ο πελάτης βλέπει την εβδομάδα που σχεδίασε ο διατροφολόγος του, καταγράφει γεύματα με πλήρη διατροφική ανάλυση, παρακολουθεί το βάρος και άλλες μετρήσεις, κλείνει συνεδρίες και κρατά λίστα για ψώνια που μοιράζεται με το σπίτι του. Πελάτης και διατροφολόγος ανταλλάσσουν μηνύματα μέσα στο M3Hungry. Σε κινητό με εγκατεστημένη την εφαρμογή, ένα νέο μήνυμα, ένα έτοιμο πλάνο, μια αλλαγή ώρας ραντεβού από τον διατροφολόγο και η υπενθύμιση πριν από τη συνεδρία φτάνουν ως ειδοποιήσεις. Αν ένα μήνυμα μείνει αδιάβαστο για δύο λεπτά, στέλνεται και ειδοποίηση με email.",
      "Δωρεάν εφαρμογή πελάτη: πλάνο, καταγραφή γευμάτων, μετρήσεις, μηνύματα με ειδοποιήσεις στο κινητό και με email, κοινή λίστα για ψώνια"
    )
  end

  defp fact(:pricing, lang) do
    locale = Atom.to_string(lang)
    pro_m = Pricing.display("pro", "monthly", "eur", locale)
    pro_y = Pricing.display("pro", "yearly", "eur", locale)
    plus_m = Pricing.display("m3hungry_plus", "monthly", "eur", locale)
    days = Subscriptions.nutritionist_trial_length_days()

    case lang do
      :en ->
        f(
          "pricing",
          "How much does M3Hungry cost?",
          "Nutritionists use the Pro plan: #{pro_m} a month or #{pro_y} a year, with the first #{days} days free and no contract term. Clients use M3Hungry for free. People planning their own meals can stay on the free plan or take M3Hungry Plus at #{plus_m} a month for AI recipes and meal plans. Subscriptions are paid by card through Stripe.",
          "Pro for nutritionists at #{pro_m} a month with a #{days}-day free trial; free for clients"
        )

      :el ->
        f(
          "pricing",
          "Πόσο κοστίζει το M3Hungry;",
          "Οι διατροφολόγοι δουλεύουν με το πρόγραμμα Pro: #{pro_m} τον μήνα ή #{pro_y} τον χρόνο, με τις πρώτες #{days} ημέρες δωρεάν και χωρίς δέσμευση. Οι πελάτες χρησιμοποιούν το M3Hungry δωρεάν. Όποιος σχεδιάζει μόνος του τα γεύματά του μένει στο δωρεάν πρόγραμμα ή παίρνει το M3Hungry Plus με #{plus_m} τον μήνα για συνταγές και πλάνα με AI. Οι συνδρομές πληρώνονται με κάρτα μέσω Stripe.",
          "Pro για διατροφολόγους με #{pro_m} τον μήνα και #{days} ημέρες δωρεάν· δωρεάν για τους πελάτες"
        )
    end
  end

  defp fact(:tutorials, :en) do
    f(
      "tutorials",
      "Are there video tutorials for M3Hungry?",
      "Yes. A series of #{Tutorials.count()} short video tutorials on YouTube shows the nutritionist's workspace step by step: the public profile, bookings and the appointment calendar, client files, meal planning, the research pages and payments. The videos are recorded in English and in Greek. The English playlist is at #{Tutorials.playlist_url("en")} and the Greek one at #{Tutorials.playlist_url("el")}. Inside the workspace, a page that has a tutorial links to it.",
      "Video tutorials for the nutritionist's workspace, in English and Greek"
    )
  end

  defp fact(:tutorials, :el) do
    f(
      "tutorials",
      "Υπάρχουν βίντεο με οδηγίες για το M3Hungry;",
      "Ναι. Μια σειρά από #{Tutorials.count("el")} σύντομα βίντεο στο YouTube δείχνει βήμα προς βήμα τον χώρο εργασίας του διατροφολόγου: το δημόσιο προφίλ, τις κρατήσεις και το ημερολόγιο ραντεβού, τους φακέλους πελατών, τα διατροφικά πλάνα, τις σελίδες βιβλιογραφίας και τις πληρωμές. Τα βίντεο υπάρχουν στα Ελληνικά και στα Αγγλικά. Η ελληνική λίστα βρίσκεται στο #{Tutorials.playlist_url("el")} και η αγγλική στο #{Tutorials.playlist_url("en")}. Μέσα στον χώρο εργασίας, κάθε σελίδα που έχει βίντεο οδηγιών έχει σύνδεσμο προς αυτό.",
      "Βίντεο με οδηγίες για τον χώρο εργασίας του διατροφολόγου στα Ελληνικά και στα Αγγλικά"
    )
  end

  defp fact(:languages, :en) do
    f(
      "languages",
      "Which languages does M3Hungry support?",
      "English and Greek, on the website and in both mobile apps. Emails, calendar invites and food names follow the language each person has chosen.",
      "Available in English and Greek"
    )
  end

  defp fact(:languages, :el) do
    f(
      "languages",
      "Σε ποιες γλώσσες διατίθεται το M3Hungry;",
      "Ελληνικά και Αγγλικά, στον ιστότοπο και στις δύο εφαρμογές για κινητά. Τα email, οι προσκλήσεις ημερολογίου και τα ονόματα των τροφίμων ακολουθούν τη γλώσσα που έχει διαλέξει ο καθένας.",
      "Διαθέσιμο στα Ελληνικά και στα Αγγλικά"
    )
  end

  defp fact(:privacy, :en) do
    f(
      "privacy",
      "How does M3Hungry handle client health data?",
      "Client records are health data and are handled under the EU General Data Protection Regulation (GDPR). In the app the client is asked for explicit consent before they fill in their nutritionist's questionnaire, before the measurements their nutritionist records are shown in their account, and before the meals they log, change or mark as eaten are shown to their nutritionist. The consent is recorded with its date and the version of the text the client agreed to. The client can withdraw it at any time from their nutritionist page; the withdrawal is recorded with its date, and it stops the sharing in the app without deleting what the nutritionist already keeps in their own records. A client's file is kept by their nutritionist; no other nutritionist and no other client can open it. A client who has stopped working with a nutritionist can download a copy of the file that nutritionist keeps, including lab values and documents, and ask them to delete it. Any account can turn on two-step login with an authenticator app, with one-time recovery codes. The database is in Ireland (EU) and the application servers are in London (UK). M3Hungry does not sell client data, and an account can be deleted at any time.",
      "Client health data handled under the GDPR, with recorded consent the client can withdraw"
    )
  end

  defp fact(:privacy, :el) do
    f(
      "privacy",
      "Πώς χειρίζεται το M3Hungry τα δεδομένα υγείας των πελατών;",
      "Οι φάκελοι πελατών είναι δεδομένα υγείας και η επεξεργασία τους γίνεται σύμφωνα με τον Γενικό Κανονισμό Προστασίας Δεδομένων (GDPR) της ΕΕ. Μέσα στην εφαρμογή ζητείται η ρητή συγκατάθεση του πελάτη πριν συμπληρώσει το ερωτηματολόγιο του διατροφολόγου του, πριν εμφανιστούν στον λογαριασμό του οι μετρήσεις που καταγράφει ο διατροφολόγος, και πριν εμφανιστούν στον διατροφολόγο τα γεύματα που καταγράφει, αλλάζει ή σημειώνει ως φαγωμένα. Η συγκατάθεση καταγράφεται με την ημερομηνία της και την έκδοση του κειμένου που αποδέχτηκε ο πελάτης. Ο πελάτης την ανακαλεί οποιαδήποτε στιγμή από τη σελίδα του διατροφολόγου του· η ανάκληση καταγράφεται κι αυτή με ημερομηνία, και σταματά την κοινή χρήση μέσα στην εφαρμογή χωρίς να σβήνει όσα κρατά ήδη ο διατροφολόγος στο δικό του αρχείο. Τον φάκελο ενός πελάτη τον κρατά ο διατροφολόγος του· κανένας άλλος διατροφολόγος και κανένας άλλος πελάτης δεν μπορεί να τον ανοίξει. Όταν ο πελάτης σταματήσει τη συνεργασία με έναν διατροφολόγο, μπορεί να κατεβάσει αντίγραφο του φακέλου που κρατά εκείνος, μαζί με τις εργαστηριακές τιμές και τα έγγραφα, και να του ζητήσει να τον διαγράψει. Κάθε λογαριασμός μπορεί να ενεργοποιήσει σύνδεση δύο βημάτων με εφαρμογή επαλήθευσης, με κωδικούς ανάκτησης μίας χρήσης. Η βάση δεδομένων βρίσκεται στην Ιρλανδία (ΕΕ) και οι διακομιστές της εφαρμογής στο Λονδίνο (Ηνωμένο Βασίλειο). Το M3Hungry δεν πουλά δεδομένα πελατών, και ένας λογαριασμός διαγράφεται οποιαδήποτε στιγμή.",
      "Δεδομένα υγείας πελατών σύμφωνα με τον GDPR, με καταγεγραμμένη συγκατάθεση που ανακαλείται"
    )
  end

  defp payments(:en) do
    f(
      "payments",
      "Does M3Hungry handle online payments?",
      "Yes. A client can pay for a consultation online by card when they book it. Payments run on Stripe: the card is held when the client requests the session and charged only when the nutritionist accepts, and the money is paid out to the nutritionist's own bank account through Stripe Connect. M3Hungry keeps a platform fee of 5% of the price plus €0.50. Each nutritionist picks one of three cancellation rules, each with two limits in hours before the session: 12 and 2, 24 and 4 (the default), or 48 and 12. A client who cancels at least the first limit before the session is refunded, less that fee; between the two limits, 50% is refunded; closer to the session than the second limit, nothing. The rule is shown to the client before they pay and stays with that booking even if the nutritionist later picks another. A card payment for a session marked as a no-show is not refunded. A nutritionist sets their own price list of single sessions and packages of several sessions at one price. A package is booked and paid as one item. M3Hungry keeps its balance: the nutritionist counts each later session against it, and both the nutritionist and the client see the sessions used and left. A nutritionist can also record payments taken at the practice (cash, card or bank transfer), sees a list of past sessions with no payment recorded and can email the client a reminder about one, sent only when the nutritionist chooses, and sees earnings in an analytics page, with a dated list of every payment that can be downloaded as a CSV file for a date range. A client sees the payments they have made on their nutritionist page.",
      "Online card payments for consultations through Stripe, paid out to the nutritionist"
    )
  end

  defp payments(:el) do
    f(
      "payments",
      "Γίνονται ηλεκτρονικές πληρωμές μέσα από το M3Hungry;",
      "Ναι. Ο πελάτης μπορεί να πληρώσει μια συνεδρία ηλεκτρονικά με κάρτα τη στιγμή που την κλείνει. Οι πληρωμές γίνονται μέσω Stripe: το ποσό δεσμεύεται στην κάρτα όταν ο πελάτης ζητά τη συνεδρία και χρεώνεται μόνο όταν ο διατροφολόγος την αποδεχτεί, και τα χρήματα καταλήγουν στον τραπεζικό λογαριασμό του διατροφολόγου μέσω Stripe Connect. Το M3Hungry κρατά προμήθεια 5% της τιμής συν 0,50 €. Κάθε διατροφολόγος επιλέγει έναν από τρεις κανόνες ακύρωσης, καθένας με δύο όρια σε ώρες πριν από τη συνεδρία: 12 και 2, 24 και 4 (ο προεπιλεγμένος) ή 48 και 12. Αν ο πελάτης ακυρώσει τουλάχιστον τόσες ώρες πριν όσες ορίζει το πρώτο όριο, παίρνει τα χρήματά του πίσω εκτός από την προμήθεια· ανάμεσα στα δύο όρια, επιστρέφεται το 50%· πιο κοντά στη συνεδρία από το δεύτερο όριο, τίποτα. Ο κανόνας εμφανίζεται στον πελάτη πριν πληρώσει και μένει σε εκείνη την κράτηση, ακόμη κι αν ο διατροφολόγος επιλέξει αργότερα άλλον. Η πληρωμή με κάρτα για συνεδρία που σημειώθηκε ως μη εμφάνιση δεν επιστρέφεται. Ο διατροφολόγος ορίζει τον δικό του τιμοκατάλογο, με μεμονωμένες συνεδρίες και πακέτα περισσότερων συνεδριών σε μία τιμή. Το πακέτο κλείνεται και πληρώνεται μία φορά, ως σύνολο. Το M3Hungry κρατά το υπόλοιπό του: ο διατροφολόγος μετρά κάθε επόμενη συνεδρία στο πακέτο, και διατροφολόγος και πελάτης βλέπουν πόσες συνεδρίες έγιναν και πόσες απομένουν. Ο διατροφολόγος μπορεί επίσης να καταγράφει πληρωμές που έγιναν στο γραφείο (μετρητά, κάρτα ή έμβασμα), βλέπει λίστα με τις συνεδρίες που έγιναν και δεν έχουν καταγραμμένη πληρωμή και μπορεί να στείλει στον πελάτη υπενθύμιση με email για κάποια από αυτές, μόνο όταν το επιλέξει ο ίδιος, και βλέπει τα έσοδά του σε σελίδα στατιστικών, με λίστα κάθε πληρωμής ανά ημερομηνία που κατεβαίνει ως αρχείο CSV για όποιο διάστημα ημερομηνιών. Ο πελάτης βλέπει τις πληρωμές που έχει κάνει στη σελίδα του διατροφολόγου του.",
      "Ηλεκτρονικές πληρωμές συνεδριών με κάρτα μέσω Stripe, με απόδοση στον διατροφολόγο"
    )
  end

  # ── The feature groups (`practice_features/1`) ──────────────────────────────
  #
  # Each group restates the facts above in short lines and links to its main
  # fact by id. Appointments also draws on `calendar`, `video` and `clients`,
  # and "Progress and messages" on `clients`. A few lines add a detail the fact
  # leaves out (the measurement sites, one client per CSV file, measurements
  # logged from an appointment); each was checked in the code. Nothing here may
  # contradict a fact or state what the code does not do; change them together.

  defp group(:records, :en) do
    g("records", "Client records", "records", [
      "A file for each client: dietary history, diagnoses chosen from a list of health conditions, allergies and intolerances, and visit notes.",
      "Body measurements at each visit: weight, body fat, waist, hip, muscle mass, and arm, thigh and calf circumferences. BMI, BMR and daily energy need are calculated.",
      "For a child aged 2 to 17 the file uses WHO BMI-for-age and the IOM energy requirement. In pregnancy it adds the IOM extra energy for the trimester.",
      "A questionnaire the nutritionist edits (text, number and choice questions, in English and Greek). Clients fill it in themselves, after giving consent. It can be sent together with the invitation.",
      "A timeline in the client file: visits, past appointments, plans sent, messages, payments, documents added, lab values recorded and questionnaire and consent events in one list, newest first.",
      "Documents in the client file: lab results, referrals and other PDFs or images, up to 10 MB each, in private storage. Only the nutritionist opens them, through short-lived links; not shown to the client in the app or on printouts, and included, as links that work for 7 days, in the copy of the file a past client downloads.",
      "Lab values in the client file: fasting and 1-hour glucose, HbA1c, lipids, creatinine, eGFR, potassium, phosphorus, ferritin, vitamin D, TSH and haemoglobin, recorded by date in one fixed unit each, with a trend per marker. Not shown to the client in the app or on printouts; included in the copy of the file a past client downloads.",
      "An access log in the client file: when the file or one of its printable pages was opened, when it was changed or exported, and by which account. Kept for 24 months.",
      "A client's earlier record can be imported from a CSV file, one client per file. A client's file can be printed or saved as PDF. The nutritionist can download their client list, one client's visits with measurements, and one client's lab values, as CSV files."
    ])
  end

  defp group(:records, :el) do
    g("records", "Φάκελος πελάτη", "records", [
      "Φάκελος για κάθε πελάτη: διατροφικό ιστορικό, διαγνώσεις από λίστα παθήσεων, αλλεργίες και δυσανεξίες, και σημειώσεις επισκέψεων.",
      "Σωματικές μετρήσεις σε κάθε επίσκεψη: βάρος, λίπος, μέση, ισχία, μυϊκή μάζα και περιφέρειες βραχίονα, μηρού και γάμπας. Ο ΔΜΣ, ο βασικός μεταβολισμός και οι ημερήσιες ενεργειακές ανάγκες υπολογίζονται αυτόματα.",
      "Για παιδί από 2 έως 17 ετών ο φάκελος χρησιμοποιεί τον ΔΜΣ ανά ηλικία κατά ΠΟΥ και τις ενεργειακές ανάγκες κατά IOM. Στην εγκυμοσύνη προσθέτει την επιπλέον ενέργεια του τριμήνου κατά IOM.",
      "Ερωτηματολόγιο που διαμορφώνει ο διατροφολόγος (ερωτήσεις κειμένου, αριθμού και επιλογών, στα Ελληνικά και στα Αγγλικά). Ο πελάτης το συμπληρώνει μόνος του, αφού δώσει τη συγκατάθεσή του. Μπορεί να σταλεί μαζί με την πρόσκληση.",
      "Χρονικό στον φάκελο του πελάτη: επισκέψεις, ραντεβού που πέρασαν, πλάνα που στάλθηκαν, μηνύματα, πληρωμές, έγγραφα που προστέθηκαν, εργαστηριακές τιμές που καταγράφηκαν και γεγονότα ερωτηματολογίου και συγκατάθεσης σε μία λίστα, από το πιο πρόσφατο.",
      "Έγγραφα στον φάκελο του πελάτη: εργαστηριακές εξετάσεις, παραπεμπτικά και άλλα αρχεία PDF ή εικόνες, έως 10 MB το καθένα, σε ιδιωτικό χώρο αποθήκευσης. Τα ανοίγει μόνο ο διατροφολόγος, μέσω συνδέσμων σύντομης διάρκειας· δεν εμφανίζονται στον πελάτη μέσα στην εφαρμογή ούτε στις εκτυπώσεις, και περιλαμβάνονται, ως σύνδεσμοι που λειτουργούν για 7 ημέρες, στο αντίγραφο του φακέλου που κατεβάζει ένας πρώην πελάτης.",
      "Εργαστηριακές τιμές στον φάκελο του πελάτη: γλυκόζη νηστείας και 1 ώρα μετά το γεύμα, HbA1c, λιπίδια, κρεατινίνη, eGFR, κάλιο, φώσφορος, φερριτίνη, βιταμίνη D, TSH και αιμοσφαιρίνη, ανά ημερομηνία, ο καθένας σε μία σταθερή μονάδα, με την πορεία κάθε δείκτη. Δεν εμφανίζονται στον πελάτη μέσα στην εφαρμογή ούτε στις εκτυπώσεις· περιλαμβάνονται στο αντίγραφο του φακέλου που κατεβάζει ένας πρώην πελάτης.",
      "Ιστορικό πρόσβασης στον φάκελο του πελάτη: πότε άνοιξε ο φάκελος ή μια εκτυπώσιμη σελίδα του, πότε άλλαξε ή εξήχθη, και από ποιον λογαριασμό. Κρατιέται για 24 μήνες.",
      "Ο παλαιότερος φάκελος ενός πελάτη εισάγεται από αρχείο CSV, ένας πελάτης ανά αρχείο. Ο φάκελος ενός πελάτη τυπώνεται ή αποθηκεύεται ως PDF. Ο διατροφολόγος κατεβάζει τη λίστα των πελατών του, τις επισκέψεις ενός πελάτη με τις μετρήσεις και τις εργαστηριακές τιμές ενός πελάτη, ως αρχεία CSV."
    ])
  end

  defp group(:appointments, :en) do
    calendar? = google_calendar?()

    g(
      "appointments",
      "Appointments",
      "booking",
      [
        "A public profile page with the weekly availability. A client picks a free slot and sends a request; the nutritionist accepts or declines.",
        "Returning clients can be allowed to book without waiting for approval.",
        "The client gets a confirmation email with a calendar invite (.ics). Both sides get a reminder 24 hours before the session, by email and as a notification on the phone when the mobile app is installed.",
        "Optional email reminders: a visit note not yet written after a session, a client who has given consent to share health information and has logged nothing for some days, and a monthly list of clients not seen in 30 days or more.",
        "The nutritionist moves an appointment by dragging it in the calendar; the client is told the new time by email, with a new calendar invite.",
        "A client can move their own upcoming appointment to another free time from their nutritionist page, up to 24 hours before it and at most twice. The nutritionist is told by email and accepts the new time, unless the client may book instantly. An appointment paid online by card is moved by the nutritionist.",
        if(calendar?,
          do:
            "Sessions in person or online. For an online session the nutritionist adds a video link, or a Google Meet link is created when Google Calendar is connected.",
          else:
            "Sessions in person or online. For an online session the nutritionist adds a video link."
        ),
        if(calendar?,
          do:
            "Optional two-way Google Calendar sync: accepted appointments appear in Google Calendar, and the times the nutritionist is busy there cannot be booked."
        ),
        "The visit's measurements can be recorded straight from the appointment.",
        "A nutritionist can mark a session the client did not attend as a no-show."
      ]
    )
  end

  defp group(:appointments, :el) do
    calendar? = google_calendar?()

    g(
      "appointments",
      "Ραντεβού",
      "booking",
      [
        "Δημόσια σελίδα προφίλ με την εβδομαδιαία διαθεσιμότητα. Ο πελάτης διαλέγει ελεύθερη ώρα και στέλνει αίτημα· ο διατροφολόγος το αποδέχεται ή το απορρίπτει.",
        "Οι παλιοί πελάτες μπορούν να κλείνουν απευθείας, αν το επιτρέψει ο διατροφολόγος.",
        "Ο πελάτης λαμβάνει email επιβεβαίωσης με πρόσκληση ημερολογίου (.ics). Και οι δύο πλευρές λαμβάνουν υπενθύμιση 24 ώρες πριν από τη συνεδρία, με email και με ειδοποίηση στο κινητό όταν έχουν εγκατεστημένη την εφαρμογή.",
        "Προαιρετικές υπενθυμίσεις με email: σημειώσεις επίσκεψης που δεν γράφτηκαν μετά από συνεδρία, πελάτης που έχει δώσει συγκατάθεση να μοιράζεται πληροφορίες υγείας και δεν έχει καταγράψει τίποτα για κάποιες ημέρες, και μηνιαία λίστα πελατών που δεν έχετε δει 30 ημέρες ή περισσότερο.",
        "Ο διατροφολόγος αλλάζει ώρα σε ένα ραντεβού σύροντάς το στο ημερολόγιο· ο πελάτης ενημερώνεται για τη νέα ώρα με email, με νέα πρόσκληση ημερολογίου.",
        "Ο πελάτης μπορεί να αλλάξει ο ίδιος την ώρα ενός επερχόμενου ραντεβού του σε άλλη ελεύθερη ώρα από τη σελίδα του διατροφολόγου του, έως 24 ώρες πριν και το πολύ δύο φορές. Ο διατροφολόγος ενημερώνεται με email και αποδέχεται τη νέα ώρα, εκτός αν ο πελάτης μπορεί να κλείνει απευθείας. Την ώρα ενός ραντεβού που πληρώθηκε με κάρτα την αλλάζει ο διατροφολόγος.",
        if(calendar?,
          do:
            "Συνεδρίες στο γραφείο ή διαδικτυακά. Για διαδικτυακή συνεδρία ο διατροφολόγος βάζει σύνδεσμο βιντεοκλήσης, ή δημιουργείται σύνδεσμος Google Meet όταν έχει συνδέσει το Google Calendar.",
          else:
            "Συνεδρίες στο γραφείο ή διαδικτυακά. Για διαδικτυακή συνεδρία ο διατροφολόγος βάζει σύνδεσμο βιντεοκλήσης."
        ),
        if(calendar?,
          do:
            "Προαιρετικός αμφίδρομος συγχρονισμός με το Google Calendar: τα ραντεβού που γίνονται αποδεκτά εμφανίζονται στο Google Calendar, και οι ώρες που ο διατροφολόγος είναι απασχολημένος εκεί δεν είναι διαθέσιμες για κράτηση."
        ),
        "Οι μετρήσεις της επίσκεψης καταχωρίζονται απευθείας από το ραντεβού.",
        "Ο διατροφολόγος μπορεί να σημειώσει ως μη εμφάνιση μια συνεδρία στην οποία ο πελάτης δεν ήρθε."
      ]
    )
  end

  defp group(:plans, :en) do
    g("plans", "Meal planning", "plans", [
      "A client's week is built by hand, from a saved template, or from an AI draft. A week with meals can be saved as a template and applied to another client.",
      "An AI draft reaches the client only after the nutritionist approves it.",
      "Each week sent to a client is kept in a history on the client's file; a past week can be viewed and reopened as a new draft for another week.",
      "Once the client has given consent to share health information, the nutritionist sees on the client's file, for each of the last 8 weeks, how many of the meals they planned the client marked as eaten in the app.",
      "Drafts are filtered by ingredient name for the allergies recorded on the client's file, and for a recorded lactose intolerance or coeliac disease. A draft that still holds one is flagged before approval. The filter works on names, so the nutritionist still reads every meal before approving.",
      "Dietary phases set on the file and followed by new drafts: low-residue, low-FODMAP, chronic kidney disease stages 3–4, gestational diabetes, low salt.",
      "Each day's vitamins and minerals on the plan page; for an adult client they are compared with European reference values.",
      "Recipe nutrition is calculated from USDA FoodData Central values.",
      "The plan appears on the client's calendar in the app and prints as a handout, with the client's food exchanges when they are set, under the practice's letterhead (the practice's logo when one is uploaded, name, registration number and contact details).",
      "With food exchanges set, the client can swap a planned food on the web calendar for another from the same group of the nutritionist's exchange lists, in the amount that counts the same; with the client's consent to share health information, the nutritionist sees what it replaced."
    ])
  end

  defp group(:plans, :el) do
    g("plans", "Διατροφικά πλάνα", "plans", [
      "Η εβδομάδα του πελάτη φτιάχνεται με το χέρι, από αποθηκευμένο πρότυπο ή από προσχέδιο του βοηθού τεχνητής νοημοσύνης. Μια εβδομάδα με γεύματα αποθηκεύεται ως πρότυπο και εφαρμόζεται σε άλλον πελάτη.",
      "Ένα προσχέδιο του βοηθού φτάνει στον πελάτη μόνο αφού το εγκρίνει ο διατροφολόγος.",
      "Κάθε εβδομάδα που στέλνεται σε έναν πελάτη κρατιέται σε ιστορικό στον φάκελο του πελάτη· μια παλιά εβδομάδα μπορεί να προβληθεί και να ανοίξει ξανά ως νέο προσχέδιο για άλλη εβδομάδα.",
      "Αφού ο πελάτης δώσει συγκατάθεση να μοιράζεται πληροφορίες υγείας, ο διατροφολόγος βλέπει στον φάκελό του, για καθεμία από τις τελευταίες 8 εβδομάδες, πόσα από τα γεύματα που προγραμμάτισε σημείωσε ο πελάτης ως φαγωμένα στην εφαρμογή.",
      "Τα προσχέδια φιλτράρονται, με βάση τα ονόματα των υλικών, για τις αλλεργίες που είναι γραμμένες στον φάκελο του πελάτη, όπως και για τη δυσανεξία στη λακτόζη ή την κοιλιοκάκη όταν είναι σημειωμένες. Ένα προσχέδιο που περιέχει κάποια από αυτές επισημαίνεται πριν από την έγκριση. Το φίλτρο δουλεύει με ονόματα, γι' αυτό ο διατροφολόγος διαβάζει κάθε γεύμα πριν εγκρίνει.",
      "Διατροφικές φάσεις που ορίζονται στον φάκελο και τις ακολουθούν τα νέα προσχέδια: χαμηλών υπολειμμάτων, χαμηλή σε FODMAP, χρόνια νεφρική νόσος σταδίων 3–4, διαβήτης κύησης, χαμηλό αλάτι.",
      "Οι βιταμίνες και τα μέταλλα κάθε ημέρας στη σελίδα του πλάνου· για ενήλικο πελάτη συγκρίνονται με ευρωπαϊκές τιμές αναφοράς.",
      "Η διατροφική ανάλυση των συνταγών υπολογίζεται από τις τιμές του USDA FoodData Central.",
      "Το πλάνο εμφανίζεται στο ημερολόγιο του πελάτη στην εφαρμογή και τυπώνεται ως έντυπο, με τα ισοδύναμα του πελάτη όταν έχουν οριστεί, και με τα στοιχεία του γραφείου στην κεφαλίδα (το λογότυπο του γραφείου όταν έχει ανέβει, όνομα, αριθμός μητρώου και στοιχεία επικοινωνίας).",
      "Όταν έχουν οριστεί ισοδύναμα, ο πελάτης μπορεί στο ημερολόγιο του ιστότοπου να αλλάξει ένα τρόφιμο του πλάνου με άλλο της ίδιας ομάδας από τους πίνακες ισοδυνάμων του διατροφολόγου, στην ποσότητα που μετρά το ίδιο· με τη συγκατάθεση του πελάτη να μοιράζεται πληροφορίες υγείας, ο διατροφολόγος βλέπει τι αντικατέστησε."
    ])
  end

  defp group(:progress, :en) do
    g("progress", "Progress and messages", "progress", [
      "Measurement history for each client: a card for each measurement and a chart over time.",
      "While a visit is being entered, each measurement shows the change since the last visit.",
      "The client's goal on the file: a goal in words, whether the aim is to lose, maintain or gain weight, and an ideal weight, drawn as a goal line on the weight chart.",
      "The nutritionist can print a progress report for the client, or save it as PDF: the goal, a chart for each measurement and the change from visit to visit, in English or Greek, under the practice's letterhead.",
      "On the client's calendar the nutritionist sees the meals the client logged, marked apart from the planned ones, once the client has given consent to share health information, and each day's energy against the calorie target and its protein, carbohydrate and fat against the macro targets the nutritionist set.",
      "A client can share chosen progress photos with their nutritionist, after agreeing to share health data, and stop sharing them at any time.",
      "Client and nutritionist exchange messages inside M3Hungry; a message left unread is followed by an email notice."
    ])
  end

  defp group(:progress, :el) do
    g("progress", "Πρόοδος και μηνύματα", "progress", [
      "Ιστορικό μετρήσεων για κάθε πελάτη: μια κάρτα για κάθε μέτρηση και διάγραμμα της πορείας στον χρόνο.",
      "Την ώρα που καταχωρίζεται μια επίσκεψη, κάθε μέτρηση δείχνει τη μεταβολή από την προηγούμενη επίσκεψη.",
      "Ο στόχος του πελάτη στον φάκελο: ο στόχος με λόγια, αν ζητούμενο είναι η απώλεια, η διατήρηση ή η αύξηση βάρους, και το ιδανικό βάρος, που φαίνεται ως γραμμή στόχου στο διάγραμμα βάρους.",
      "Ο διατροφολόγος τυπώνει ή αποθηκεύει ως PDF μια αναφορά προόδου για τον πελάτη: τον στόχο, ένα διάγραμμα για κάθε μέτρηση και την αλλαγή από επίσκεψη σε επίσκεψη, στα ελληνικά ή τα αγγλικά, με τα στοιχεία του γραφείου.",
      "Στο ημερολόγιο του πελάτη ο διατροφολόγος βλέπει τα γεύματα που κατέγραψε ο πελάτης, σημειωμένα ξεχωριστά από τα προγραμματισμένα, αφού ο πελάτης δώσει συγκατάθεση να μοιράζεται πληροφορίες υγείας, και την ενέργεια κάθε ημέρας σε σχέση με τον θερμιδικό στόχο, και τις πρωτεΐνες, τους υδατάνθρακες και τα λιπαρά της σε σχέση με τους στόχους μακροθρεπτικών που όρισε ο διατροφολόγος.",
      "Ο πελάτης μπορεί να κοινοποιήσει στον διατροφολόγο του όποιες φωτογραφίες προόδου διαλέξει, αφού συμφωνήσει να μοιράζεται δεδομένα υγείας, και να σταματήσει την κοινοποίηση όποτε θέλει.",
      "Πελάτης και διατροφολόγος ανταλλάσσουν μηνύματα μέσα στο M3Hungry· ένα μήνυμα που μένει αδιάβαστο ακολουθείται από ειδοποίηση με email."
    ])
  end

  defp group(:payments, :en) do
    g("payments", "Payments", "payments", [
      "A client can pay for a session online by card when booking it. The card is held at the request and charged only when the nutritionist accepts.",
      "Payments run on Stripe and the money goes to the nutritionist's own bank account. M3Hungry keeps 5% of the price plus €0.50.",
      "A price list of single sessions and packages of several sessions at one price. A package is booked and paid as one item. M3Hungry keeps its balance: the nutritionist counts each later session against it, and both the nutritionist and the client see the sessions used and left.",
      "Payments taken at the practice (cash, card or bank transfer) can be recorded on the session, and past sessions with no payment recorded are listed; the nutritionist can email the client a reminder about one.",
      "Earnings are shown on an analytics page, with a dated list of every payment (client, service, amount, platform fee, net) that can be downloaded as a CSV file for a date range. A client sees the payments they have made on their nutritionist page."
    ])
  end

  defp group(:payments, :el) do
    g("payments", "Πληρωμές", "payments", [
      "Ο πελάτης μπορεί να πληρώσει μια συνεδρία ηλεκτρονικά με κάρτα τη στιγμή που την κλείνει. Το ποσό δεσμεύεται στην κάρτα με το αίτημα και χρεώνεται μόνο όταν ο διατροφολόγος το αποδεχτεί.",
      "Οι πληρωμές γίνονται μέσω Stripe και τα χρήματα καταλήγουν στον τραπεζικό λογαριασμό του διατροφολόγου. Το M3Hungry κρατά 5% της τιμής συν 0,50 €.",
      "Τιμοκατάλογος με μεμονωμένες συνεδρίες και πακέτα περισσότερων συνεδριών σε μία τιμή. Το πακέτο κλείνεται και πληρώνεται μία φορά, ως σύνολο. Το M3Hungry κρατά το υπόλοιπό του: ο διατροφολόγος μετρά κάθε επόμενη συνεδρία στο πακέτο, και διατροφολόγος και πελάτης βλέπουν πόσες συνεδρίες έγιναν και πόσες απομένουν.",
      "Οι πληρωμές που έγιναν στο γραφείο (μετρητά, κάρτα ή έμβασμα) καταγράφονται στη συνεδρία, και οι συνεδρίες που έγιναν χωρίς καταγραμμένη πληρωμή εμφανίζονται σε λίστα· ο διατροφολόγος μπορεί να στείλει στον πελάτη υπενθύμιση με email για κάποια από αυτές.",
      "Τα έσοδα φαίνονται σε σελίδα στατιστικών, με λίστα κάθε πληρωμής ανά ημερομηνία (πελάτης, υπηρεσία, ποσό, προμήθεια πλατφόρμας, καθαρό), που κατεβαίνει ως αρχείο CSV για όποιο διάστημα ημερομηνιών. Ο πελάτης βλέπει τις πληρωμές που έχει κάνει στη σελίδα του διατροφολόγου του."
    ])
  end

  defp group(:privacy, :en) do
    g("privacy", "Privacy", "privacy", [
      "Client records are health data, handled under the EU General Data Protection Regulation (GDPR).",
      "The client's consent is recorded with its date and the version of the text they agreed to. Until they give it, their nutritionist does not see the meals they log, change or mark as eaten. They can withdraw it at any time, and the withdrawal is recorded as well.",
      "A client's file is kept by their nutritionist; no other nutritionist and no other client can open it.",
      "A client who has stopped working with a nutritionist can download a copy of the file that nutritionist keeps, including lab values and documents, and ask them to delete it.",
      "Any account can turn on two-step login with an authenticator app, with one-time recovery codes.",
      "M3Hungry does not sell client data, and an account can be deleted at any time."
    ])
  end

  defp group(:privacy, :el) do
    g("privacy", "Προστασία δεδομένων", "privacy", [
      "Οι φάκελοι πελατών είναι δεδομένα υγείας και η επεξεργασία τους γίνεται σύμφωνα με τον Γενικό Κανονισμό Προστασίας Δεδομένων (GDPR) της ΕΕ.",
      "Η συγκατάθεση του πελάτη καταγράφεται με την ημερομηνία της και την έκδοση του κειμένου που αποδέχτηκε. Μέχρι να τη δώσει, ο διατροφολόγος του δεν βλέπει τα γεύματα που καταγράφει, αλλάζει ή σημειώνει ως φαγωμένα. Την ανακαλεί οποιαδήποτε στιγμή, και η ανάκληση καταγράφεται κι αυτή.",
      "Τον φάκελο ενός πελάτη τον κρατά ο διατροφολόγος του· κανένας άλλος διατροφολόγος και κανένας άλλος πελάτης δεν μπορεί να τον ανοίξει.",
      "Όταν ο πελάτης σταματήσει τη συνεργασία με έναν διατροφολόγο, μπορεί να κατεβάσει αντίγραφο του φακέλου που κρατά εκείνος, μαζί με τις εργαστηριακές τιμές και τα έγγραφα, και να του ζητήσει να τον διαγράψει.",
      "Κάθε λογαριασμός μπορεί να ενεργοποιήσει σύνδεση δύο βημάτων με εφαρμογή επαλήθευσης, με κωδικούς ανάκτησης μίας χρήσης.",
      "Το M3Hungry δεν πουλά δεδομένα πελατών, και ένας λογαριασμός διαγράφεται οποιαδήποτε στιγμή."
    ])
  end

  defp google_calendar?, do: Application.get_env(:mehungry, :google_calendar_sync) == true

  defp f(id, question, answer, feature),
    do: %{id: id, question: question, answer: answer, feature: feature}

  defp g(id, title, fact, points),
    do: %{id: id, title: title, fact: fact, points: Enum.reject(points, &is_nil/1)}
end
