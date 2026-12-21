defmodule Mehungry.Accounts.UserNotifier do
  @moduledoc false

  import Swoosh.Email
  require Logger
  alias Mehungry.Mailer

  # The M3Hungry mark is served as a hosted PNG rather than inline SVG — Gmail
  # and Outlook strip SVG from email, so an <img> is the only reliable logo.
  defp brand_header do
    """
    <img src="https://www.m3hungry.com/images/m3hungry_icon_192.png"
         width="76" height="76" alt="M3Hungry"
         style="display:block;border:0;outline:none;text-decoration:none;border-radius:18px;" />
    """
  end

  defp wordmark do
    """
    <div style="font-family:Georgia,'Times New Roman',serif;font-size:30px;
                font-weight:700;letter-spacing:1px;color:#F4EEDD;line-height:1;">
      M3<span style="color:#E8622C;">HUNGRY</span>
    </div>
    <div style="font-family:'Helvetica Neue',Helvetica,Arial,sans-serif;
                font-size:11px;letter-spacing:3px;color:#8FDDCE;margin-top:8px;">
      ANALYZE &#x2022; SHARE &#x2022; CONNECT
    </div>
    """
  end

  defp fallback_link_note("el"),
    do: "Αν το κουμπί δεν λειτουργεί, αντιγράψτε αυτόν τον σύνδεσμο στο πρόγραμμα περιήγησής σας:"

  defp fallback_link_note(_),
    do: "If the button doesn't work, paste this link into your browser:"

  defp html_layout(title, subtitle, greeting, body, cta_label, cta_url, footer_note, lang \\ "en") do
    """
    <!DOCTYPE html>
    <html lang="#{lang}">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width,initial-scale=1.0">
      <title>#{title}</title>
    </head>
    <body style="margin:0;padding:0;background-color:#17140F;font-family:'Helvetica Neue',Helvetica,Arial,sans-serif;">
      <table width="100%" cellpadding="0" cellspacing="0" role="presentation"
             style="background-color:#17140F;">
        <tr>
          <td align="center" style="padding:48px 16px;">
            <table width="100%" cellpadding="0" cellspacing="0" role="presentation"
                   style="max-width:480px;">

              <!-- Logo -->
              <tr>
                <td align="center" style="padding-bottom:16px;">
                  #{brand_header()}
                </td>
              </tr>

              <!-- Wordmark -->
              <tr>
                <td align="center" style="padding-bottom:28px;">
                  #{wordmark()}
                </td>
              </tr>

              <!-- Title -->
              <tr>
                <td align="center" style="padding-bottom:6px;">
                  <h1 style="margin:0;font-family:Georgia,'Times New Roman',serif;color:#F4EEDD;font-size:26px;font-weight:700;letter-spacing:-0.2px;">
                    #{title}
                  </h1>
                </td>
              </tr>

              <!-- Subtitle -->
              <tr>
                <td align="center" style="padding-bottom:32px;">
                  <p style="margin:0;color:#8FDDCE;font-size:15px;">#{subtitle}</p>
                </td>
              </tr>

              <!-- Card -->
              <tr>
                <td style="background-color:#211D16;border:1px solid #2B2619;border-radius:20px;padding:32px 28px;">

                  <p style="margin:0 0 14px;color:#F4EEDD;font-size:15px;line-height:1.65;">
                    #{greeting}
                  </p>
                  <p style="margin:0 0 30px;color:#A9A08C;font-size:14px;line-height:1.7;">
                    #{body}
                  </p>

                  <!-- CTA button -->
                  <table width="100%" cellpadding="0" cellspacing="0" role="presentation">
                    <tr>
                      <td align="center" style="padding-bottom:28px;">
                        <a href="#{cta_url}"
                           style="display:inline-block;background-color:#E8622C;color:#17140F;
                                  text-decoration:none;font-weight:700;font-size:15px;
                                  padding:14px 36px;border-radius:9999px;
                                  border:1px solid #E8622C;">
                          #{cta_label}
                        </a>
                      </td>
                    </tr>
                  </table>

                  <!-- Fallback link -->
                  <p style="margin:0 0 4px;color:#6E6554;font-size:12px;">
                    #{fallback_link_note(lang)}
                  </p>
                  <p style="margin:0;">
                    <a href="#{cta_url}"
                       style="color:#E8622C;font-size:12px;word-break:break-all;text-decoration:none;">
                      #{cta_url}
                    </a>
                  </p>

                </td>
              </tr>

              <!-- Footer -->
              <tr>
                <td align="center" style="padding-top:28px;">
                  <p style="margin:0;color:#6E6554;font-size:12px;line-height:1.6;">
                    M3Hungry &mdash; #{footer_note}
                  </p>
                </td>
              </tr>

            </table>
          </td>
        </tr>
      </table>
    </body>
    </html>
    """
  end

  defp deliver(recipient, subject, text, html) do
    email =
      new()
      |> to(recipient)
      |> from({"M3Hungry", "noreply@m3hungry.com"})
      |> subject(subject)
      |> text_body(text)
      |> html_body(html)

    case Mailer.deliver(email) do
      {:ok, _metadata} ->
        {:ok, email}

      {:error, reason} ->
        # Surface delivery failures (e.g. Mailgun rejecting a recipient or the
        # sending domain not being verified) instead of dropping them silently —
        # otherwise "no email arrived" is undiagnosable. Callers decide whether
        # to tell the user; this always logs the reason.
        Logger.error(
          "[UserNotifier] failed to deliver #{inspect(subject)} to #{inspect(recipient)}: " <>
            inspect(reason)
        )

        {:error, reason}
    end
  end

  @doc """
  Send the account-confirmation email. `locale` ("en"/"el") selects the
  language — our audience is overwhelmingly Greek, so an English-only email was
  a likely cause of signups never confirming.
  """
  def deliver_confirmation_instructions(user, url, locale \\ "en")

  def deliver_confirmation_instructions(user, url, "el") do
    text = """
    Γεια σας #{user.email},

    Καλώς ήρθατε στο Mehungry! Επιβεβαιώστε τον λογαριασμό σας επισκεπτόμενοι τον παρακάτω σύνδεσμο:

    #{url}

    Ο σύνδεσμος λήγει σε 7 ημέρες. Αν δεν δημιουργήσατε λογαριασμό, μπορείτε να αγνοήσετε αυτό το email.
    """

    html =
      html_layout(
        "Επιβεβαιώστε τον λογαριασμό σας",
        "Ένα κλικ πριν εξερευνήσετε περισσότερα",
        "Γεια σας #{user.email},",
        "Καλώς ήρθατε στο Mehungry! Επιβεβαιώστε τον λογαριασμό σας πατώντας το κουμπί παρακάτω. Ο σύνδεσμος λήγει σε 7 ημέρες.",
        "Επιβεβαίωση λογαριασμού",
        url,
        "Αν δεν δημιουργήσατε λογαριασμό, μπορείτε να αγνοήσετε αυτό το email με ασφάλεια.",
        "el"
      )

    deliver(user.email, "Επιβεβαιώστε τον λογαριασμό σας στο Mehungry", text, html)
  end

  def deliver_confirmation_instructions(user, url, _locale) do
    text = """
    Hi #{user.email},

    Welcome to Mehungry! Please confirm your account by visiting the link below:

    #{url}

    This link expires in 7 days. If you didn't create an account, you can ignore this email.
    """

    html =
      html_layout(
        "Confirm your account",
        "One click away from exploring more",
        "Hi #{user.email},",
        "Welcome to Mehungry! Please confirm your account by clicking the button below. This link expires in 7 days.",
        "Confirm my account",
        url,
        "If you didn't create an account, you can safely ignore this email."
      )

    deliver(user.email, "Confirm your Mehungry account", text, html)
  end

  def deliver_reset_password_instructions(user, url) do
    text = """
    Hi #{user.email},

    You can reset your password by visiting the URL below:

    #{url}

    If you didn't request this change, please ignore this.
    """

    html =
      html_layout(
        "Reset your password",
        "We'll get you back in no time",
        "Hi #{user.email},",
        "You requested a password reset for your Mehungry account. Click the button below to choose a new password. This link expires in 24 hours.",
        "Reset password",
        url,
        "If you didn't request a password reset, you can safely ignore this email."
      )

    deliver(user.email, "Reset your Mehungry password", text, html)
  end

  def deliver_update_email_instructions(user, url) do
    text = """
    Hi #{user.email},

    You can change your email by visiting the URL below:

    #{url}

    If you didn't request this change, please ignore this.
    """

    html =
      html_layout(
        "Update your email",
        "Confirm your new email address",
        "Hi #{user.email},",
        "You requested an email address change on your Mehungry account. Click the button below to confirm your new address.",
        "Confirm new email",
        url,
        "If you didn't request this change, you can safely ignore this email."
      )

    deliver(user.email, "Update your Mehungry email", text, html)
  end

  # ── Android beta opt-in invite ───────────────────────────────────────────────

  @doc """
  Default opt-in URL for the Android closed-testing programme, read from
  `config :mehungry, :android_beta`. The admin UI lets you override it per-send.
  """
  def android_beta_opt_in_url do
    :mehungry
    |> Application.get_env(:android_beta, [])
    |> Keyword.get(:opt_in_url, "")
  end

  @doc "Default Google Group address the beta invite is sent to."
  def android_beta_group_email do
    :mehungry
    |> Application.get_env(:android_beta, [])
    |> Keyword.get(:group_email, "")
  end

  @doc "The current beta version/build being distributed (for send tracking)."
  def android_beta_current_version do
    :mehungry
    |> Application.get_env(:android_beta, [])
    |> Keyword.get(:current_version, "")
  end

  @doc """
  Build the branded HTML for the Android beta opt-in invite. Shared by the
  admin preview pane and `deliver_android_beta_invite/2` so what's previewed is
  exactly what's sent.

  Options:
    * `:opt_in_url` — Google Play closed-testing opt-in link (defaults to config)
    * `:intro` — optional extra paragraph of copy from the admin
  """
  def android_beta_email_html(opts \\ []) do
    opt_in_url = Keyword.get(opts, :opt_in_url) || android_beta_opt_in_url()
    intro = opts |> Keyword.get(:intro, "") |> to_string() |> String.trim()

    intro_fragment =
      if intro != "" do
        "<p style=\"margin:0 0 18px;color:#F4EEDD;font-size:15px;line-height:1.65;\">" <>
          html_escape(intro) <> "</p>"
      else
        ""
      end

    body =
      intro_fragment <>
        "You're one of the first to try the <strong style=\"color:#F4EEDD;\">Mehungry</strong> " <>
        "app on Android — still in closed testing. Tap the button below to become a tester " <>
        "on Google Play, then install the app from the Play Store page that opens. It can take " <>
        "a few minutes after opting in before the app appears in the Store."

    html_layout(
      "Test the Mehungry Android app",
      "You're invited to our closed beta",
      "Hi there,",
      body,
      "Become a tester",
      opt_in_url,
      "You're receiving this because you signed up for early access to the Mehungry app."
    )
  end

  defp android_beta_text(opts) do
    opt_in_url = Keyword.get(opts, :opt_in_url) || android_beta_opt_in_url()
    intro = opts |> Keyword.get(:intro, "") |> to_string() |> String.trim()

    intro_block = if intro != "", do: intro <> "\n\n", else: ""

    """
    Hi there,

    #{intro_block}You're invited to test the Mehungry app on Android, still in closed testing.

    1. Become a tester: #{opt_in_url}
    2. Install Mehungry from the Google Play page that opens.

    It can take a few minutes after opting in before the app appears in the Store.

    You're receiving this because you signed up for early access to the Mehungry app.
    """
  end

  @doc """
  Send the Android beta opt-in invite to `recipient` (a single address — an
  individual tester or a Google Group address, which fans out to its members).

  Options are passed through to `android_beta_email_html/1` (`:opt_in_url`,
  `:intro`).
  """
  def deliver_android_beta_invite(recipient, opts \\ []) do
    html = android_beta_email_html(opts)
    text = android_beta_text(opts)
    deliver(recipient, "You're invited to test the Mehungry Android app", text, html)
  end

  @doc """
  Welcome email sent when someone registers on the public `/trial` page, with
  the one-click unsubscribe link (`unsubscribe_url`). `platforms` is what they
  ticked: `"android"` and/or `"ios"` hand them the published app's Google Play
  / App Store link; a Web-only signup is told we'll write when there is
  something new to try (no app pitch).
  """
  def deliver_trial_welcome(recipient, unsubscribe_url, platforms \\ ["android"]) do
    platforms = List.wrap(platforms)

    stores =
      [
        {"android", "Android", "Google Play", android_app_url("trial_email")},
        {"ios", "iPhone", "the App Store", ios_app_url("trial_email")}
      ]
      |> Enum.filter(fn {key, _, _, _} -> key in platforms end)

    footer_note =
      "You signed up to hear about the Mehungry app. " <>
        "Not interested anymore? " <>
        "<a href=\"#{unsubscribe_url}\" style=\"color:#E8622C;text-decoration:underline;\">" <>
        "Unsubscribe</a>."

    {text, html} =
      case stores do
        [] ->
          text = """
          Hi there,

          Thanks for signing up! We'll email you when there is something new for
          you to try.

          In the meantime, explore Mehungry on the web: https://www.m3hungry.com

          Changed your mind? Remove yourself anytime: #{unsubscribe_url}
          """

          html =
            html_layout(
              "You're on the list!",
              "Thanks for signing up for the Mehungry app",
              "Hi there,",
              "Thanks for your interest in the <strong style=\"color:#F4EEDD;\">Mehungry</strong> " <>
                "app! We'll email you when there is something new for you to try. " <>
                "In the meantime, feel free to explore Mehungry on the web.",
              "Explore Mehungry",
              "https://www.m3hungry.com",
              footer_note
            )

          {text, html}

        [{_, first_label, _, first_url} | rest] ->
          names = Enum.map_join(stores, " and ", fn {_, label, _, _} -> label end)

          text_links =
            Enum.map_join(stores, "\n", fn {_, label, store, url} ->
              "#{label} (#{store}): #{url}"
            end)

          more_html =
            Enum.map_join(rest, "", fn {_, label, store, url} ->
              " On #{label}, get it from " <>
                "<a href=\"#{url}\" style=\"color:#E8622C;text-decoration:underline;\">" <>
                "#{store}</a>."
            end)

          text = """
          Hi there,

          Thanks for signing up! The Mehungry app is live for #{names}:

          #{text_links}

          Changed your mind? Remove yourself anytime: #{unsubscribe_url}
          """

          html =
            html_layout(
              "The app is live!",
              "Mehungry for #{names} is out",
              "Hi there,",
              "Thanks for signing up! The <strong style=\"color:#F4EEDD;\">Mehungry</strong> " <>
                "app is live — install it and sign in with your Mehungry account." <>
                more_html,
              "Get the #{first_label} app",
              first_url,
              footer_note
            )

          {text, html}
      end

    deliver(recipient, "Thanks for signing up for Mehungry", text, html)
  end

  @doc """
  Confirmation for someone who joined the nutritionist waitlist (the empty
  `/nutritionists` directory form): what we stored, why, how long, and the
  one-click removal link (`remove_url`). Localized EN/EL by `locale`.
  """
  def deliver_nutritionist_waitlist_confirmation(recipient, locale, remove_url) do
    l = if locale == "el", do: "el", else: "en"

    remove_link =
      "<a href=\"#{remove_url}\" style=\"color:#E8622C;text-decoration:underline;\">" <>
        tr(l, "Remove my request", "Διαγραφή του αιτήματός μου") <> "</a>"

    body =
      tr(
        l,
        "Thanks for telling us what you need. Nutritionists are just joining M3Hungry, " <>
          "and we'll email you to introduce one as soon as someone who fits your request " <>
          "joins. We only use your answers to match you, never for marketing, " <>
          "and we delete them after 12 months.",
        "Ευχαριστούμε που μας είπατε τι χρειάζεστε. Οι διατροφολόγοι μόλις ξεκινούν να " <>
          "εγγράφονται στο M3Hungry και θα σας γράψουμε για να σας συστήσουμε κάποιον μόλις " <>
          "εγγραφεί κάποιος που ταιριάζει στο αίτημά σας. Χρησιμοποιούμε τις απαντήσεις σας " <>
          "μόνο για την αντιστοίχιση, ποτέ για προώθηση, και τις διαγράφουμε μετά από 12 μήνες."
      )

    footer_note =
      tr(l, "Changed your mind? ", "Αλλάξατε γνώμη; ") <> remove_link <> "."

    html =
      html_layout(
        tr(l, "You're on the list", "Είστε στη λίστα"),
        tr(l, "We'll introduce you to a nutritionist", "Θα σας συστήσουμε σε διατροφολόγο"),
        tr(l, "Hi there,", "Γεια σας,"),
        body,
        tr(l, "Explore foods meanwhile", "Εξερευνήστε τα τρόφιμα"),
        "https://www.m3hungry.com/#{l}/foods",
        footer_note,
        l
      )

    text = """
    #{tr(l, "Hi there,", "Γεια σας,")}

    #{body}

    #{tr(l, "Remove your request anytime:", "Διαγράψτε το αίτημά σας οποτεδήποτε:")} #{remove_url}
    """

    deliver(
      recipient,
      tr(
        l,
        "You're on the M3Hungry nutritionist list",
        "Είστε στη λίστα διατροφολόγων του M3Hungry"
      ),
      text,
      html
    )
  end

  # The Google Play / App Store listing, tagged with the email it was sent in.
  defp android_app_url(placement, locale \\ "en"),
    do: Mehungry.AppLinks.android_url("email", placement, locale)

  defp ios_app_url(placement, locale \\ "en"),
    do: Mehungry.AppLinks.ios_url("email", placement, locale)

  # ── Nutritionist client onboarding invite ────────────────────────────────────

  @doc """
  Invite a not-yet-registered person to join Mehungry as a nutritionist's client.

  Sent when a nutritionist invites a client by an email that has no account yet:
  a login-less managed account has already been created and assigned to them, and
  `claim_url` is the `/claim/:token` link that lets the recipient set a password
  and take over that account (landing them already connected to the nutritionist).

  `professional_name` personalises the copy; `personal_message` is the optional
  note the nutritionist typed, shown as a quoted intro. `questionnaire?: true`
  in `opts` adds that their questionnaire will be waiting (D-6).
  """
  def deliver_client_onboarding_invite(
        recipient,
        professional_name,
        claim_url,
        personal_message \\ nil,
        locale \\ "en",
        opts \\ []
      )

  # Greek (worklist 7-F): the nutritionist's language, so a Greek client is not
  # invited in English.
  def deliver_client_onboarding_invite(
        recipient,
        professional_name,
        claim_url,
        personal_message,
        "el",
        opts
      ) do
    note = personal_message |> to_string() |> String.trim()

    questionnaire =
      if opts[:questionnaire?],
        do:
          "Μόλις ετοιμαστεί ο λογαριασμός σας, θα σας περιμένει το ερωτηματολόγιό του/της: " <>
            "πρώτα θα σας ζητηθεί η συγκατάθεσή σας και μετά μερικές ερωτήσεις.",
        else: ""

    intro_fragment =
      if note != "" do
        "<p style=\"margin:0 0 18px;color:#F4EEDD;font-size:15px;line-height:1.65;" <>
          "border-left:3px solid #E8622C;padding-left:14px;font-style:italic;\">" <>
          html_escape(note) <> "</p>"
      else
        ""
      end

    body =
      intro_fragment <>
        "Λάβατε πρόσκληση από <strong style=\"color:#F4EEDD;\">#{html_escape(professional_name)}</strong> " <>
        "να συνδεθείτε στο Mehungry. Δημιουργήστε τον λογαριασμό σας για να βλέπετε τα πλάνα " <>
        "διατροφής που ετοιμάζονται για εσάς και να καταγράφετε τη διατροφή σας." <>
        if(questionnaire != "", do: " " <> questionnaire, else: "")

    text = """
    Γεια σας,

    #{if note != "", do: note <> "\n\n", else: ""}Λάβατε πρόσκληση από #{professional_name} να συνδεθείτε στο Mehungry.#{if questionnaire != "", do: "\n\n" <> questionnaire, else: ""}

    Δημιουργήστε τον λογαριασμό σας εδώ:

    #{claim_url}
    """

    html =
      html_layout(
        "Πρόσκληση στο Mehungry",
        "Πρόσκληση από #{html_escape(professional_name)}",
        "Γεια σας,",
        body,
        "Δημιουργία λογαριασμού",
        claim_url,
        "Λάβατε αυτό το μήνυμα ως πελάτης του επαγγελματία: #{html_escape(professional_name)}.",
        "el"
      )

    deliver(recipient, "Πρόσκληση στο Mehungry από #{professional_name}", text, html)
  end

  def deliver_client_onboarding_invite(
        recipient,
        professional_name,
        claim_url,
        personal_message,
        _locale,
        opts
      ) do
    note = personal_message |> to_string() |> String.trim()

    questionnaire =
      if opts[:questionnaire?],
        do:
          "Once your account is ready, their questionnaire will be waiting for you: " <>
            "you will be asked for your consent first, then a few questions.",
        else: ""

    intro_fragment =
      if note != "" do
        "<p style=\"margin:0 0 18px;color:#F4EEDD;font-size:15px;line-height:1.65;" <>
          "border-left:3px solid #E8622C;padding-left:14px;font-style:italic;\">" <>
          html_escape(note) <> "</p>"
      else
        ""
      end

    body =
      intro_fragment <>
        "<strong style=\"color:#F4EEDD;\">#{html_escape(professional_name)}</strong> uses " <>
        "Mehungry to help their clients eat well and has invited you to join. Create your " <>
        "account to connect with them, follow the meal plans they build for you, and track " <>
        "your own nutrition." <>
        if(questionnaire != "", do: " " <> questionnaire, else: "")

    text = """
    Hi there,

    #{if note != "", do: note <> "\n\n", else: ""}#{professional_name} uses Mehungry to help their clients eat well and has invited you to join.#{if questionnaire != "", do: "\n\n" <> questionnaire, else: ""}

    Create your account here to connect with them:

    #{claim_url}
    """

    html =
      html_layout(
        "You're invited to Mehungry",
        "#{professional_name} would like to connect with you",
        "Hi there,",
        body,
        "Create my account",
        claim_url,
        "You're receiving this because #{html_escape(professional_name)} invited you to Mehungry as their client."
      )

    deliver(recipient, "#{professional_name} invited you to join Mehungry", text, html)
  end

  @doc """
  Invite someone to share a shopping list. `inviter_name` and `basket_title`
  personalise the copy; `url` is the single-use `/basket/invitations/:token`
  link (it asks the recipient to sign in or create an account first). `locale`
  ("en"/"el") selects the language. See `docs/features/shared_basket.md`.
  """
  def deliver_basket_invitation(recipient, inviter_name, basket_title, url, locale \\ "en")

  def deliver_basket_invitation(recipient, inviter_name, basket_title, url, "el") do
    text = """
    Γεια σας,

    Ο/Η #{inviter_name} σας προσκάλεσε να μοιραστείτε τη λίστα αγορών «#{basket_title}» στο Mehungry. Όσοι τη μοιράζονται βλέπουν τα ίδια προϊόντα και τα σημειώνουν ζωντανά.

    Ανοίξτε την πρόσκληση εδώ (ισχύει για μία χρήση, για 7 ημέρες):

    #{url}
    """

    html =
      html_layout(
        "Πρόσκληση σε λίστα αγορών",
        "#{html_escape(inviter_name)} θέλει να μοιραστεί μια λίστα μαζί σας",
        "Γεια σας,",
        "Ο/Η <strong style=\"color:#F4EEDD;\">#{html_escape(inviter_name)}</strong> σας προσκάλεσε " <>
          "να μοιραστείτε τη λίστα αγορών <strong style=\"color:#F4EEDD;\">" <>
          "#{html_escape(basket_title)}</strong>. Όσοι τη μοιράζονται βλέπουν τα ίδια προϊόντα " <>
          "και τα σημειώνουν ζωντανά.",
        "Άνοιγμα πρόσκλησης",
        url,
        "Ο σύνδεσμος ισχύει για μία χρήση και λήγει σε 7 ημέρες. Αν δεν περιμένατε αυτή την πρόσκληση, αγνοήστε το μήνυμα.",
        "el"
      )

    deliver(recipient, "#{inviter_name}: πρόσκληση σε λίστα αγορών", text, html)
  end

  def deliver_basket_invitation(recipient, inviter_name, basket_title, url, _locale) do
    text = """
    Hi there,

    #{inviter_name} invited you to share the shopping list "#{basket_title}" on Mehungry. Everyone on a shared list sees the same items and ticks them off live.

    Open the invitation here (it works once, for 7 days):

    #{url}
    """

    html =
      html_layout(
        "Shopping list invitation",
        "#{html_escape(inviter_name)} wants to share a list with you",
        "Hi there,",
        "<strong style=\"color:#F4EEDD;\">#{html_escape(inviter_name)}</strong> invited you to share " <>
          "the shopping list <strong style=\"color:#F4EEDD;\">#{html_escape(basket_title)}</strong>. " <>
          "Everyone on a shared list sees the same items and ticks them off live.",
        "Open invitation",
        url,
        "This link works once and expires in 7 days. If you weren't expecting this invitation, you can ignore this email."
      )

    deliver(recipient, "#{inviter_name} invited you to share a shopping list", text, html)
  end

  # ── Nutritionist ↔ client connection ─────────────────────────────────────────

  @doc """
  Tell a registered user that a nutritionist invited them to connect. `url`
  opens their "My nutritionist" page, where they accept or decline.
  `personal_message` is the optional note the nutritionist typed.
  `questionnaire?: true` in `opts` adds that their questionnaire came with the
  invitation (D-6).
  """
  def deliver_client_invitation(
        recipient,
        professional_name,
        url,
        personal_message,
        locale,
        opts \\ []
      ) do
    note = personal_message |> to_string() |> String.trim()
    name = html_escape(professional_name)

    questionnaire =
      if opts[:questionnaire?],
        do:
          tr(
            locale,
            "They have also sent you their questionnaire. After you accept, you can answer " <>
              "it — it takes a few minutes. You will be asked for your consent to share " <>
              "health data first, if you have not given it yet.",
            "Σας έστειλε επίσης το ερωτηματολόγιό του/της. Αφού αποδεχτείτε, μπορείτε να το " <>
              "απαντήσετε — παίρνει λίγα λεπτά. Πρώτα θα σας ζητηθεί η συγκατάθεσή σας για " <>
              "την κοινή χρήση δεδομένων υγείας, αν δεν την έχετε ήδη δώσει."
          ),
        else: ""

    note_fragment =
      if note != "" do
        "<p style=\"margin:0 0 18px;color:#F4EEDD;font-size:15px;line-height:1.65;" <>
          "border-left:3px solid #E8622C;padding-left:14px;font-style:italic;\">" <>
          html_escape(note) <> "</p>"
      else
        ""
      end

    text =
      tr(
        locale,
        """
        Hi,

        #{if note != "", do: note <> "\n\n", else: ""}#{professional_name} invited you to connect on Mehungry as their client.#{if questionnaire != "", do: "\n\n" <> questionnaire, else: ""}

        Accept or decline here: #{url}
        """,
        """
        Γεια σας,

        #{if note != "", do: note <> "\n\n", else: ""}Ο/Η #{professional_name} σας προσκάλεσε να συνδεθείτε στο Mehungry ως πελάτης.#{if questionnaire != "", do: "\n\n" <> questionnaire, else: ""}

        Αποδεχτείτε ή απορρίψτε εδώ: #{url}
        """
      )

    html =
      html_layout(
        tr(locale, "A nutritionist invited you", "Πρόσκληση από διατροφολόγο"),
        tr(
          locale,
          "#{name} would like to connect with you",
          "Ο/Η #{name} θέλει να συνδεθεί μαζί σας"
        ),
        tr(locale, "Hi,", "Γεια σας,"),
        note_fragment <>
          tr(
            locale,
            "<strong style=\"color:#F4EEDD;\">#{name}</strong> invited you to connect on " <>
              "Mehungry as their client. Once you accept, you can message them, book " <>
              "appointments and follow the meal plans they prepare for you.",
            "Ο/Η <strong style=\"color:#F4EEDD;\">#{name}</strong> σας προσκάλεσε να " <>
              "συνδεθείτε στο Mehungry ως πελάτης. Μόλις αποδεχτείτε, μπορείτε να " <>
              "ανταλλάσσετε μηνύματα, να κλείνετε ραντεβού και να ακολουθείτε τα πλάνα " <>
              "διατροφής που ετοιμάζει για εσάς."
          ) <> if(questionnaire != "", do: " " <> questionnaire, else: ""),
        tr(locale, "View invitation", "Προβολή πρόσκλησης"),
        url,
        tr(
          locale,
          "You're receiving this because #{name} invited your Mehungry account. " <>
            "If you don't know them, you can decline or ignore this email.",
          "Λαμβάνετε αυτό το μήνυμα επειδή ο/η #{name} προσκάλεσε τον λογαριασμό σας " <>
            "στο Mehungry. Αν δεν τον/την γνωρίζετε, απορρίψτε την πρόσκληση ή αγνοήστε το μήνυμα."
        ),
        locale
      )

    deliver(
      recipient,
      tr(
        locale,
        "#{professional_name} invited you to connect on Mehungry",
        "Ο/Η #{professional_name} σας προσκάλεσε στο Mehungry"
      ),
      text,
      html
    )
  end

  @doc """
  Ask a client to fill in their nutritionist's questionnaire (the "Send
  questionnaire" action on the client file). `kind` is `:answer` (they are the
  nutritionist's client: `url` is the questionnaire) or
  `:accept_invitation_first` (`url` is their hub, which shows the invitation).
  """
  def deliver_questionnaire_request(recipient, professional_name, kind, url, locale) do
    sentence = questionnaire_sentence(kind, professional_name, locale)

    text =
      tr(locale, "Hi,", "Γεια σας,") <> "\n\n" <> sentence <> "\n\n" <> url <> "\n"

    html =
      html_layout(
        tr(
          locale,
          "Your nutritionist's questionnaire",
          "Το ερωτηματολόγιο του διατροφολόγου σας"
        ),
        tr(
          locale,
          "#{html_escape(professional_name)} asks a few questions before you meet",
          "Ο/Η #{html_escape(professional_name)} κάνει μερικές ερωτήσεις πριν συναντηθείτε"
        ),
        tr(locale, "Hi,", "Γεια σας,"),
        questionnaire_sentence(kind, html_escape(professional_name), locale),
        tr(locale, "Open the questionnaire", "Άνοιγμα ερωτηματολογίου"),
        url,
        tr(
          locale,
          "Your answers go only to your nutritionist.",
          "Οι απαντήσεις σας πηγαίνουν μόνο στον διατροφολόγο σας."
        ),
        locale
      )

    deliver(
      recipient,
      tr(
        locale,
        "#{professional_name}'s questionnaire",
        "Το ερωτηματολόγιο του/της #{professional_name}"
      ),
      text,
      html
    )
  end

  @doc """
  The nutritionist's reminder to a client that a past session has no payment
  on record (outside review C-6). Says only who and when: no amount (the price
  on file is wrong for packages and discounts), no service, no payment link —
  payment is arranged between the two of them.
  """
  def deliver_payment_reminder(appointment, professional_name, cta_url, locale \\ "en") do
    when_str = format_dt(appointment.scheduled_at, appt_tz(appointment), locale)

    sentence = fn name ->
      tr(
        locale,
        "#{name} has no payment on record for your session on #{when_str}. If you have already paid, please ignore this message or let them know.",
        "Ο/Η #{name} δεν έχει καταχωρίσει πληρωμή για τη συνεδρία σας (#{when_str}). Αν έχετε ήδη πληρώσει, αγνοήστε αυτό το μήνυμα ή ενημερώστε τον/την."
      )
    end

    footer =
      tr(
        locale,
        "This reminder was sent by your nutritionist. Payment is arranged directly with them.",
        "Η υπενθύμιση στάλθηκε από τον διατροφολόγο σας. Η πληρωμή κανονίζεται απευθείας μαζί του."
      )

    text =
      tr(locale, "Hi,", "Γεια σας,") <>
        "\n\n" <> sentence.(professional_name) <> "\n\n" <> footer <> "\n\n" <> cta_url <> "\n"

    html =
      html_layout(
        tr(locale, "Payment reminder", "Υπενθύμιση πληρωμής"),
        tr(locale, "A reminder about your session", "Υπενθύμιση για τη συνεδρία σας"),
        tr(locale, "Hi,", "Γεια σας,"),
        sentence.(html_escape(professional_name)),
        tr(locale, "Open Mehungry", "Άνοιγμα Mehungry"),
        cta_url,
        footer,
        locale
      )

    deliver(
      appointment.client.email,
      tr(
        locale,
        "A note from #{professional_name} about your session",
        "Ένα μήνυμα από τον/την #{professional_name} για τη συνεδρία σας"
      ),
      text,
      html
    )
  end

  @doc """
  The nutritionist's visit-note reminder (outside review D-7): the sessions that
  ended a while ago with no visit note yet, one email per run.
  `sessions` is `[%{name: client name, at: utc NaiveDateTime, url: log-visit link}]`;
  `tz` is the nutritionist's timezone; `cta_url` opens the workspace.
  """
  def deliver_visit_note_reminder(email, sessions, tz, cta_url, locale \\ "en") do
    line = fn s -> "#{s.name} · #{short_dt(s.at, tz)}" end
    link_label = tr(locale, "Log visit", "Καταχώριση επίσκεψης")

    intro =
      tr(
        locale,
        "These sessions have no visit notes yet:",
        "Αυτές οι συνεδρίες δεν έχουν ακόμη σημειώσεις επίσκεψης:"
      )

    footer =
      tr(
        locale,
        "You turned on this reminder in your practice settings.",
        "Ενεργοποιήσατε αυτή την υπενθύμιση στις ρυθμίσεις του γραφείου σας."
      )

    text =
      tr(locale, "Hi,", "Γεια σας,") <>
        "\n\n" <>
        intro <>
        "\n\n" <>
        Enum.map_join(sessions, "\n", fn s -> "- " <> line.(s) <> "\n  " <> s.url end) <>
        "\n\n" <> footer <> "\n"

    body =
      html_escape(intro) <>
        "<br>" <>
        Enum.map_join(sessions, "", fn s ->
          "<br>&#x2022; <strong style=\"color:#F4EEDD;\">#{html_escape(line.(s))}</strong> " <>
            "&mdash; <a href=\"#{s.url}\" style=\"color:#E8622C;\">#{link_label}</a>"
        end)

    html =
      html_layout(
        tr(locale, "Visit notes to write", "Σημειώσεις επισκέψεων προς συμπλήρωση"),
        tr(locale, "After your recent sessions", "Μετά τις πρόσφατες συνεδρίες σας"),
        tr(locale, "Hi,", "Γεια σας,"),
        body,
        tr(locale, "Open your workspace", "Άνοιγμα χώρου εργασίας"),
        cta_url,
        footer,
        locale
      )

    deliver(
      email,
      tr(locale, "Visit notes to write", "Σημειώσεις επισκέψεων προς συμπλήρωση"),
      text,
      html
    )
  end

  @doc """
  The nudge to a client who has logged nothing on their calendar for `days`
  days, sent because their nutritionist turned it on (outside review D-7).
  Nothing clinical: who, how long, and a link to the calendar.
  """
  def deliver_logging_nudge(email, professional_name, days, cta_url, locale \\ "en") do
    sentence = fn name ->
      tr(
        locale,
        "You have not added anything to your Mehungry calendar for #{days} days. Noting what you eat, even briefly, helps #{name} follow how you are doing and prepare your next session.",
        "Δεν έχετε προσθέσει τίποτα στο ημερολόγιό σας στο Mehungry εδώ και #{days} ημέρες. Αν σημειώνετε τι τρώτε, έστω και σύντομα, ο/η #{name} μπορεί να βλέπει πώς πάτε και να προετοιμάσει την επόμενη συνεδρία σας."
      )
    end

    footer = fn name ->
      tr(
        locale,
        "You get this because #{name} turned on logging reminders for their clients. If you would rather not get these, tell #{name}.",
        "Λαμβάνετε αυτό το μήνυμα επειδή ο/η #{name} ενεργοποίησε τις υπενθυμίσεις καταγραφής για τους πελάτες του/της. Αν δεν θέλετε να τα λαμβάνετε, ενημερώστε τον/την #{name}."
      )
    end

    text =
      tr(locale, "Hi,", "Γεια σας,") <>
        "\n\n" <>
        sentence.(professional_name) <>
        "\n\n" <> cta_url <> "\n\n" <> footer.(professional_name) <> "\n"

    html =
      html_layout(
        tr(locale, "A quick check-in", "Ένα σύντομο μήνυμα"),
        tr(locale, "From your nutritionist", "Από τον διατροφολόγο σας"),
        tr(locale, "Hi,", "Γεια σας,"),
        sentence.(html_escape(professional_name)),
        tr(locale, "Open my calendar", "Άνοιγμα ημερολογίου"),
        cta_url,
        footer.(html_escape(professional_name)),
        locale
      )

    deliver(
      email,
      tr(
        locale,
        "A quick check-in from #{professional_name}",
        "Ένα σύντομο μήνυμα από τον/την #{professional_name}"
      ),
      text,
      html
    )
  end

  @doc """
  The nutritionist's monthly list of clients with no visit in 30+ days
  (outside review D-7). `clients` is `[%{name: name, last_visit: date | nil}]`.
  """
  def deliver_quiet_clients_digest(email, clients, cta_url, locale \\ "en") do
    line = fn c ->
      case c.last_visit do
        nil -> "#{c.name} · " <> tr(locale, "no visit yet", "καμία επίσκεψη ακόμη")
        date -> "#{c.name} · " <> tr(locale, "last visit ", "τελευταία επίσκεψη ") <> d_m_y(date)
      end
    end

    intro =
      tr(
        locale,
        "These clients have had no visit in 30 days or more. You may want to get in touch:",
        "Αυτοί οι πελάτες δεν έχουν επίσκεψη εδώ και 30 ημέρες ή περισσότερο. Ίσως θέλετε να επικοινωνήσετε μαζί τους:"
      )

    footer =
      tr(
        locale,
        "You turned on this monthly summary in your practice settings.",
        "Ενεργοποιήσατε αυτή τη μηνιαία σύνοψη στις ρυθμίσεις του γραφείου σας."
      )

    text =
      tr(locale, "Hi,", "Γεια σας,") <>
        "\n\n" <>
        intro <>
        "\n\n" <>
        Enum.map_join(clients, "\n", &("- " <> line.(&1))) <>
        "\n\n" <> cta_url <> "\n\n" <> footer <> "\n"

    body =
      html_escape(intro) <>
        "<br>" <>
        Enum.map_join(clients, "", &("<br>&#x2022; " <> html_escape(line.(&1))))

    html =
      html_layout(
        tr(locale, "Clients you have not seen lately", "Πελάτες που δεν έχετε δει πρόσφατα"),
        tr(locale, "Your monthly summary", "Η μηνιαία σύνοψή σας"),
        tr(locale, "Hi,", "Γεια σας,"),
        body,
        tr(locale, "Open your workspace", "Άνοιγμα χώρου εργασίας"),
        cta_url,
        footer,
        locale
      )

    deliver(
      email,
      tr(
        locale,
        "Clients with no visit in 30+ days",
        "Πελάτες χωρίς επίσκεψη εδώ και 30+ ημέρες"
      ),
      text,
      html
    )
  end

  # "d/m HH:MM" in `tz`.
  defp short_dt(%NaiveDateTime{} = utc, tz),
    do: utc |> Mehungry.Time.to_local(tz) |> Calendar.strftime("%-d/%-m %H:%M")

  defp d_m_y(%Date{} = d), do: Calendar.strftime(d, "%-d/%-m/%Y")

  @doc """
  Ask a client for their health-data consent (GDPR Art. 9) on behalf of their
  nutritionist (5-B). `url` opens the client's nutritionist page, where the
  consent card is.
  """
  def deliver_consent_request(recipient, professional_name, url, locale) do
    sentence = fn name ->
      tr(
        locale,
        "#{name} asks you to share your food preferences, allergies and the health details you give them on Mehungry. Nothing is shared until you agree, and you can withdraw your consent at any time.",
        "Ο/Η #{name} σας ζητά να μοιραστείτε τις διατροφικές σας προτιμήσεις, τις αλλεργίες και τα στοιχεία υγείας που του/της δίνετε στο Mehungry. Τίποτα δεν κοινοποιείται πριν συμφωνήσετε και μπορείτε να ανακαλέσετε τη συγκατάθεσή σας οποιαδήποτε στιγμή."
      )
    end

    text =
      tr(locale, "Hi,", "Γεια σας,") <>
        "\n\n" <> sentence.(professional_name) <> "\n\n" <> url <> "\n"

    html =
      html_layout(
        tr(locale, "Your consent for health data", "Η συγκατάθεσή σας για δεδομένα υγείας"),
        tr(
          locale,
          "#{html_escape(professional_name)} asks for your consent",
          "Ο/Η #{html_escape(professional_name)} ζητά τη συγκατάθεσή σας"
        ),
        tr(locale, "Hi,", "Γεια σας,"),
        sentence.(html_escape(professional_name)),
        tr(locale, "Review and decide", "Δείτε και αποφασίστε"),
        url,
        tr(
          locale,
          "Only you and your nutritionist can see this information.",
          "Αυτές τις πληροφορίες τις βλέπετε μόνο εσείς και ο διατροφολόγος σας."
        ),
        locale
      )

    deliver(
      recipient,
      tr(
        locale,
        "#{professional_name} asks for your consent",
        "Ο/Η #{professional_name} ζητά τη συγκατάθεσή σας"
      ),
      text,
      html
    )
  end

  @doc """
  Tell someone they have an unread message from the other side of a
  nutritionist–client thread. The message text is deliberately **not** included
  (it may hold health details); `url` opens the thread.
  """
  def deliver_new_message(recipient, sender_name, url, locale) do
    name = html_escape(sender_name)

    text =
      tr(
        locale,
        """
        Hi,

        #{sender_name} sent you a message on Mehungry.

        Read and reply here: #{url}
        """,
        """
        Γεια σας,

        Ο/Η #{sender_name} σας έστειλε μήνυμα στο Mehungry.

        Διαβάστε το και απαντήστε εδώ: #{url}
        """
      )

    html =
      html_layout(
        tr(locale, "New message", "Νέο μήνυμα"),
        tr(locale, "#{name} sent you a message", "Ο/Η #{name} σας έστειλε μήνυμα"),
        tr(locale, "Hi,", "Γεια σας,"),
        tr(
          locale,
          "You have an unread message from <strong style=\"color:#F4EEDD;\">#{name}</strong>. " <>
            "For your privacy the message itself is not shown in this email.",
          "Έχετε ένα αδιάβαστο μήνυμα από τον/την <strong style=\"color:#F4EEDD;\">#{name}</strong>. " <>
            "Για την προστασία των δεδομένων σας, το ίδιο το μήνυμα δεν εμφανίζεται σε αυτό το email."
        ),
        tr(locale, "Read message", "Ανάγνωση μηνύματος"),
        url,
        tr(
          locale,
          "We email you once per conversation until you read it — not for every message.",
          "Σας στέλνουμε ένα email ανά συνομιλία μέχρι να τη διαβάσετε — όχι για κάθε μήνυμα."
        ),
        locale
      )

    deliver(
      recipient,
      tr(
        locale,
        "New message from #{sender_name} on Mehungry",
        "Νέο μήνυμα από τον/την #{sender_name} στο Mehungry"
      ),
      text,
      html
    )
  end

  @doc """
  Tell an account holder that two-step login was turned on or off (D-9), in
  their profile language. Callers ignore the result: a mail failure must not
  undo the change.
  """
  def deliver_two_factor_changed(user, change) when change in [:enabled, :disabled] do
    locale = Mehungry.Accounts.Profiles.get_user_language(user.id)
    url = Mehungry.AppLinks.site_url("/users/settings#two-factor")

    {subject, title, body} =
      case change do
        :enabled ->
          {tr(
             locale,
             "Two-step login is on for your M3Hungry account",
             "Η σύνδεση δύο βημάτων ενεργοποιήθηκε στον λογαριασμό σας στο M3Hungry"
           ), tr(locale, "Two-step login is on", "Η σύνδεση δύο βημάτων είναι ενεργή"),
           tr(
             locale,
             "Two-step login was just turned on for your account. From now on, signing in also asks for a code from your authenticator app.",
             "Μόλις ενεργοποιήθηκε η σύνδεση δύο βημάτων στον λογαριασμό σας. Από εδώ και πέρα, η σύνδεση θα ζητά και έναν κωδικό από την εφαρμογή επαλήθευσης."
           )}

        :disabled ->
          {tr(
             locale,
             "Two-step login is off for your M3Hungry account",
             "Η σύνδεση δύο βημάτων απενεργοποιήθηκε στον λογαριασμό σας στο M3Hungry"
           ), tr(locale, "Two-step login is off", "Η σύνδεση δύο βημάτων είναι ανενεργή"),
           tr(
             locale,
             "Two-step login was just turned off for your account. Signing in no longer asks for a code.",
             "Μόλις απενεργοποιήθηκε η σύνδεση δύο βημάτων στον λογαριασμό σας. Η σύνδεση δεν θα ζητά πλέον κωδικό."
           )}
      end

    warning =
      tr(
        locale,
        "If this wasn't you, secure your account now: change your password (or your Google/Facebook password) and contact us.",
        "Αν δεν το κάνατε εσείς, προστατέψτε τώρα τον λογαριασμό σας: αλλάξτε τον κωδικό σας (ή τον κωδικό σας στο Google/Facebook) και επικοινωνήστε μαζί μας."
      )

    text =
      tr(locale, "Hi,", "Γεια σας,") <>
        "\n\n" <> body <> "\n\n" <> warning <> "\n\n" <> url <> "\n"

    html =
      html_layout(
        title,
        tr(locale, "Account security", "Ασφάλεια λογαριασμού"),
        tr(locale, "Hi,", "Γεια σας,"),
        body <> "<br><br>" <> warning,
        tr(locale, "Open account settings", "Ρυθμίσεις λογαριασμού"),
        url,
        tr(
          locale,
          "We send this email whenever two-step login changes on your account.",
          "Στέλνουμε αυτό το email κάθε φορά που αλλάζει η σύνδεση δύο βημάτων στον λογαριασμό σας."
        ),
        locale
      )

    deliver(user.email, subject, text, html)
  end

  # ── Appointment notifications ────────────────────────────────────────────────

  @doc """
  Tells the nutritionist a returning client booked and the appointment was
  confirmed automatically (instant booking, worklist Phase 4).
  """
  def deliver_appointment_booked(appointment, client_name, cta_url, locale \\ "en") do
    prof = appointment.professional
    when_str = format_dt(appointment.scheduled_at, appt_tz(appointment), locale)

    text =
      tr(
        locale,
        """
        Hi,

        #{client_name} booked an appointment with you on Mehungry. As a returning
        client, the booking was confirmed straight away.

        When: #{when_str}
        Notes: #{appointment.notes || "—"}

        See your appointments: #{cta_url}
        """,
        """
        Γεια σας,

        Ο/Η #{client_name} έκλεισε ραντεβού μαζί σας στο Mehungry. Ως υπάρχων
        πελάτης, η κράτηση επιβεβαιώθηκε αμέσως.

        Πότε: #{when_str}
        Σημειώσεις: #{appointment.notes || "—"}

        Δείτε τα ραντεβού σας: #{cta_url}
        """
      )

    html =
      html_layout(
        tr(locale, "New booking", "Νέα κράτηση"),
        tr(locale, "A returning client booked", "Ένας υπάρχων πελάτης έκλεισε ραντεβού"),
        tr(locale, "Hi #{prof.email},", "Γεια σας #{prof.email},"),
        tr(
          locale,
          "#{client_name} booked <strong>#{when_str}</strong>." <>
            notes_fragment(appointment, locale) <>
            " As a returning client, the booking was confirmed straight away and they have their invite.",
          "Ο/Η #{client_name} έκλεισε ραντεβού για <strong>#{when_str}</strong>." <>
            notes_fragment(appointment, locale) <>
            " Ως υπάρχων πελάτης, η κράτηση επιβεβαιώθηκε αμέσως και έχει λάβει την πρόσκληση."
        ),
        tr(locale, "See appointments", "Προβολή ραντεβού"),
        cta_url,
        tr(
          locale,
          "You're receiving this because you offer consultations on Mehungry and allow returning clients to book instantly.",
          "Λαμβάνετε αυτό το μήνυμα επειδή προσφέρετε συνεδρίες στο Mehungry και επιτρέπετε στους υπάρχοντες πελάτες να κλείνουν ραντεβού αμέσως."
        ),
        locale
      )

    deliver(
      prof.email,
      tr(locale, "New booking on Mehungry", "Νέα κράτηση στο Mehungry"),
      text,
      html
    )
  end

  @doc """
  Notify the nutritionist that a client requested an appointment.
  `appointment` must have `:professional` and `:client` preloaded.
  `cta_url` links to their appointments dashboard.
  """
  def deliver_appointment_requested(appointment, client_name, cta_url, locale \\ "en") do
    prof = appointment.professional
    when_str = format_dt(appointment.scheduled_at, appt_tz(appointment), locale)

    text =
      tr(
        locale,
        """
        Hi,

        #{client_name} requested an appointment with you on Mehungry.

        When: #{when_str}
        Notes: #{appointment.notes || "—"}

        Review and accept it here: #{cta_url}
        """,
        """
        Γεια σας,

        Ο/Η #{client_name} ζήτησε ραντεβού μαζί σας στο Mehungry.

        Πότε: #{when_str}
        Σημειώσεις: #{appointment.notes || "—"}

        Δείτε και αποδεχτείτε το εδώ: #{cta_url}
        """
      )

    html =
      html_layout(
        tr(locale, "New appointment request", "Νέο αίτημα ραντεβού"),
        tr(locale, "A client would like to meet", "Ένας πελάτης θέλει να κλείσει ραντεβού"),
        tr(locale, "Hi #{prof.email},", "Γεια σας #{prof.email},"),
        tr(
          locale,
          "#{client_name} requested an appointment for <strong>#{when_str}</strong>." <>
            notes_fragment(appointment, locale) <>
            " Open your appointments to accept or decline — the client is notified only once you accept.",
          "Ο/Η #{client_name} ζήτησε ραντεβού για <strong>#{when_str}</strong>." <>
            notes_fragment(appointment, locale) <>
            " Ανοίξτε τα ραντεβού σας για να το αποδεχτείτε ή να το απορρίψετε — ο πελάτης ειδοποιείται μόνο αφού το αποδεχτείτε."
        ),
        tr(locale, "Review request", "Προβολή αιτήματος"),
        cta_url,
        tr(
          locale,
          "You're receiving this because you offer consultations on Mehungry.",
          "Λαμβάνετε αυτό το μήνυμα επειδή προσφέρετε συνεδρίες στο Mehungry."
        ),
        locale
      )

    deliver(
      prof.email,
      tr(locale, "New appointment request on Mehungry", "Νέο αίτημα ραντεβού στο Mehungry"),
      text,
      html
    )
  end

  @doc """
  Notify the client that the nutritionist accepted — attaches a calendar
  invite (.ics). `appointment` must have `:professional` and `:client` preloaded.
  """
  def deliver_appointment_accepted(
        appointment,
        professional_name,
        cta_url,
        locale \\ "en",
        opts \\ []
      ) do
    client = appointment.client
    questionnaire = Keyword.get(opts, :questionnaire)
    # The booking's cancellation rule (D-12), passed only for a session paid
    # online; nil → the email says nothing about refunds.
    cancellation = cancellation_sentence(Keyword.get(opts, :cancellation_rule), locale)
    when_str = format_dt(appointment.scheduled_at, appt_tz(appointment), locale)
    meeting = appointment.meeting_url

    ics =
      Mehungry.Professionals.ICS.build(appointment,
        attendee_email: client.email,
        location: Mehungry.Professionals.office_address(appointment.professional_id),
        summary:
          tr(locale, "Consultation with #{professional_name}", "Συνεδρία με #{professional_name}")
      )

    {cta_label, cta_target} =
      if meeting && meeting != "",
        do: {tr(locale, "Join the video call", "Συμμετοχή στην κλήση βίντεο"), meeting},
        else: {tr(locale, "Open Mehungry", "Άνοιγμα Mehungry"), cta_url}

    text =
      tr(
        locale,
        """
        Hi #{client.email},

        #{professional_name} accepted your appointment request.

        When: #{when_str}
        #{if meeting && meeting != "", do: "Video call: #{meeting}", else: ""}

        A calendar invite is attached to this email.
        #{questionnaire_text(questionnaire, professional_name, locale)}#{cancellation_text(cancellation)}
        Follow your plan and messages on your phone — get the app:
        Android: #{android_app_url("appointment_accepted_email", locale)}
        iPhone: #{ios_app_url("appointment_accepted_email", locale)}
        """,
        """
        Γεια σας #{client.email},

        Ο/Η #{professional_name} αποδέχτηκε το αίτημά σας για ραντεβού.

        Πότε: #{when_str}
        #{if meeting && meeting != "", do: "Κλήση βίντεο: #{meeting}", else: ""}

        Μια πρόσκληση ημερολογίου επισυνάπτεται σε αυτό το email.
        #{questionnaire_text(questionnaire, professional_name, locale)}#{cancellation_text(cancellation)}
        Ακολουθήστε το πλάνο και τα μηνύματά σας από το κινητό — κατεβάστε την εφαρμογή:
        Android: #{android_app_url("appointment_accepted_email", locale)}
        iPhone: #{ios_app_url("appointment_accepted_email", locale)}
        """
      )

    link = fn url, label ->
      "<a href=\"#{url}\" style=\"color:#E8622C;text-decoration:underline;\">#{label}</a>"
    end

    app_link =
      link.(
        android_app_url("appointment_accepted_email", locale),
        tr(locale, "Get the Android app", "Κατεβάστε την εφαρμογή για Android")
      ) <>
        tr(locale, " or ", " ή ") <>
        link.(
          ios_app_url("appointment_accepted_email", locale),
          tr(locale, "the iPhone app", "την εφαρμογή για iPhone")
        )

    html =
      html_layout(
        tr(locale, "Your appointment is confirmed", "Το ραντεβού σας επιβεβαιώθηκε"),
        tr(
          locale,
          "#{professional_name} accepted your request",
          "Ο/Η #{professional_name} αποδέχτηκε το αίτημά σας"
        ),
        tr(locale, "Hi #{client.email},", "Γεια σας #{client.email},"),
        tr(
          locale,
          "Your appointment with <strong>#{professional_name}</strong> is confirmed for " <>
            "<strong>#{when_str}</strong>." <>
            if(meeting && meeting != "",
              do: " A video call link is included below and in the attached calendar invite.",
              else: " A calendar invite is attached to this email."
            ),
          "Το ραντεβού σας με τον/την <strong>#{professional_name}</strong> επιβεβαιώθηκε για " <>
            "<strong>#{when_str}</strong>." <>
            if(meeting && meeting != "",
              do:
                " Ο σύνδεσμος της κλήσης βίντεο περιλαμβάνεται παρακάτω και στην επισυναπτόμενη πρόσκληση ημερολογίου.",
              else: " Μια πρόσκληση ημερολογίου επισυνάπτεται σε αυτό το email."
            )
        ) <>
          questionnaire_html(questionnaire, professional_name, locale) <>
          cancellation_html(cancellation),
        cta_label,
        cta_target,
        tr(
          locale,
          "Add the attached invite to your calendar so you don't miss it. " <>
            "Follow your plan and messages on your phone: " <> app_link <> ".",
          "Προσθέστε την επισυναπτόμενη πρόσκληση στο ημερολόγιό σας για να μην το ξεχάσετε. " <>
            "Ακολουθήστε το πλάνο και τα μηνύματά σας από το κινητό: " <> app_link <> "."
        ),
        locale
      )

    deliver_with_ics(
      client.email,
      tr(
        locale,
        "Your Mehungry appointment is confirmed",
        "Το ραντεβού σας στο Mehungry επιβεβαιώθηκε"
      ),
      text,
      html,
      ics
    )
  end

  # What cancelling a session paid online gives back, by the rule the booking
  # carries (`Mehungry.Professionals.CancellationPolicy.for_appointment/1`).
  defp cancellation_sentence(%{full_hours: full, half_hours: half}, locale) do
    tr(
      locale,
      "Cancelling: if you cancel #{full} hours or more before the session you get everything back except the booking fee; between #{half} and #{full} hours before, half; under #{half} hours or for a no-show, nothing.",
      "Ακύρωση: αν ακυρώσετε #{full} ώρες ή περισσότερο πριν από τη συνεδρία, σας επιστρέφονται όλα εκτός από την προμήθεια κράτησης· μεταξύ #{half} και #{full} ωρών πριν, το μισό ποσό· λιγότερο από #{half} ώρες πριν ή αν δεν προσέλθετε, τίποτα."
    )
  end

  defp cancellation_sentence(_rule, _locale), do: nil

  defp cancellation_text(nil), do: ""
  defp cancellation_text(sentence), do: "\n" <> sentence <> "\n"

  defp cancellation_html(nil), do: ""
  defp cancellation_html(sentence), do: "<br><br>" <> sentence

  # The questionnaire ask in the booking-accepted email (`opts[:questionnaire]`
  # = `{:answer | :accept_invitation_first, url}`, see
  # `Professionals.questionnaire_request/2`), or nothing.
  defp questionnaire_text(nil, _name, _locale), do: ""

  defp questionnaire_text({kind, url}, name, locale),
    do: "\n" <> questionnaire_sentence(kind, name, locale) <> "\n" <> url <> "\n"

  defp questionnaire_html(nil, _name, _locale), do: ""

  defp questionnaire_html({kind, url}, name, locale) do
    "<br><br>" <>
      questionnaire_sentence(kind, html_escape(name), locale) <>
      " <a href=\"#{url}\" style=\"color:#E8622C;text-decoration:underline;\">" <>
      tr(locale, "Open the questionnaire", "Άνοιγμα ερωτηματολογίου") <> "</a>"
  end

  defp questionnaire_sentence(:answer, name, locale),
    do:
      tr(
        locale,
        "Before your session, please answer #{name}'s questionnaire — it takes a few minutes and lets them prepare.",
        "Πριν από τη συνεδρία, απαντήστε στο ερωτηματολόγιο του/της #{name} — παίρνει λίγα λεπτά και τον/την βοηθά να προετοιμαστεί."
      )

  defp questionnaire_sentence(:accept_invitation_first, name, locale),
    do:
      tr(
        locale,
        "#{name} has invited you to be their client. Accept the invitation, then answer their questionnaire before your session.",
        "Ο/Η #{name} σας προσκάλεσε να γίνετε πελάτης του/της. Αποδεχτείτε την πρόσκληση και απαντήστε στο ερωτηματολόγιο πριν από τη συνεδρία."
      )

  @doc """
  Notify the client that the nutritionist moved an accepted appointment —
  attaches a fresh calendar invite (.ics) for the new time. `appointment` must
  have `:professional` and `:client` preloaded.
  """
  def deliver_appointment_rescheduled(appointment, professional_name, cta_url, locale \\ "en") do
    client = appointment.client
    when_str = format_dt(appointment.scheduled_at, appt_tz(appointment), locale)
    meeting = appointment.meeting_url
    meeting? = is_binary(meeting) and meeting != ""

    ics =
      Mehungry.Professionals.ICS.build(appointment,
        attendee_email: client.email,
        location: Mehungry.Professionals.office_address(appointment.professional_id),
        summary:
          tr(locale, "Consultation with #{professional_name}", "Συνεδρία με #{professional_name}")
      )

    {cta_label, cta_target} =
      if meeting?,
        do: {tr(locale, "Join the video call", "Συμμετοχή στην κλήση βίντεο"), meeting},
        else: {tr(locale, "Open Mehungry", "Άνοιγμα Mehungry"), cta_url}

    text =
      tr(
        locale,
        """
        Hi #{client.email},

        #{professional_name} moved your appointment.

        New time: #{when_str}
        #{if meeting?, do: "Video call: #{meeting}", else: ""}

        An updated calendar invite is attached. If the new time doesn't suit you,
        you can cancel it here: #{cta_url}
        """,
        """
        Γεια σας #{client.email},

        Ο/Η #{professional_name} άλλαξε την ώρα του ραντεβού σας.

        Νέα ώρα: #{when_str}
        #{if meeting?, do: "Κλήση βίντεο: #{meeting}", else: ""}

        Επισυνάπτεται ενημερωμένη πρόσκληση ημερολογίου. Αν η νέα ώρα δεν σας
        βολεύει, μπορείτε να το ακυρώσετε εδώ: #{cta_url}
        """
      )

    html =
      html_layout(
        tr(locale, "Your appointment was moved", "Το ραντεβού σας άλλαξε ώρα"),
        tr(
          locale,
          "#{professional_name} changed the time",
          "Ο/Η #{professional_name} άλλαξε την ώρα"
        ),
        tr(locale, "Hi #{client.email},", "Γεια σας #{client.email},"),
        tr(
          locale,
          "Your appointment with <strong>#{professional_name}</strong> is now on " <>
            "<strong>#{when_str}</strong>. An updated calendar invite is attached. " <>
            "If the new time doesn't suit you, you can cancel it from your Mehungry account.",
          "Το ραντεβού σας με τον/την <strong>#{professional_name}</strong> είναι πλέον " <>
            "<strong>#{when_str}</strong>. Επισυνάπτεται ενημερωμένη πρόσκληση ημερολογίου. " <>
            "Αν η νέα ώρα δεν σας βολεύει, μπορείτε να το ακυρώσετε από τον λογαριασμό σας στο Mehungry."
        ),
        cta_label,
        cta_target,
        tr(
          locale,
          "Replace the earlier invite in your calendar with the attached one.",
          "Αντικαταστήστε την προηγούμενη πρόσκληση στο ημερολόγιό σας με την επισυναπτόμενη."
        ),
        locale
      )

    deliver_with_ics(
      client.email,
      tr(
        locale,
        "Your Mehungry appointment was moved",
        "Το ραντεβού σας στο Mehungry άλλαξε ώρα"
      ),
      text,
      html,
      ics
    )
  end

  @doc """
  Remind one side of a confirmed appointment that it is within the next day.
  `recipient` is `:client` or `:professional`; `other_name` names the person
  they are meeting; `cta_url` opens their own view of it. `appointment` must
  have `:professional` and `:client` preloaded. Carries the video link when
  there is one.
  """
  def deliver_appointment_reminder(appointment, recipient, other_name, cta_url, locale \\ "en")
      when recipient in [:client, :professional] do
    to =
      if recipient == :client, do: appointment.client.email, else: appointment.professional.email

    when_str = format_dt(appointment.scheduled_at, appt_tz(appointment), locale)
    meeting = appointment.meeting_url
    meeting? = is_binary(meeting) and meeting != ""
    other = html_escape(other_name)

    {cta_label, cta_target} =
      if meeting?,
        do: {tr(locale, "Join the video call", "Συμμετοχή στην κλήση βίντεο"), meeting},
        else: {tr(locale, "Open Mehungry", "Άνοιγμα Mehungry"), cta_url}

    text =
      tr(
        locale,
        """
        Hi,

        A reminder: you have an appointment with #{other_name}.

        When: #{when_str}
        #{if meeting?, do: "Video call: #{meeting}", else: ""}

        Details: #{cta_url}
        """,
        """
        Γεια σας,

        Υπενθύμιση: έχετε ραντεβού με τον/την #{other_name}.

        Πότε: #{when_str}
        #{if meeting?, do: "Κλήση βίντεο: #{meeting}", else: ""}

        Λεπτομέρειες: #{cta_url}
        """
      )

    html =
      html_layout(
        tr(locale, "Appointment reminder", "Υπενθύμιση ραντεβού"),
        tr(locale, "Your appointment is coming up", "Το ραντεβού σας πλησιάζει"),
        tr(locale, "Hi,", "Γεια σας,"),
        tr(
          locale,
          "You have an appointment with <strong>#{other}</strong> on <strong>#{when_str}</strong>." <>
            if(meeting?, do: " The video call link is below.", else: ""),
          "Έχετε ραντεβού με τον/την <strong>#{other}</strong> στις <strong>#{when_str}</strong>." <>
            if(meeting?, do: " Ο σύνδεσμος της κλήσης βίντεο βρίσκεται παρακάτω.", else: "")
        ),
        cta_label,
        cta_target,
        tr(
          locale,
          "We send one reminder about a day before each confirmed appointment.",
          "Στέλνουμε μία υπενθύμιση περίπου μία ημέρα πριν από κάθε επιβεβαιωμένο ραντεβού."
        ),
        locale
      )

    deliver(
      to,
      tr(
        locale,
        "Reminder: appointment with #{other_name}",
        "Υπενθύμιση: ραντεβού με τον/την #{other_name}"
      ),
      text,
      html
    )
  end

  @doc "Notify the client that the nutritionist declined the request."
  def deliver_appointment_declined(appointment, professional_name, cta_url, locale \\ "en") do
    client = appointment.client
    when_str = format_dt(appointment.scheduled_at, appt_tz(appointment), locale)

    text =
      tr(
        locale,
        """
        Hi #{client.email},

        Unfortunately #{professional_name} can't take your appointment on #{when_str}.
        You can pick another time here: #{cta_url}
        """,
        """
        Γεια σας #{client.email},

        Δυστυχώς ο/η #{professional_name} δεν μπορεί να αναλάβει το ραντεβού σας στις #{when_str}.
        Μπορείτε να επιλέξετε άλλη ώρα εδώ: #{cta_url}
        """
      )

    html =
      html_layout(
        tr(locale, "Appointment not available", "Το ραντεβού δεν είναι διαθέσιμο"),
        tr(locale, "Let's find another time", "Ας βρούμε άλλη ώρα"),
        tr(locale, "Hi #{client.email},", "Γεια σας #{client.email},"),
        tr(
          locale,
          "Unfortunately <strong>#{professional_name}</strong> isn't able to meet on " <>
            "<strong>#{when_str}</strong>. You can browse their availability and request another slot.",
          "Δυστυχώς ο/η <strong>#{professional_name}</strong> δεν μπορεί να συναντηθεί στις " <>
            "<strong>#{when_str}</strong>. Μπορείτε να δείτε τη διαθεσιμότητά του/της και να ζητήσετε άλλη ώρα."
        ),
        tr(locale, "Pick another time", "Επιλέξτε άλλη ώρα"),
        cta_url,
        tr(
          locale,
          "No charge was made for this request.",
          "Δεν έγινε καμία χρέωση για αυτό το αίτημα."
        ),
        locale
      )

    deliver(
      client.email,
      tr(
        locale,
        "Update on your Mehungry appointment",
        "Ενημέρωση για το ραντεβού σας στο Mehungry"
      ),
      text,
      html
    )
  end

  @doc """
  Tell the client their booking request lapsed: the nutritionist didn't answer
  within the response window (`Professionals.expire_unanswered_requests/1`).
  Worded as unanswered, not declined. `appointment` needs `:professional` and
  `:client` preloaded.
  """
  def deliver_appointment_request_expired(appointment, professional_name, cta_url, locale \\ "en") do
    client = appointment.client
    when_str = format_dt(appointment.scheduled_at, appt_tz(appointment), locale)

    text =
      tr(
        locale,
        """
        Hi,

        #{professional_name} didn't answer your request for #{when_str} in time, so it has lapsed.
        You can request another time here: #{cta_url}
        """,
        """
        Γεια σας,

        Ο/Η #{professional_name} δεν απάντησε εγκαίρως στο αίτημά σας για #{when_str}, οπότε έληξε.
        Μπορείτε να ζητήσετε άλλη ώρα εδώ: #{cta_url}
        """
      )

    html =
      html_layout(
        tr(locale, "Your request lapsed", "Το αίτημά σας έληξε"),
        tr(locale, "Let's find another time", "Ας βρούμε άλλη ώρα"),
        tr(locale, "Hi,", "Γεια σας,"),
        tr(
          locale,
          "<strong>#{html_escape(professional_name)}</strong> didn't answer your request for " <>
            "<strong>#{when_str}</strong> in time, so it has lapsed. You can request another time.",
          "Ο/Η <strong>#{html_escape(professional_name)}</strong> δεν απάντησε εγκαίρως στο αίτημά σας για " <>
            "<strong>#{when_str}</strong>, οπότε έληξε. Μπορείτε να ζητήσετε άλλη ώρα."
        ),
        tr(locale, "Request another time", "Ζητήστε άλλη ώρα"),
        cta_url,
        tr(
          locale,
          "No charge was made for this request.",
          "Δεν έγινε καμία χρέωση για αυτό το αίτημα."
        ),
        locale
      )

    deliver(
      client.email,
      tr(locale, "Your appointment request lapsed", "Το αίτημα ραντεβού σας έληξε"),
      text,
      html
    )
  end

  @doc """
  Tell a client their nutritionist added a meal plan to their calendar (an AI
  draft the nutritionist reviewed and approved — `PlanDrafts.approve/1`).
  """
  def deliver_plan_published(recipient, professional_name, week_start, url, locale) do
    week = Calendar.strftime(week_start, "%d/%m/%Y")

    text =
      tr(
        locale,
        "Hi,\n\n#{professional_name} added your meal plan for the week of #{week} to your calendar.\n\n#{url}\n",
        "Γεια σας,\n\nΟ/Η #{professional_name} πρόσθεσε το πλάνο γευμάτων σας για την εβδομάδα #{week} στο ημερολόγιό σας.\n\n#{url}\n"
      )

    html =
      html_layout(
        tr(locale, "Your meal plan is ready", "Το πλάνο γευμάτων σας είναι έτοιμο"),
        tr(locale, "Week of #{week}", "Εβδομάδα #{week}"),
        tr(locale, "Hi,", "Γεια σας,"),
        tr(
          locale,
          "<strong>#{html_escape(professional_name)}</strong> added your meal plan for the week of " <>
            "<strong>#{week}</strong> to your calendar.",
          "Ο/Η <strong>#{html_escape(professional_name)}</strong> πρόσθεσε το πλάνο γευμάτων σας για την " <>
            "εβδομάδα <strong>#{week}</strong> στο ημερολόγιό σας."
        ),
        tr(locale, "Open your plan", "Άνοιγμα πλάνου"),
        url,
        tr(
          locale,
          "You can ask your nutritionist about any meal in your messages.",
          "Μπορείτε να ρωτήσετε τον διατροφολόγο σας για οποιοδήποτε γεύμα στα μηνύματά σας."
        ),
        locale
      )

    deliver(
      recipient,
      tr(
        locale,
        "#{professional_name} added your meal plan",
        "Ο/Η #{professional_name} πρόσθεσε το πλάνο γευμάτων σας"
      ),
      text,
      html
    )
  end

  @doc "Notify the nutritionist that the client cancelled their appointment."
  def deliver_appointment_cancelled_by_client(appointment, client_name, cta_url, locale \\ "en") do
    prof = appointment.professional
    when_str = format_dt(appointment.scheduled_at, appt_tz(appointment), locale)

    text =
      tr(
        locale,
        """
        Hi,

        #{client_name} cancelled their appointment with you on Mehungry.

        When: #{when_str}

        The time slot is open again: #{cta_url}
        """,
        """
        Γεια σας,

        Ο/Η #{client_name} ακύρωσε το ραντεβού του/της μαζί σας στο Mehungry.

        Πότε: #{when_str}

        Η ώρα είναι ξανά διαθέσιμη: #{cta_url}
        """
      )

    html =
      html_layout(
        tr(locale, "Appointment cancelled", "Το ραντεβού ακυρώθηκε"),
        tr(locale, "A client cancelled", "Ένας πελάτης ακύρωσε"),
        tr(locale, "Hi #{prof.email},", "Γεια σας #{prof.email},"),
        tr(
          locale,
          "#{client_name} cancelled their appointment for <strong>#{when_str}</strong>. " <>
            "The time slot is open again.",
          "Ο/Η #{client_name} ακύρωσε το ραντεβού για <strong>#{when_str}</strong>. " <>
            "Η ώρα είναι ξανά διαθέσιμη."
        ),
        tr(locale, "Open appointments", "Άνοιγμα ραντεβού"),
        cta_url,
        tr(
          locale,
          "Any refund due to the client has been handled automatically.",
          "Τυχόν επιστροφή χρημάτων προς τον πελάτη έχει γίνει αυτόματα."
        ),
        locale
      )

    deliver(
      prof.email,
      tr(
        locale,
        "An appointment was cancelled on Mehungry",
        "Ένα ραντεβού ακυρώθηκε στο Mehungry"
      ),
      text,
      html
    )
  end

  @doc """
  Tell the nutritionist that the client moved their appointment (C-5):
  the old and the new time, and whether the new time still needs their answer
  (`requested`) or is confirmed (instant booking, `accepted`).
  """
  def deliver_appointment_moved_by_client(
        appointment,
        client_name,
        previous_at,
        cta_url,
        locale \\ "en"
      ) do
    prof = appointment.professional
    tz = appt_tz(appointment)
    new_str = format_dt(appointment.scheduled_at, tz, locale)
    old_str = if previous_at, do: format_dt(previous_at, tz, locale), else: "—"
    confirmed? = appointment.status == "accepted"

    next_text =
      if confirmed? do
        tr(
          locale,
          "It is confirmed, because you let returning clients book instantly. " <>
            "Your calendar: #{cta_url}",
          "Είναι επιβεβαιωμένο, επειδή επιτρέπετε άμεση κράτηση σε πελάτες που επιστρέφουν. " <>
            "Το ημερολόγιό σας: #{cta_url}"
        )
      else
        tr(
          locale,
          "The new time needs your answer. Accept or decline it here: #{cta_url}. " <>
            "A request you do not answer within 48 hours lapses.",
          "Η νέα ώρα χρειάζεται την απάντησή σας. Αποδεχτείτε ή απορρίψτε την εδώ: #{cta_url}. " <>
            "Ένα αίτημα που δεν απαντηθεί μέσα σε 48 ώρες λήγει."
        )
      end

    next_html =
      if confirmed? do
        tr(
          locale,
          "It is confirmed, because you let returning clients book instantly.",
          "Είναι επιβεβαιωμένο, επειδή επιτρέπετε άμεση κράτηση σε πελάτες που επιστρέφουν."
        )
      else
        tr(
          locale,
          "The new time needs your answer: accept or decline it. " <>
            "A request you do not answer within 48 hours lapses.",
          "Η νέα ώρα χρειάζεται την απάντησή σας: αποδεχτείτε ή απορρίψτε την. " <>
            "Ένα αίτημα που δεν απαντηθεί μέσα σε 48 ώρες λήγει."
        )
      end

    text =
      tr(
        locale,
        """
        Hi,

        #{client_name} moved their appointment with you.

        Was: #{old_str}
        New time: #{new_str}

        #{next_text}
        """,
        """
        Γεια σας,

        Ο/Η #{client_name} άλλαξε την ώρα του ραντεβού μαζί σας.

        Ήταν: #{old_str}
        Νέα ώρα: #{new_str}

        #{next_text}
        """
      )

    html =
      html_layout(
        tr(locale, "Appointment moved", "Αλλαγή ώρας ραντεβού"),
        tr(locale, "A client moved their appointment", "Ένας πελάτης άλλαξε την ώρα"),
        tr(locale, "Hi #{prof.email},", "Γεια σας #{prof.email},"),
        tr(
          locale,
          "#{client_name} moved their appointment with you.<br>" <>
            "Was: #{old_str}<br>New time: <strong>#{new_str}</strong><br><br>" <> next_html,
          "Ο/Η #{client_name} άλλαξε την ώρα του ραντεβού μαζί σας.<br>" <>
            "Ήταν: #{old_str}<br>Νέα ώρα: <strong>#{new_str}</strong><br><br>" <> next_html
        ),
        tr(locale, "Open appointments", "Άνοιγμα ραντεβού"),
        cta_url,
        tr(
          locale,
          "The time the appointment had before is open again.",
          "Η ώρα που είχε πριν το ραντεβού είναι ξανά διαθέσιμη."
        ),
        locale
      )

    deliver(
      prof.email,
      tr(
        locale,
        "#{client_name} moved their appointment",
        "Ο/Η #{client_name} άλλαξε την ώρα του ραντεβού"
      ),
      text,
      html
    )
  end

  @doc """
  Notify the client that the nutritionist cancelled — the client is **fully
  refunded**. `appointment` must have `:professional` and `:client` preloaded.
  """
  def deliver_appointment_cancelled_by_professional(
        appointment,
        professional_name,
        cta_url,
        locale \\ "en"
      ) do
    client = appointment.client
    when_str = format_dt(appointment.scheduled_at, appt_tz(appointment), locale)

    text =
      tr(
        locale,
        """
        Hi #{client.email},

        Unfortunately #{professional_name} had to cancel your appointment on #{when_str}.
        You've been fully refunded. You can pick another time here: #{cta_url}
        """,
        """
        Γεια σας #{client.email},

        Δυστυχώς ο/η #{professional_name} χρειάστηκε να ακυρώσει το ραντεβού σας στις #{when_str}.
        Σας επιστράφηκε πλήρως το ποσό. Μπορείτε να επιλέξετε άλλη ώρα εδώ: #{cta_url}
        """
      )

    html =
      html_layout(
        tr(locale, "Your appointment was cancelled", "Το ραντεβού σας ακυρώθηκε"),
        tr(
          locale,
          "#{professional_name} had to cancel",
          "Ο/Η #{professional_name} χρειάστηκε να ακυρώσει"
        ),
        tr(locale, "Hi #{client.email},", "Γεια σας #{client.email},"),
        tr(
          locale,
          "Unfortunately <strong>#{professional_name}</strong> had to cancel your appointment on " <>
            "<strong>#{when_str}</strong>. You've been <strong>fully refunded</strong> — nothing is owed.",
          "Δυστυχώς ο/η <strong>#{professional_name}</strong> χρειάστηκε να ακυρώσει το ραντεβού σας στις " <>
            "<strong>#{when_str}</strong>. Σας επιστράφηκε <strong>πλήρως το ποσό</strong> — δεν οφείλετε τίποτα."
        ),
        tr(locale, "Pick another time", "Επιλέξτε άλλη ώρα"),
        cta_url,
        tr(
          locale,
          "The refund returns to your original payment method.",
          "Η επιστροφή χρημάτων γίνεται στον αρχικό τρόπο πληρωμής σας."
        ),
        locale
      )

    deliver(
      client.email,
      tr(
        locale,
        "Your Mehungry appointment was cancelled",
        "Το ραντεβού σας στο Mehungry ακυρώθηκε"
      ),
      text,
      html
    )
  end

  # Escape admin-supplied free text before interpolating it into the HTML body.
  defp html_escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&#39;")
  end

  defp notes_fragment(%{notes: notes}, locale) when is_binary(notes) and notes != "",
    do: tr(locale, " Their note: “#{notes}”.", " Η σημείωσή τους: «#{notes}».")

  defp notes_fragment(_, _locale), do: ""

  # Pick the English or Greek variant of a string for emails. Core app has no
  # Gettext backend (it can't depend on the web app), so appointment emails are
  # localized with explicit per-locale variants — the same shape as
  # `deliver_confirmation_instructions`.
  defp tr("el", _en, el), do: el
  defp tr(_locale, en, _el), do: en

  @el_days {"Δευτέρα", "Τρίτη", "Τετάρτη", "Πέμπτη", "Παρασκευή", "Σάββατο", "Κυριακή"}
  @el_months {"Ιανουαρίου", "Φεβρουαρίου", "Μαρτίου", "Απριλίου", "Μαΐου", "Ιουνίου", "Ιουλίου",
              "Αυγούστου", "Σεπτεμβρίου", "Οκτωβρίου", "Νοεμβρίου", "Δεκεμβρίου"}

  # Appointment times are stored as UTC; render them in the professional's
  # timezone with the matching zone abbreviation (e.g. EET/EEST), falling back to
  # UTC when the professional has no declared timezone.
  defp format_dt(%NaiveDateTime{} = utc, tz, "el") do
    dt = Mehungry.Time.to_local_dt(utc, tz)

    Calendar.strftime(dt, "%A %-d %B %Y, %H:%M ",
      day_of_week_names: fn d -> elem(@el_days, d - 1) end,
      month_names: fn m -> elem(@el_months, m - 1) end
    ) <> dt.zone_abbr
  end

  defp format_dt(%NaiveDateTime{} = utc, tz, _locale) do
    dt = Mehungry.Time.to_local_dt(utc, tz)
    Calendar.strftime(dt, "%A %-d %B %Y, %H:%M ") <> dt.zone_abbr
  end

  # The professional's IANA timezone for an appointment (defaults to UTC when the
  # professional is unknown or has no declared timezone).
  defp appt_tz(%{professional_id: pid}) when is_integer(pid) do
    Mehungry.Time.tz(Mehungry.Professionals.get_professional_profile(pid))
  end

  defp appt_tz(_), do: Mehungry.Time.tz(nil)

  defp deliver_with_ics(recipient, subject, text, html, ics_string) do
    email =
      new()
      |> to(recipient)
      |> from({"M3Hungry", "noreply@m3hungry.com"})
      |> subject(subject)
      |> text_body(text)
      |> html_body(html)
      |> attachment(
        Swoosh.Attachment.new({:data, ics_string},
          filename: "appointment.ics",
          content_type: "text/calendar",
          type: :attachment
        )
      )

    case Mailer.deliver(email) do
      {:ok, _metadata} ->
        {:ok, email}

      {:error, reason} ->
        Logger.error(
          "[UserNotifier] failed to deliver #{inspect(subject)} to #{inspect(recipient)}: " <>
            inspect(reason)
        )

        {:error, reason}
    end
  end
end
