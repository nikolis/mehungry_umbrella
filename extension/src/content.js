// The page script: runs on a paper's page (PubMed, PubMed Central, Europe PMC,
// or a journal site the person switched it on for).
//   - works out which paper the page is (identify.js);
//   - marks the passages the nutritionist already has notes on
//     (CSS Custom Highlight API: nothing in the page's own DOM is changed);
//   - shows an "Add note" button next to a text selection, and sends the
//     selection, with its surroundings (anchor.js), to the side panel.
// It never talks to the server itself: it asks the service worker.
(function () {
  // Started again in the same page (the extension was updated or reloaded, or
  // the toolbar button was pressed): the earlier copy can no longer talk to the
  // extension, so it is shut down and this one takes over.
  if (typeof globalThis.__m3hTeardown === "function") {
    try {
      globalThis.__m3hTeardown();
    } catch (_e) {
      // Nothing to clean up.
    }
  }

  const listeners = new AbortController();
  let pollTimer = null;

  function alive() {
    try {
      return !!chrome.runtime.id;
    } catch (_e) {
      return false;
    }
  }

  const M3H = globalThis.M3H;
  const HIGHLIGHT = "m3h-note";
  const HIGHLIGHT_ACTIVE = "m3h-note-active";
  const SKIP = new Set(["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "TEXTAREA", "SELECT", "OPTION"]);
  const INLINE = new Set([
    "A", "ABBR", "B", "BDI", "BDO", "CITE", "CODE", "DFN", "EM", "FONT", "I", "KBD", "LABEL", "MARK",
    "Q", "S", "SAMP", "SMALL", "SPAN", "STRONG", "SUB", "SUP", "TIME", "U", "VAR", "WBR",
  ]);

  const state = {
    ids: { pmid: null, pmcid: null, doi: null },
    url: location.href,
    notes: [],
    placed: new Map(), // note id → Range
    host: null, // the bubble's shadow host
    pendingRange: null,
  };

  // ── Which paper ───────────────────────────────────────────────────────────

  function readMetas() {
    return Array.from(document.querySelectorAll("meta[name], meta[property]")).map((meta) => ({
      name: meta.getAttribute("name") || meta.getAttribute("property"),
      content: meta.getAttribute("content"),
    }));
  }

  function paperTitle() {
    const meta = document.querySelector('meta[name="citation_title"], meta[property="og:title"]');
    return ((meta && meta.getAttribute("content")) || document.title || "").trim().slice(0, 300);
  }

  function identify() {
    state.url = location.href;
    state.ids = M3H.identify({ url: location.href, metas: readMetas() });
  }

  // ── The page's text, as one string ────────────────────────────────────────
  // Text nodes in document order. Between two nodes of different blocks a line
  // break is put in (it is in no node), so "…end.Next paragraph" reads as two
  // words when a selection or a stored quote spans paragraphs.

  function blockOf(node) {
    let el = node.parentElement;
    while (el && INLINE.has(el.tagName)) el = el.parentElement;
    return el;
  }

  function buildModel() {
    const entries = [];
    let text = "";
    let lastBlock = null;
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
      acceptNode(node) {
        const parent = node.parentElement;
        if (!parent || SKIP.has(parent.tagName)) return NodeFilter.FILTER_REJECT;
        if (state.host && state.host.contains(node)) return NodeFilter.FILTER_REJECT;
        return NodeFilter.FILTER_ACCEPT;
      },
    });

    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const block = blockOf(node);
      if (entries.length && block !== lastBlock) text += "\n";
      lastBlock = block;
      entries.push({ node, start: text.length, end: text.length + node.data.length });
      text += node.data;
    }

    return { text, entries };
  }

  function entryAt(model, offset, preferNext) {
    // The entry holding `offset`; on a boundary between two nodes, the next one
    // for a start and the previous one for an end.
    let lo = 0;
    let hi = model.entries.length - 1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      const entry = model.entries[mid];
      if (offset < entry.start) hi = mid - 1;
      else if (offset > entry.end) lo = mid + 1;
      else {
        if (preferNext && offset === entry.end && mid + 1 < model.entries.length && model.entries[mid + 1].start === offset)
          return model.entries[mid + 1];
        if (!preferNext && offset === entry.start && mid > 0 && model.entries[mid - 1].end === offset)
          return model.entries[mid - 1];
        return entry;
      }
    }
    // In a line break between blocks.
    return model.entries[Math.min(lo, model.entries.length - 1)] || null;
  }

  function rangeFor(model, start, end) {
    const first = entryAt(model, start, true);
    const last = entryAt(model, end, false);
    if (!first || !last) return null;

    const range = document.createRange();
    try {
      range.setStart(first.node, Math.min(Math.max(start - first.start, 0), first.node.data.length));
      range.setEnd(last.node, Math.min(Math.max(end - last.start, 0), last.node.data.length));
    } catch (_e) {
      return null;
    }
    return range.collapsed ? null : range;
  }

  // The text offsets of a DOM range (a selection).
  function offsetsOf(model, range) {
    let start = null;
    let end = null;

    for (const entry of model.entries) {
      if (!range.intersectsNode(entry.node)) {
        if (start !== null) break; // past the range
        continue;
      }
      const length = entry.node.data.length;
      if (start === null) start = entry.start + (range.startContainer === entry.node ? range.startOffset : 0);
      end = entry.start + (range.endContainer === entry.node ? range.endOffset : length);
    }

    return start !== null && end !== null && end > start ? { start, end } : null;
  }

  // ── Marking the saved passages ────────────────────────────────────────────

  // A constructed stylesheet: a page's Content-Security-Policy can refuse an
  // injected <style> element, but not this.
  let styled = false;
  function ensureStyle() {
    if (styled) return;
    styled = true;
    const sheet = new CSSStyleSheet();
    sheet.replaceSync(
      "::highlight(" + HIGHLIGHT + "){background-color:rgba(255,205,70,.45);color:inherit}" +
        "::highlight(" + HIGHLIGHT_ACTIVE + "){background-color:rgba(255,150,40,.7);color:inherit}"
    );
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
  }

  function paint() {
    state.placed = new Map();
    if (!globalThis.CSS || !CSS.highlights || typeof Highlight === "undefined") return;

    CSS.highlights.delete(HIGHLIGHT);
    CSS.highlights.delete(HIGHLIGHT_ACTIVE);

    const withQuote = state.notes.filter((note) => note.quote);
    if (!withQuote.length || !document.body) return;

    const model = buildModel();
    for (const note of withQuote) {
      const found = M3H.anchor.find(model.text, note);
      const range = found && rangeFor(model, found.start, found.end);
      if (range) state.placed.set(note.id, range);
    }

    if (state.placed.size) {
      ensureStyle();
      CSS.highlights.set(HIGHLIGHT, new Highlight(...state.placed.values()));
    }
  }

  // Pages that fill in their text after loading (Europe PMC, some journals):
  // try again for the notes not found yet.
  function paintWithRetries() {
    paint();
    for (const delay of [1500, 4000]) {
      setTimeout(() => {
        const missing = state.notes.some((note) => note.quote && !state.placed.has(note.id));
        if (missing) paint();
      }, delay);
    }
  }

  function scrollToNote(noteId) {
    const range = state.placed.get(noteId);
    if (!range) return false;

    const target = range.startContainer.parentElement;
    if (target) target.scrollIntoView({ behavior: "smooth", block: "center" });

    if (globalThis.CSS && CSS.highlights) {
      ensureStyle();
      CSS.highlights.set(HIGHLIGHT_ACTIVE, new Highlight(range));
      setTimeout(() => CSS.highlights.delete(HIGHLIGHT_ACTIVE), 2500);
    }
    return true;
  }

  async function loadNotes() {
    if (!M3H.hasIdentifier(state.ids)) {
      state.notes = [];
      paint();
      return;
    }

    let reply;
    try {
      reply = await chrome.runtime.sendMessage({ type: "lookup", ids: state.ids });
    } catch (_e) {
      return; // the extension was reloaded; this page script is orphaned
    }

    state.notes = reply && reply.ok ? reply.data.notes || [] : [];
    paintWithRetries();
  }

  // ── "Add note" next to a selection ────────────────────────────────────────

  function ensureBubble() {
    if (state.host) return state.host;

    const host = document.createElement("div");
    host.id = "m3h-bubble-host";
    host.style.cssText = "all:initial;position:absolute;z-index:2147483647;display:none;top:0;left:0";
    const root = host.attachShadow({ mode: "open" });
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = chrome.i18n.getMessage("addNote") || "Add note";
    button.style.cssText =
      "all:initial;font:600 13px/1 system-ui,sans-serif;color:#fff;background:#2f6b4f;" +
      "padding:8px 12px;border-radius:8px;cursor:pointer;box-shadow:0 2px 8px rgba(0,0,0,.3)";

    // Keep the selection: a mousedown on the button must not clear it.
    button.addEventListener("mousedown", (event) => event.preventDefault());
    button.addEventListener("click", (event) => {
      event.preventDefault();
      event.stopPropagation();
      compose();
    });

    root.appendChild(button);
    document.documentElement.appendChild(host);
    state.host = host;
    return host;
  }

  function hideBubble() {
    if (state.host) state.host.style.display = "none";
    state.pendingRange = null;
  }

  function onSelectionSettled() {
    if (!alive()) return teardown();
    if (!M3H.hasIdentifier(state.ids)) return hideBubble();

    const selection = document.getSelection();
    if (!selection || selection.isCollapsed || selection.rangeCount === 0) return hideBubble();

    const range = selection.getRangeAt(0);
    if (M3H.anchor.normalize(selection.toString()).length < 3) return hideBubble();
    if (state.host && state.host.contains(range.commonAncestorContainer)) return;

    // Not inside a form field (a search box is not the paper).
    const container = range.commonAncestorContainer;
    const element = container.nodeType === Node.ELEMENT_NODE ? container : container.parentElement;
    if (element && element.closest("input, textarea, [contenteditable=''], [contenteditable='true']")) return hideBubble();

    const rects = range.getClientRects();
    const rect = rects.length ? rects[rects.length - 1] : range.getBoundingClientRect();
    if (!rect || (rect.width === 0 && rect.height === 0)) return hideBubble();

    const host = ensureBubble();
    host.style.display = "block";
    host.style.left = Math.max(8, Math.min(rect.right + scrollX - 40, scrollX + innerWidth - 120)) + "px";
    host.style.top = rect.bottom + scrollY + 8 + "px";
    state.pendingRange = range.cloneRange();
  }

  // The passage of a range, ready for the side panel; null when it has no text.
  function describeRange(range) {
    if (!range || range.collapsed) return null;
    const model = buildModel();
    const offsets = offsetsOf(model, range);
    const anchor = offsets && M3H.anchor.describe(model.text, offsets.start, offsets.end);
    return anchor ? { ...anchor, ids: state.ids, page_url: location.href.split("#")[0] } : null;
  }

  // What is selected on the page right now (the panel's "Write a note" and the
  // right-click menu use it).
  function currentSelection() {
    const selection = document.getSelection();
    if (!selection || selection.isCollapsed || selection.rangeCount === 0) return null;
    if (!M3H.hasIdentifier(state.ids)) return null;
    return describeRange(selection.getRangeAt(0));
  }

  function compose() {
    const selection = describeRange(state.pendingRange);
    hideBubble();
    if (!selection) return;

    // Sent in the click itself: the service worker opens the side panel on it.
    try {
      chrome.runtime.sendMessage({ type: "compose", selection }).catch(() => {});
    } catch (_e) {
      teardown();
    }
  }

  let selectionTimer = null;
  document.addEventListener(
    "selectionchange",
    () => {
      clearTimeout(selectionTimer);
      selectionTimer = setTimeout(onSelectionSettled, 250);
    },
    { signal: listeners.signal }
  );
  document.addEventListener("scroll", () => state.host && state.pendingRange && onSelectionSettled(), {
    passive: true,
    signal: listeners.signal,
  });

  // ── Messages from the side panel ──────────────────────────────────────────

  function onMessage(message, _sender, sendResponse) {
    if (!message || typeof message.type !== "string") return false;

    switch (message.type) {
      case "ping":
        sendResponse({ ok: true });
        return false;

      // The passage selected on the page right now, if any.
      case "selection":
        sendResponse({ selection: currentSelection() });
        return false;

      // What is this page? (The panel does its own lookup with it.)
      case "page":
        identify();
        sendResponse({ ids: state.ids, url: state.url, title: paperTitle() });
        return false;

      // The panel has the fresh list (after a save, edit or delete): mark it and
      // say which notes were found on this page.
      case "notes":
        state.notes = message.notes || [];
        paint();
        sendResponse({ placed: Array.from(state.placed.keys()) });
        return false;

      case "scroll":
        sendResponse({ ok: scrollToNote(message.noteId) });
        return false;

      default:
        return false;
    }
  }

  chrome.runtime.onMessage.addListener(onMessage);

  // ── Start, and start again when a single-page site changes paper ──────────

  function start() {
    identify();
    loadNotes();
  }

  let lastHref = location.href.split("#")[0];
  pollTimer = setInterval(() => {
    if (!alive()) return teardown();
    const href = location.href.split("#")[0];
    if (href === lastHref) return;
    lastHref = href;
    hideBubble();
    // Let the new page's text and meta tags arrive first.
    setTimeout(start, 800);
  }, 1000);

  function teardown() {
    listeners.abort();
    clearInterval(pollTimer);
    clearTimeout(selectionTimer);
    try {
      chrome.runtime.onMessage.removeListener(onMessage);
    } catch (_e) {
      // The extension is gone; so is the listener.
    }
    if (state.host) state.host.remove();
    state.host = null;
    state.pendingRange = null;
    if (globalThis.CSS && CSS.highlights) {
      CSS.highlights.delete(HIGHLIGHT);
      CSS.highlights.delete(HIGHLIGHT_ACTIVE);
    }
    if (globalThis.__m3hTeardown === teardown) globalThis.__m3hTeardown = null;
  }

  globalThis.__m3hTeardown = teardown;
  start();
})();
