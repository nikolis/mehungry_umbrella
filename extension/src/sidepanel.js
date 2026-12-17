// The side panel: connect, the paper open in the tab, the note being written,
// and the nutritionist's notes on that paper. It asks the page script what the
// page is, asks the server for the notes (api.js), and tells the page script
// which passages to mark.
(function () {
  const M3H = globalThis.M3H;
  const api = M3H.api;
  const t = (key, substitutions) => chrome.i18n.getMessage(key, substitutions) || key;
  const $ = (id) => document.getElementById(id);

  const BUILT_IN_HOSTS = ["pubmed.ncbi.nlm.nih.gov", "pmc.ncbi.nlm.nih.gov", "www.ncbi.nlm.nih.gov", "europepmc.org"];

  const state = {
    session: null,
    tab: null,
    page: null, // {ids, url, title} from the page script; null when it is not running there
    paper: null,
    notes: [],
    placed: new Set(),
    pending: null, // the selection waiting for its note
    composing: false,
    editingId: null,
    siteAllowed: true,
    busy: false,
  };

  // ── Small helpers ─────────────────────────────────────────────────────────

  function localize() {
    for (const el of document.querySelectorAll("[data-i18n]")) el.textContent = t(el.dataset.i18n);
    for (const el of document.querySelectorAll("[data-i18n-placeholder]"))
      el.placeholder = t(el.dataset.i18nPlaceholder);
  }

  function showError(error) {
    const el = $("error");
    if (!error) {
      el.hidden = true;
      return;
    }

    const status = error.status;
    let key = "errorGeneric";
    if (status === 0) key = "errorOffline";
    else if (status === 403) key = "errorNotNutritionist";
    else if (status === 404) key = "errorPaperNotFound";
    else if (status === 429) key = "errorTooMany";
    else if (status === 502) key = "errorPubmedDown";
    else if (status === 401) key = "errorSignedOut";

    let text = status === 422 && error.message ? error.message : t(key);
    // An error that did not come from the server (the connect window could not
    // load, was closed, …): show what the browser said, it is the only clue.
    if (status === undefined && error.message) text += " (" + error.message + ")";
    el.textContent = text;
    el.hidden = false;
  }

  async function guarded(work) {
    if (state.busy) return;
    state.busy = true;
    showError(null);
    try {
      await work();
    } catch (error) {
      showError(error);
      if (error && error.status === 401) state.session = null;
    } finally {
      state.busy = false;
      render();
    }
  }

  function toPage(message) {
    if (!state.tab) return Promise.resolve(null);
    return chrome.tabs.sendMessage(state.tab.id, message).catch(() => null);
  }

  function pendingKey() {
    return state.tab ? "pending:" + state.tab.id : null;
  }

  // ── Loading ───────────────────────────────────────────────────────────────

  async function activeTab() {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    return tab || null;
  }

  async function loadPending() {
    const key = pendingKey();
    if (!key) return (state.pending = null);
    const stored = await chrome.storage.session.get(key);
    const pending = stored[key] || null;
    // A selection made on another paper (the tab has moved on) is dropped.
    const same =
      pending && state.page && M3H.paperKey(pending.ids) === M3H.paperKey(state.page.ids);
    state.pending = same ? pending : null;
    if (state.pending) state.composing = true;
  }

  async function markOnPage() {
    const reply = await toPage({ type: "notes", notes: state.notes });
    state.placed = new Set((reply && reply.placed) || []);
  }

  async function checkSite() {
    state.siteAllowed = true;
    state.siteKnown = true;
    const url = (state.page && state.page.url) || (state.tab && state.tab.url);

    // Chrome does not tell us the address of a tab we have no access to. With no
    // page script answering either, this is a site we are not allowed on yet.
    if (!url) {
      state.siteKnown = false;
      state.siteAllowed = !!state.page || !state.tab;
      return;
    }
    if (!/^https:/.test(url)) return;

    const { hostname, origin } = new URL(url);
    if (BUILT_IN_HOSTS.includes(hostname) || /(^|\.)m3hungry\.com$|^localhost$/.test(hostname)) return;
    state.siteAllowed = await chrome.permissions.contains({ origins: [origin + "/*"] });
  }

  let refreshing = 0;
  async function refresh() {
    const run = ++refreshing;
    showError(null);

    state.session = await api.session();
    state.tab = await activeTab();
    state.page = await toPage({ type: "page" });
    state.paper = null;
    state.notes = [];
    state.placed = new Set();
    state.editingId = null;
    state.composing = false;

    if (state.session && state.page && M3H.hasIdentifier(state.page.ids)) {
      try {
        const data = await api.lookup(state.page.ids);
        if (run !== refreshing) return;
        state.paper = data.paper;
        state.notes = data.notes || [];
        await markOnPage();
      } catch (error) {
        if (error.status === 401) state.session = null;
        else showError(error);
      }
    }

    if (run !== refreshing) return;
    await checkSite();
    await loadPending();
    render();
  }

  // ── Rendering ─────────────────────────────────────────────────────────────

  function render() {
    const connected = !!state.session;
    $("view-connect").hidden = connected;
    $("view-main").hidden = !connected;
    $("disconnect").hidden = !connected;
    $("account").textContent = connected && state.session.user ? state.session.user.name : "";
    if (!connected) return;

    const isPaper = !!(state.page && M3H.hasIdentifier(state.page.ids));

    const hint = $("page-hint");
    hint.hidden = isPaper || (!state.page && !state.siteAllowed);
    if (!state.page) hint.textContent = t("hintNoPage");
    else if (!isPaper) hint.textContent = t("hintNotPaper");

    $("site").hidden = state.siteAllowed;
    $("site-allow").hidden = !state.siteKnown;

    $("paper").hidden = !isPaper;
    $("notes-block").hidden = !isPaper;
    $("composer").hidden = !(isPaper && state.composing);
    $("howto").hidden = !isPaper || state.composing;
    if (!isPaper) return;

    $("paper-title").textContent = (state.paper && state.paper.title) || state.page.title || t("untitledPaper");
    $("paper-meta").textContent = paperMeta();

    const saved = !!(state.paper && state.paper.saved);
    const save = $("paper-save");
    save.textContent = saved ? t("paperSaved") : t("savePaper");
    save.classList.toggle("primary", !saved);
    save.disabled = state.busy;

    const open = $("paper-open");
    open.hidden = !state.paper;
    if (state.paper) open.href = state.paper.app_url;

    const quote = $("composer-quote");
    quote.hidden = !state.pending;
    quote.textContent = state.pending ? state.pending.quote : "";

    $("note-new").hidden = state.composing;
    $("notes-heading").textContent = t("notesHeading", [String(state.notes.length)]);
    $("notes-empty").hidden = state.notes.length > 0 || state.composing;
    $("composer-nopassage").hidden = !!state.pending;
    renderNotes();
  }

  function paperMeta() {
    const ids = state.page.ids;
    const parts = [];
    if (state.paper && state.paper.journal) parts.push(state.paper.journal);
    if (state.paper && state.paper.publication_date) parts.push(state.paper.publication_date);
    if (ids.pmid || (state.paper && state.paper.pmid)) parts.push("PMID " + (ids.pmid || state.paper.pmid));
    else if (ids.pmcid) parts.push(ids.pmcid);
    else if (ids.doi) parts.push("DOI " + ids.doi);
    return parts.join(" · ");
  }

  function button(label, className, onClick) {
    const el = document.createElement("button");
    el.type = "button";
    el.textContent = label;
    if (className) el.className = className;
    el.addEventListener("click", onClick);
    return el;
  }

  function renderNotes() {
    const list = $("notes");
    list.replaceChildren();

    for (const note of state.notes) {
      const item = document.createElement("li");
      item.className = "note";

      if (state.editingId === note.id) {
        const area = document.createElement("textarea");
        area.rows = 4;
        area.maxLength = 4000;
        area.value = note.body || "";
        const actions = document.createElement("div");
        actions.className = "row";
        actions.append(
          button(t("saveNote"), "primary", () => saveEdit(note, area.value)),
          button(t("cancel"), "", () => {
            state.editingId = null;
            render();
          })
        );
        item.append(area, actions);
        list.append(item);
        continue;
      }

      const body = document.createElement("p");
      body.className = "body";
      body.textContent = note.body || "";
      item.append(body);

      if (note.quote) {
        const found = state.placed.has(note.id);
        const quote = button("“" + note.quote + "”", "quote", () => toPage({ type: "scroll", noteId: note.id }));
        quote.title = found ? t("showOnPage") : "";
        quote.disabled = !found;
        item.append(quote);

        if (!found) {
          const missing = document.createElement("p");
          missing.className = "missing";
          missing.textContent = t("passageNotOnPage");
          item.append(missing);
        }
      }

      const actions = document.createElement("div");
      actions.className = "row actions";
      actions.append(
        button(t("edit"), "link", () => {
          state.editingId = note.id;
          render();
        }),
        button(t("delete"), "link danger", () => removeNote(note))
      );
      item.append(actions);
      list.append(item);
    }
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  function connect() {
    return guarded(async () => {
      const user = await api.connect();
      state.session = { token: true, user };
      await refresh();
    });
  }

  function disconnect() {
    return guarded(async () => {
      await api.disconnect();
      state.session = null;
      state.notes = [];
      await markOnPage();
    });
  }

  function saveNote(event) {
    event.preventDefault();
    const body = $("composer-body").value.trim();
    if (!body) return $("composer-body").focus();

    return guarded(async () => {
      const pending = state.pending;
      const data = await api.createNote({
        paper: state.page.ids,
        body,
        quote: pending ? pending.quote : null,
        prefix: pending ? pending.prefix : null,
        suffix: pending ? pending.suffix : null,
        page_url: (pending && pending.page_url) || state.page.url.split("#")[0],
      });

      state.paper = data.paper;
      state.notes = [data.note, ...state.notes];
      await clearComposer();
      await markOnPage();
    });
  }

  async function clearComposer() {
    state.pending = null;
    state.composing = false;
    $("composer-body").value = "";
    const key = pendingKey();
    if (key) await chrome.storage.session.remove(key);
  }

  function saveEdit(note, value) {
    const body = value.trim();
    if (!body) return;

    return guarded(async () => {
      const data = await api.updateNote(note.id, body);
      state.notes = state.notes.map((n) => (n.id === note.id ? data.note : n));
      state.editingId = null;
    });
  }

  function removeNote(note) {
    if (!confirm(t("confirmDelete"))) return;

    return guarded(async () => {
      await api.deleteNote(note.id);
      state.notes = state.notes.filter((n) => n.id !== note.id);
      await markOnPage();
    });
  }

  function togglePaper() {
    return guarded(async () => {
      if (state.paper && state.paper.saved) {
        await api.unsavePaper(state.paper.study_id);
        state.paper = { ...state.paper, saved: false };
      } else {
        const data = await api.savePaper(state.page.ids);
        state.paper = data.paper;
      }
    });
  }

  // Journal sites. The extension runs by itself on PubMed, PubMed Central and
  // Europe PMC; anywhere else Chrome has to be asked, for this one site or for
  // every site. The service worker then starts the page script on the allowed
  // sites (it listens for the permission change).
  async function allow(origins) {
    // Must be the first thing in the click: Chrome only asks on a user gesture.
    const granted = await chrome.permissions.request({ origins });
    if (!granted) return;

    if (state.tab) await chrome.runtime.sendMessage({ type: "inject", tabId: state.tab.id }).catch(() => null);
    await refresh();
  }

  function allowSite() {
    const url = (state.page && state.page.url) || (state.tab && state.tab.url);
    if (url) return allow([new URL(url).origin + "/*"]);
  }

  function allowAllSites() {
    return allow(["https://*/*"]);
  }

  // ── Wiring ────────────────────────────────────────────────────────────────

  $("connect").addEventListener("click", connect);
  $("disconnect").addEventListener("click", disconnect);
  $("composer").addEventListener("submit", saveNote);
  $("composer-cancel").addEventListener("click", () => clearComposer().then(render));
  $("paper-save").addEventListener("click", togglePaper);
  $("site-allow").addEventListener("click", allowSite);
  $("site-allow-all").addEventListener("click", allowAllSites);
  // "Write a note": about the passage selected on the page, when there is one.
  $("note-new").addEventListener("click", async () => {
    const reply = await toPage({ type: "selection" });
    if (reply && reply.selection) state.pending = reply.selection;
    state.composing = true;
    render();
    $("composer-body").focus();
  });

  chrome.tabs.onActivated.addListener(refresh);
  chrome.tabs.onUpdated.addListener((tabId, change) => {
    if (state.tab && tabId === state.tab.id && change.status === "complete") refresh();
  });

  chrome.runtime.onMessage.addListener((message) => {
    if (!message || !state.tab || message.tabId !== state.tab.id) return false;

    if (message.type === "injected") refresh();

    // "Add note" was pressed on the page: show its passage in the composer.
    if (message.type === "pending") {
      loadPending().then(() => {
        render();
        if (state.pending) $("composer-body").focus();
      });
    }
    return false;
  });

  // A developer build may point at another server (a local one).
  const self = chrome.management && chrome.management.getSelf ? chrome.management.getSelf() : Promise.resolve(null);
  self.then(async (self) => {
    if (!self || self.installType !== "development") return;
    $("dev").hidden = false;
    $("dev-base").value = await api.base();
    $("dev-save").addEventListener("click", async () => {
      const value = $("dev-base").value.trim().replace(/\/+$/, "");
      if (!value) {
        await chrome.storage.local.remove(["api_base", "token", "user"]);
      } else {
        const granted = await chrome.permissions.request({ origins: [new URL(value).origin + "/*"] });
        if (!granted) return;
        await chrome.storage.local.set({ api_base: value });
        await chrome.storage.local.remove(["token", "user"]);
      }
      refresh();
    });
  });

  localize();
  refresh();
})();
