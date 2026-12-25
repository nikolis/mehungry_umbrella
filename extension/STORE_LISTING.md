# Chrome Web Store listing — texts to paste

Texts for the developer console (https://chrome.google.com/webstore/devconsole). The name and the
short description come from `_locales/*/messages.json` in the zip; everything below is typed into
the console. Steps around it: [`README.md`](README.md) § Publishing.

## Store listing tab

**Category:** Education (second choice: Workflow & Planning)
**Language:** English, with a Greek translation of the listing
**Homepage URL:** `https://www.m3hungry.com/en/for-nutritionists`
**Support URL:** `https://www.m3hungry.com/legal`
**Screenshots:** 1280×800 — `dist/store-screenshot-1.png` (at least one; up to five)

### Detailed description (English)

```
Keep your notes where you read the paper.

m3hungry Research Notes is for nutritionists and dietitians who use m3hungry. Mark a passage in a scientific paper, write your note next to it, and find both later in your m3hungry research library.

HOW IT WORKS
• Open a paper on PubMed, PubMed Central or Europe PMC. On a journal's own site, allow the extension once.
• Select a passage and press "Add note". The side panel opens with the passage quoted. Write your note and save.
• Come back to the page later: your passages are marked again, and a click on a note scrolls to its passage.
• The paper is recognised by its PMID, PMCID or DOI, so notes written on the journal's page and on PubMed belong to the same paper.
• In m3hungry, the paper is in "Saved papers" and the note in "My notes", each with a link back to the page where you wrote it. Tag the paper with a condition and it appears on the files of your clients with that condition.

WHAT YOU NEED
A m3hungry account on the nutritionist plan. You connect once from the side panel; your password is never typed into the extension.

PRIVACY
• The extension works only on pages of scientific papers.
• It sends m3hungry the paper's identifiers, the passages you mark and the notes you write. It does not send the rest of the page.
• The connection can reach only your research notes and saved papers. It cannot reach your clients, messages or appointments.
• Your notes are private to you. Disconnect at any time from the side panel or from your m3hungry workspace.

Not supported: PDF files, and pages that carry no PMID, PMCID or DOI.

In English and Greek.
```

### Detailed description (Greek)

```
Κρατήστε τις σημειώσεις σας εκεί που διαβάζετε τη δημοσίευση.

Το m3hungry Σημειώσεις έρευνας είναι για διατροφολόγους και διαιτολόγους που χρησιμοποιούν το m3hungry. Επισημάνετε ένα απόσπασμα σε μια επιστημονική δημοσίευση, γράψτε δίπλα τη σημείωσή σας και βρείτε τα αργότερα στη βιβλιοθήκη έρευνάς σας στο m3hungry.

ΠΩΣ ΛΕΙΤΟΥΡΓΕΙ
• Ανοίξτε μια δημοσίευση στο PubMed, στο PubMed Central ή στο Europe PMC. Στη σελίδα ενός περιοδικού, επιτρέψτε την επέκταση μία φορά.
• Επιλέξτε ένα απόσπασμα και πατήστε «Προσθήκη σημείωσης». Ανοίγει το πλαϊνό πλαίσιο με το απόσπασμα. Γράψτε τη σημείωσή σας και αποθηκεύστε.
• Όταν επιστρέψετε στη σελίδα, τα αποσπάσματά σας είναι ξανά επισημασμένα και ένα κλικ στη σημείωση σας πηγαίνει στο απόσπασμα.
• Η δημοσίευση αναγνωρίζεται από το PMID, το PMCID ή το DOI της. Έτσι οι σημειώσεις που γράψατε στη σελίδα του περιοδικού και στο PubMed ανήκουν στην ίδια δημοσίευση.
• Στο m3hungry, η δημοσίευση βρίσκεται στις «Αποθηκευμένες δημοσιεύσεις» και η σημείωση στο «Οι σημειώσεις μου», με σύνδεσμο προς τη σελίδα όπου τη γράψατε. Συνδέστε τη δημοσίευση με μια πάθηση και θα εμφανίζεται στους φακέλους των πελατών σας με αυτή την πάθηση.

ΤΙ ΧΡΕΙΑΖΕΣΤΕ
Λογαριασμό m3hungry στο πρόγραμμα διατροφολόγου. Συνδέεστε μία φορά από το πλαϊνό πλαίσιο. Ο κωδικός σας δεν πληκτρολογείται ποτέ στην επέκταση.

ΑΠΟΡΡΗΤΟ
• Η επέκταση λειτουργεί μόνο σε σελίδες επιστημονικών δημοσιεύσεων.
• Στέλνει στο m3hungry τα αναγνωριστικά της δημοσίευσης, τα αποσπάσματα που επισημαίνετε και τις σημειώσεις που γράφετε. Δεν στέλνει την υπόλοιπη σελίδα.
• Η σύνδεση φτάνει μόνο στις σημειώσεις έρευνας και στις αποθηκευμένες δημοσιεύσεις σας. Δεν φτάνει στους πελάτες, στα μηνύματα ή στα ραντεβού σας.
• Οι σημειώσεις σας είναι μόνο δικές σας. Αποσυνδέεστε όποτε θέλετε από το πλαϊνό πλαίσιο ή από τον χώρο εργασίας σας στο m3hungry.

Δεν υποστηρίζονται: αρχεία PDF και σελίδες χωρίς PMID, PMCID ή DOI.

Στα Αγγλικά και στα Ελληνικά.
```

## Privacy practices tab

### Single purpose

```
Keep research notes on scientific papers: the user marks a passage on a paper's page (PubMed, PubMed Central, Europe PMC or a journal site) and writes a note, which is saved to their m3hungry research library and shown again when they return to the page.
```

### Permission justifications

| Permission | Text |
|---|---|
| `storage` | `Keeps the connection token and the connected account's name, so the user stays connected between browser sessions. Nothing else is stored.` |
| `sidePanel` | `The whole interface is a side panel next to the paper: the list of the user's notes on this paper and the form to write a new one. A side panel lets the user read the paper and write at the same time.` |
| `identity` | `Used only for chrome.identity.launchWebAuthFlow, to connect the extension to the user's m3hungry account (authorization code with PKCE). The user logs in on m3hungry.com, never in the extension. No Google account data is read.` |
| `activeTab` | `When the user presses the toolbar button or the right-click "Add note in m3hungry" item on a journal page that is not one of the preset sites, the extension reads that one page's paper identifier (DOI / PMID) and the text the user selected.` |
| `scripting` | `Starts the note script on the page the user asked for (with activeTab), and registers it for the journal sites the user explicitly allowed. The script marks the user's saved passages and shows the "Add note" button. All code is in the package.` |
| `contextMenus` | `Adds one right-click item on selected text, "Add note in m3hungry", which opens the side panel with the selection quoted.` |
| Host permissions (`m3hungry.com`, PubMed, PubMed Central, Europe PMC) | `m3hungry.com is the user's own account, where notes are saved and read. PubMed, PubMed Central and Europe PMC are the sites where scientific papers are read; the note script runs there to mark the user's saved passages and offer "Add note".` |
| Optional host permission (`https://*/*`) | `Scientific papers are also read on thousands of journal and publisher sites that cannot be listed in advance. This access is optional and never requested at install: the side panel asks only when the user presses "Allow on all journal sites" or "Only this site". On those pages the script acts only when the page carries a paper identifier (DOI, PMID or PMCID); other pages are ignored and nothing is sent.` |

**Remote code:** No, I am not using remote code. (All JavaScript is in the package; the server
returns JSON only.)

### Data usage — boxes to tick

| Category | Tick | Why |
|---|---|---|
| Personally identifiable information | no | |
| Health information | no | |
| Financial and payment information | no | |
| Authentication information | **yes** | the m3hungry connection token |
| Personal communications | no | |
| Location | no | |
| Web history | **yes** | the identifiers and address of the paper pages the user opens are sent to look up their notes |
| User activity | no | |
| Website content | **yes** | the passage the user marks, with a little text around it, and their note |

Tick all three statements: data is not sold to third parties, not used or transferred for purposes
unrelated to the single purpose, not used for creditworthiness or lending.

**Privacy policy URL:** `https://www.m3hungry.com/privacy_policy#browser-extension`

## Distribution tab

Public, all regions, free.

## Test instructions tab (for the reviewer)

The extension needs a m3hungry account on the nutritionist plan. Make a reviewer account first,
then fill in its login below. The account must have a password (not Google/Facebook login).

```
Username: <reviewer account email>
Password: <reviewer account password>

1. Open https://pubmed.ncbi.nlm.nih.gov/31142457/ and press the extension's toolbar button. The side panel opens.
2. Press "Connect to m3hungry". A m3hungry window opens: log in with the account above, then press "Connect".
3. Select a sentence in the abstract. Press the "Add note" button that appears next to it, write a note in the side panel and save.
4. Reload the page: the sentence is marked again and the note is listed in the side panel.
5. Journal sites (optional host access): open a paper on a journal site, open the side panel and press "Only this site". Chrome asks for permission; after that steps 3 and 4 work there too.
6. The notes are also at https://www.m3hungry.com/nutritionist/research/notes
```

## Before submitting for review

The item gets its id when the zip is uploaded (the console's address bar). Put that id in the Fly
secret `BROWSER_EXTENSION_IDS` **before** pressing Submit: the reviewer follows the test
instructions above, and the server refuses to connect a build whose id it does not know.

## After approval

Publish the item, then put its link in the Fly secret `BROWSER_EXTENSION_STORE_URL` (this shows the
install button in the workspace).
