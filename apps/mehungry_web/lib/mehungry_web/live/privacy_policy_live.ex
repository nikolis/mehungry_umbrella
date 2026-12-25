defmodule MehungryWeb.PrivacyPolicyLive do
  use MehungryWeb, :live_view

  # This route is outside every live_session, so it attaches the visit counter
  # itself. Without it the layout's VisitEngagement hook pushes
  # "mh:visit_engaged" at a view with no handler and the page crashes on the
  # reader's first click or scroll.
  on_mount MehungryWeb.SessionMetrics

  # NOTE FOR THE OPERATOR: this is a GDPR Art. 13/14 privacy notice drafted from
  # the codebase (operator details filled: Nikolaos Galerakis, Greece). It should
  # still be reviewed by a qualified data-protection lawyer before being relied
  # upon in production, and the substantive risks (health claims, Art. 9 basis,
  # erasure cascade) in docs/implementation/legal/legal_review_2026-10.md remain open.

  @last_updated "20 December 2026"

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, last_updated: @last_updated)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-ink text-parchment">
      <div class="mx-auto max-w-3xl px-6 py-16">
        <p class="text-sm font-semibold uppercase tracking-wider text-paprika">Legal</p>
        <h1 class="mt-2 font-display text-4xl leading-tight text-parchment">Privacy Policy</h1>
        <p class="mt-3 text-sm text-parchment-dim">
          Last updated: {@last_updated}
        </p>
        <nav class="mt-4 flex flex-wrap gap-x-4 gap-y-1 text-sm" aria-label="Legal documents">
          <a href="/terms" class="text-paprika underline-offset-2 hover:underline">Terms of Service</a>
          <a href="/cookies" class="text-paprika underline-offset-2 hover:underline">Cookie Policy</a>
          <a href="/legal" class="text-paprika underline-offset-2 hover:underline">Legal Notice</a>
        </nav>

        <div class="mt-8 rounded-xl border border-ink-panel2 bg-ink-panel p-5 text-sm leading-relaxed text-parchment-dim">
          This notice explains what personal data M3Hungry collects, why, who we share it with,
          how long we keep it, and the rights you have under the EU General Data Protection
          Regulation (GDPR). M3Hungry is a food, recipe and nutrition platform available on the
          web and as a mobile app. Creating an account and using the app — including onboarding —
          involves only your account details and dietary preferences; we do not collect health or
          body-measurement data at sign-up. Health data arises only from optional features — chiefly
          nutritionist client records — and is collected only with your <strong class="text-parchment">explicit consent</strong>, never during normal sign-up or
          onboarding. We treat it with extra care — see <a
            href="#health-data"
            class="text-paprika hover:underline"
          >section 4</a>.
        </div>

        <.toc entries={[
          {"who-we-are", "1. Who we are (data controller)"},
          {"data-we-collect", "2. What data we collect"},
          {"why-and-legal-basis", "3. Why we use it & legal bases"},
          {"health-data", "4. Health data (special category)"},
          {"sharing", "5. Who we share data with"},
          {"transfers", "6. International transfers"},
          {"retention", "7. How long we keep data"},
          {"your-rights", "8. Your rights"},
          {"ai", "9. Automated processing & AI"},
          {"cookies", "10. Cookies & analytics"},
          {"children", "11. Children"},
          {"changes", "12. Changes to this notice"},
          {"contact", "13. How to contact us / complain"}
        ]} />

        <.section id="who-we-are" title="1. Who we are (data controller)">
          <p>
            The controller responsible for your personal data is the individual sole trader
            operating M3Hungry:
          </p>
          <ul class="mt-3 list-none space-y-1 rounded-lg border border-ink-panel2 bg-ink-panel px-4 py-3 text-parchment">
            <li><span class="text-parchment-dim">Operator:</span> Nikolaos Galerakis</li>
            <li><span class="text-parchment-dim">Address:</span> Kalonykti, Greece</li>
            <li>
              <span class="text-parchment-dim">Contact:</span>
              <a href="mailto:nikolisgal@gmail.com" class="text-paprika hover:underline">nikolisgal@gmail.com</a>
            </li>
          </ul>
          <p class="mt-3">
            For some features we act jointly with, or on behalf of, other parties — most notably
            nutritionists who keep client records on the platform (see <a
              href="#health-data"
              class="text-paprika hover:underline"
            >section 4</a>).
          </p>
        </.section>

        <.section id="data-we-collect" title="2. What data we collect">
          <p>Depending on how you use M3Hungry, we may process:</p>
          <.policy_table rows={[
            {"Account data",
             "Email, password (hashed), display name, and — if you sign in with Facebook, Google or Instagram — the basic profile fields that provider returns."},
            {"Profile & preferences",
             "Dietary preferences, diet type, survey answers, daily calorie target, and any health-condition badges you choose to opt into."},
            {"Content you create",
             "Recipes, comments, votes, posts, meal plans, shopping baskets, images and media you upload."},
            {"Shared shopping lists",
             "If you share a shopping list, the people you invite who accept can see and change its items, and see your display name and profile picture next to what you add or tick off (never your email). If you invite someone by email, we use that address to send the invitation and keep it with the invitation so you can see and revoke it."},
            {"Nutritionist client records",
             "If you are (or are a client of) a nutritionist: intake data such as height, weight, BMI/BMR/TDEE, goals, free-text notes and consultation notes, and the lab values and documents (such as lab reports) your nutritionist records or attaches."},
            {"Google Calendar (nutritionists, only if you connect it)",
             "Access and refresh tokens for your Google Calendar, and the start and end times of the busy periods in it. See \"Google Calendar\" below."},
            {"Research notes browser extension (nutritionists, only if you install and connect it)",
             "The identifiers of the scientific paper on the page you are reading (PMID, PMCID or DOI), the passages you mark, the notes you write and the address of the page where you wrote them. See \"Research notes browser extension\" below."},
            {"Moderation records",
             "If you report a recipe, comment or user: what you reported, the reason you chose, any note you add, and a copy of the reported text as it was at that moment. If you block a user: the fact that you blocked them. The person you report or block is never told it was you."},
            {"Payment data",
             "Subscription tier and billing status. Card details are handled directly by Stripe — we do not store full card numbers."},
            {"Usage & device data",
             "If you accept analytics cookies, Google Analytics processes usage data (pages visited, referrer, approximate location, device/browser type). We ourselves keep only an anonymous daily session counter that stores no IP, cookie or identifier."},
            {"Sign-up attribution",
             "When you create an account: which campaign link first brought you to the site (UTM campaign labels, the landing page, the referring website's domain) and — only if you accepted cookies — the ad-click identifier (Google Ads gclid, Facebook fbclid). Used to measure which marketing campaigns lead to sign-ups; deleted with your account."},
            {"Crash & error diagnostics (mobile app)",
             "When the mobile app crashes or hits an unexpected error, we send a diagnostic report to our error-monitoring provider (Sentry): the app version, your device model and operating system, and a technical stack trace. Sentry derives an approximate, city-level location from your network connection. We configure Sentry so that it does not store your IP address and does not attach your name, email or account identity to the report."}
          ]} />

          <div id="google-calendar" class="mt-5">
            <h3 class="font-semibold text-parchment">Google Calendar</h3>
            <p class="mt-2">
              A nutritionist can choose to connect their Google Calendar from their appointments page.
              Nothing is read from or written to Google Calendar unless they do. When connected, we use
              Google's permissions for two things only:
            </p>
            <ul class="mt-2 list-disc space-y-2 pl-5">
              <li>
                <strong class="text-parchment">Adding sessions to the nutritionist's calendar</strong>
                (<code>calendar.events.owned</code>). When a session is confirmed we create an event in their
                calendar with the session title, the client's name, the time, the location or a Google
                Meet link, and any note on the booking. The client's email address is added as a guest,
                so Google sends the client the invitation. We change or delete that event when the
                session is moved, cancelled or declined. We do not read, change or delete any other
                event in the calendar.
              </li>
              <li>
                <strong class="text-parchment">Keeping the booking page free of clashes</strong>
                (<code>calendar.freebusy</code>). Every 20 minutes we ask Google when the nutritionist
                is busy over the next 8 weeks. We receive and store only the start and end times of
                busy periods, never event titles, descriptions, guests or locations, and use them only
                to hide those times from the nutritionist's booking page.
              </li>
            </ul>
            <p class="mt-2">
              We store the access tokens and the busy times. We do not sell this data, use it for
              advertising, share it with anyone except as needed to provide these two features, or use
              it to develop or train AI models. Our staff do not read it, except with the
              nutritionist's permission, for security, or when the law requires it.
            </p>
            <p class="mt-2">
              Disconnecting Google Calendar on the appointments page, or deleting the account, deletes
              the tokens and the stored busy times straight away. Events already added to the calendar
              stay there and belong to the nutritionist. Access can also be removed at any time from <a
                href="https://myaccount.google.com/permissions"
                class="text-paprika hover:underline"
                rel="noopener"
                target="_blank"
              >your Google Account permissions</a>.
            </p>
            <p class="mt-2">
              M3Hungry's use and transfer of information received from Google APIs adheres to the <a
                href="https://developers.google.com/terms/api-services-user-data-policy"
                class="text-paprika hover:underline"
                rel="noopener"
                target="_blank"
              >Google API Services User Data Policy</a>, including the Limited Use requirements.
            </p>
          </div>

          <div id="browser-extension" class="mt-5">
            <h3 class="font-semibold text-parchment">Research notes browser extension</h3>
            <p class="mt-2">
              "m3hungry Research Notes" is an optional extension for Chrome, Edge and Brave. It lets
              a nutritionist mark a passage in a scientific paper and write a note about it, which is
              kept in their research library on M3Hungry. It sends us nothing until the nutritionist
              connects it to their account, and it has one purpose only: keeping research notes on
              scientific papers.
            </p>
            <p class="mt-2">When connected, the extension sends us:</p>
            <ul class="mt-2 list-disc space-y-2 pl-5">
              <li>
                <strong class="text-parchment">The paper's identifiers</strong>
                (PMID, PMCID or DOI), read from the page address and the page's citation tags, when a
                page opens. We use them to show the notes already written on that paper. This happens
                only on PubMed, PubMed Central and Europe PMC, and on other sites only after the
                nutritionist has switched the extension on for them in the browser.
              </li>
              <li>
                <strong class="text-parchment">What the nutritionist saves</strong>: the marked
                passage (up to 2,000 characters), up to 200 characters of the text before and after
                it so the passage can be found again, the note they write, and the address of the
                page.
              </li>
            </ul>
            <p class="mt-2">
              The extension does not send the rest of the page's text, and it sends nothing from pages
              that are not a scientific paper. We do not keep a list of the papers you open: the
              identifiers are used to look up your notes and are kept only when you save the paper
              or write a note on it. It keeps a connection token and
              the account's name in the browser's extension storage. That token can reach only the
              research notes and saved papers of the account. It cannot reach clients, messages,
              appointments or any other data.
            </p>
            <p class="mt-2">
              Notes are private to the nutritionist who wrote them. We do not sell this data, use it
              for advertising or to judge creditworthiness, share it with anyone except as needed to
              provide the feature, or use it to develop or train AI models. Our staff do not read
              it, except with the nutritionist's permission, for security, or when the law requires
              it.
            </p>
            <p class="mt-2">
              A connection ends after 90 days, when the nutritionist presses Disconnect in the
              extension or "Disconnect all" on the extension's page in their workspace, or when
              they change their password. Removing the extension deletes what it kept in the
              browser. Notes and saved papers stay in the research library until the nutritionist
              deletes them or their account.
            </p>
            <p class="mt-2">
              The extension's use of information adheres to the <a
                href="https://developer.chrome.com/docs/webstore/program-policies/user-data-faq"
                class="text-paprika hover:underline"
                rel="noopener"
                target="_blank"
              >Chrome Web Store User Data Policy</a>, including the Limited Use requirements.
            </p>
          </div>
        </.section>

        <.section id="why-and-legal-basis" title="3. Why we use it & legal bases">
          <p>We only process personal data where we have a legal basis under GDPR Art. 6:</p>
          <.policy_table rows={[
            {"Provide the service",
             "Performance of our contract with you (Art. 6(1)(b)) — accounts, recipes, meal plans, baskets, subscriptions."},
            {"Keep the service secure",
             "Legitimate interests (Art. 6(1)(f)) — fraud/abuse prevention, request-forgery protection, rate limiting."},
            {"Moderate user content",
             "Legitimate interests (Art. 6(1)(f)) and our obligations as a hosting service — reviewing reports of objectionable content, removing it, and removing accounts that post it. Reports and blocks are visible only to our administrator. We look at who has been blocked only to identify accounts that many people have blocked."},
            {"Analytics & improvement",
             "Your consent (Art. 6(1)(a)) — collected via the cookie banner; you can withdraw it at any time."},
            {"Measuring our marketing campaigns",
             "Legitimate interests (Art. 6(1)(f)) for the campaign labels recorded at sign-up; your consent (Art. 6(1)(a)) for ad-click identifiers, Google Ads conversion measurement and Microsoft Clarity. We do not use ad personalisation or remarketing."},
            {"Health-condition features & nutritionist records",
             "Your explicit consent (Art. 9(2)(a)) and/or provision of health care (Art. 9(2)(h)) — see section 4."},
            {"Nutritionist waitlist (matching you with a nutritionist)",
             "Your explicit consent (Art. 9(2)(a)) — see section 4."},
            {"Marketing / beta invitations",
             "Your consent (Art. 6(1)(a)) — e.g. the trial/beta signup; you can unsubscribe from every email."},
            {"Legal obligations",
             "Compliance with law (Art. 6(1)(c)) — e.g. tax and accounting records for paid subscriptions."}
          ]} />
        </.section>

        <.section id="health-data" title="4. Health data (special category)">
          <p>
            Nutritionist client records (and any health-condition information) are
            <strong class="text-parchment">"data concerning health"</strong>
            — a special category
            under GDPR Art. 9, which is protected more strictly. We collect this data only within an
            established nutritionist–client relationship you choose to enter, or when you ask us to
            find you a nutritionist (below); it is never requested when you create an account or
            during app onboarding.
          </p>
          <p id="nutritionist-waitlist" class="mt-3">
            <strong class="text-parchment">Nutritionist waitlist.</strong>
            If no nutritionist in our directory fits you yet, you can leave your email, city (or
            "online is fine"), language, the broad area you want help with (e.g. "blood sugar /
            diabetes") and an optional note, so we can introduce you to a suitable nutritionist when
            one joins. We store this only with your explicit consent (Art. 9(2)(a)), use it only for
            that introduction — never for marketing — and only our administrator sees it. It is
            deleted automatically 12 months after you consent, or immediately via the removal link in
            our confirmation email.
          </p>
          <ul class="mt-3 list-disc space-y-2 pl-5">
            <li>
              We process it only with your <strong class="text-parchment">explicit consent</strong>,
              or where it is necessary for the provision of care by a nutritionist you have engaged.
            </li>
            <li>
              You can withdraw that consent at any time; doing so stops future processing and you can
              delete the associated data (see <a
                href="#your-rights"
                class="text-paprika hover:underline"
              >section 8</a>).
            </li>
            <li>
              Condition-related information on M3Hungry is general nutritional information, not medical
              advice, diagnosis or treatment. See the health disclaimer in our <a
                href="/terms"
                class="text-paprika hover:underline"
              >Terms of Service</a>.
            </li>
          </ul>
        </.section>

        <.section id="sharing" title="5. Who we share data with">
          <p>
            We do <strong class="text-parchment">not sell</strong> your personal data. We share it
            only with the service providers ("sub-processors") that run the platform, each under a
            data-processing agreement and only as needed to deliver the service:
          </p>
          <.policy_table rows={[
            {"Stripe",
             "Payment processing for subscription billing and paid nutritionist consultations (Stripe Connect). For consultations, Stripe also collects nutritionists' identity and bank details directly to enable payouts, and processes clients' card payments — we never see or store full card numbers."},
            {"Supabase", "Object/media storage (images and uploads)."},
            {"Amazon Web Services (AWS)",
             "Hosting-adjacent infrastructure and the USDA seed-data import bucket."},
            {"Anthropic", "AI generation (recipes, meal plans, assistant features)."},
            {"OpenAI", "AI embeddings and cover-image generation (optional features)."},
            {"Google",
             "Sign-in (OAuth); Google Calendar for nutritionists who connect it (see section 2, \"Google Calendar\"); Google Analytics 4 and Google Ads conversion measurement (both only after you accept cookies)."},
            {"Microsoft Clarity",
             "Usage heatmaps and anonymised session replays (only after you accept cookies; form input is masked)."},
            {"Meta (Facebook / Instagram)",
             "Sign-in (OAuth) and, if you choose, social-media publishing integrations."},
            {"Pinterest", "Social-media publishing integration (only if you connect it)."},
            {"TikTok",
             "Social-media publishing integration (only if you connect it): we store the access token TikTok gives us and send the videos you choose to post."},
            {"Cloudflare Turnstile", "Bot/abuse protection on sign-up forms."},
            {"Sentry",
             "Crash and error monitoring for the mobile app, hosted in the EU region (reports are stored in the European Union). A report contains app and device diagnostics and an approximate, city-level location Sentry derives from your connection; we disable IP-address storage and attach no account identity."}
          ]} />
          <p class="mt-3">
            We may also disclose data where required by law, or to protect our rights, users or the
            public. A current list of sub-processors is maintained in our <a
              href="/legal"
              class="text-paprika hover:underline"
            >Legal Notice</a>.
          </p>
        </.section>

        <.section id="transfers" title="6. International transfers">
          <p>
            Several of the providers above (Stripe, Anthropic, OpenAI, Google, Microsoft, Meta, AWS) are
            established in, or process data in, the United States. Where personal data leaves the
            European Economic Area, we rely on an appropriate GDPR Chapter V safeguard — the
            EU–US Data Privacy Framework where the provider is certified, or EU Standard Contractual
            Clauses together with a transfer risk assessment.
          </p>
        </.section>

        <.section id="retention" title="7. How long we keep data">
          <ul class="list-disc space-y-2 pl-5">
            <li>Account and content data: for as long as your account is active.</li>
            <li>
              Analytics: handled by Google Analytics under its own retention; we keep only an anonymous, non-identifying daily session counter.
            </li>
            <li>Billing and tax records: as required by applicable accounting/tax law.</li>
            <li>
              Google Calendar tokens and busy times: until the nutritionist disconnects Google Calendar
              or deletes their account. Busy times are replaced on every refresh, so we only ever hold
              the current 8 weeks.
            </li>
            <li>
              Research notes browser extension: the connection token for 90 days at most, or until
              it is disconnected. Notes and saved papers until the nutritionist deletes them or
              their account.
            </li>
            <li>
              Moderation records: a report is deleted 12 months after we resolve it. A block lasts
              until you remove it or either account is deleted. If you delete your account, reports
              you filed are kept without your identity until they are resolved and then expire as
              above.
            </li>
            <li>
              When you delete your account, we delete or anonymise the personal data associated with
              it, except where we must retain certain records by law.
            </li>
          </ul>
        </.section>

        <.section id="your-rights" title="8. Your rights">
          <p>Under GDPR you have the right to:</p>
          <ul class="mt-3 list-disc space-y-2 pl-5">
            <li>
              <strong class="text-parchment">Access</strong> — a copy of the data we hold about you.
            </li>
            <li><strong class="text-parchment">Rectification</strong> — correct inaccurate data.</li>
            <li>
              <strong class="text-parchment">Erasure</strong>
              — delete your account and associated data.
            </li>
            <li>
              <strong class="text-parchment">Portability</strong>
              — receive your data in a portable format.
            </li>
            <li>
              <strong class="text-parchment">Restriction / objection</strong>
              — limit or object to certain processing.
            </li>
            <li>
              <strong class="text-parchment">Withdraw consent</strong>
              — at any time, without affecting prior lawful processing.
            </li>
          </ul>
          <p class="mt-3">
            You can manage your profile and delete your account from your account settings, or contact
            us (<a href="#contact" class="text-paprika hover:underline">section 13</a>) to exercise any
            right. We respond within one month.
          </p>
        </.section>

        <.section id="ai" title="9. Automated processing & AI">
          <p>
            M3Hungry uses AI to generate recipes, meal plans, images and assistant responses, and to
            power nutrition features. Content that is AI-generated is produced by automated systems and
            may contain errors; it is informational and is not a substitute for professional advice.
            We do not use your personal data to make decisions that produce legal or similarly
            significant effects about you without a lawful basis and appropriate safeguards.
          </p>
        </.section>

        <.section id="cookies" title="10. Cookies & analytics">
          <p>
            We use strictly necessary cookies to keep you logged in and secure, and — only with your
            consent — Google Analytics and Microsoft Clarity to understand how the site is used, and
            Google Ads conversion measurement to see which ads lead to sign-ups. Full details, and the
            controls to withdraw consent, are in our <a
              href="/cookies"
              class="text-paprika hover:underline"
            >Cookie Policy</a>.
          </p>
        </.section>

        <.section id="children" title="11. Children">
          <p>
            M3Hungry is not directed at children. You must be at least 16 (or the minimum digital-consent
            age in your country) to create an account. We do not knowingly collect data from children
            below that age.
          </p>
        </.section>

        <.section id="changes" title="12. Changes to this notice">
          <p>
            We may update this notice as the service evolves or the law changes. We will update the
            "last updated" date above and, for material changes, notify you through the app or by email.
          </p>
        </.section>

        <.section id="contact" title="13. How to contact us / complain">
          <p>
            For any privacy question or to exercise your rights, contact <a
              href="mailto:nikolisgal@gmail.com"
              class="text-paprika hover:underline"
            >nikolisgal@gmail.com</a>.
            You also have the right to lodge a complaint with your national data-protection authority —
            in our case the Hellenic Data Protection Authority (HDPA, <span class="whitespace-nowrap">www.dpa.gr</span>) —
            if you believe we have not handled your data lawfully.
          </p>
        </.section>
      </div>
    </div>
    """
  end

  # --- view helpers --------------------------------------------------------

  attr(:entries, :list, required: true)

  defp toc(assigns) do
    ~H"""
    <nav
      class="mt-8 rounded-xl border border-ink-panel2 bg-ink-panel/60 p-5"
      aria-label="Table of contents"
    >
      <p class="mb-2 text-xs font-semibold uppercase tracking-wider text-parchment-dim">Contents</p>
      <ol class="grid gap-x-6 gap-y-1 text-sm sm:grid-cols-2">
        <li :for={{id, label} <- @entries}>
          <a href={"#" <> id} class="text-parchment-dim transition-colors hover:text-paprika">
            {label}
          </a>
        </li>
      </ol>
    </nav>
    """
  end

  attr(:id, :string, required: true)
  attr(:title, :string, required: true)
  slot(:inner_block, required: true)

  defp section(assigns) do
    ~H"""
    <section id={@id} class="mt-10 scroll-mt-6">
      <h2 class="font-display text-2xl text-parchment">{@title}</h2>
      <div class="mt-3 space-y-3 leading-relaxed text-parchment-dim">
        {render_slot(@inner_block)}
      </div>
    </section>
    """
  end

  attr(:rows, :list, required: true)

  defp policy_table(assigns) do
    ~H"""
    <div class="mt-3 overflow-x-auto">
      <table class="w-full border-collapse text-sm">
        <tbody>
          <tr :for={{label, desc} <- @rows} class="border-b border-ink-panel2 align-top">
            <td class="w-1/3 py-3 pr-4 font-medium text-parchment">{label}</td>
            <td class="py-3 text-parchment-dim">{desc}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end
end
