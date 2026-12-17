// Service worker. Three jobs:
//   1. the toolbar button: open the side panel and, on a page the extension does
//      not run on by itself (a journal's site), start it there for this visit;
//   2. answer the page script's server questions (it may not call the server);
//   3. carry "Add note" from the page to the side panel.
importScripts("identify.js", "api.js");

const CONTENT_FILES = ["src/identify.js", "src/anchor.js", "src/content.js"];

const BUILT_IN = [
  "https://pubmed.ncbi.nlm.nih.gov/*",
  "https://pmc.ncbi.nlm.nih.gov/*",
  "https://www.ncbi.nlm.nih.gov/pmc/*",
  "https://europepmc.org/*",
];
const MENU_ID = "m3h-add-note";

chrome.runtime.onInstalled.addListener(async () => {
  // We open the panel ourselves (below), so the click also reaches onClicked.
  chrome.sidePanel.setPanelBehavior({ openPanelOnActionClick: false }).catch(() => {});

  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({
      id: MENU_ID,
      title: chrome.i18n.getMessage("menuAddNote"),
      contexts: ["selection"],
    });
  });

  // Papers that were already open when the extension was installed or updated:
  // start the page script there too, so nobody has to reload the page first.
  const tabs = await chrome.tabs.query({ url: BUILT_IN }).catch(() => []);
  for (const tab of tabs) ensureInjected(tab.id);
});

// ── Journal sites the person allowed ────────────────────────────────────────
// One registered page script for every site Chrome has granted beyond the
// built-in ones ("Only this site" / "All journal sites" in the side panel).
// Rebuilt from the granted permissions whenever they change and at start-up,
// because registered scripts do not survive an update of the extension.
const NEVER = [...BUILT_IN, "https://*.m3hungry.com/*", "https://localhost/*", "https://127.0.0.1/*"];

async function syncGrantedSites() {
  const { origins = [] } = await chrome.permissions.getAll();
  const matches = origins.filter(
    (origin) => origin.startsWith("https://") && !NEVER.includes(origin) && !/m3hungry\.com|localhost|127\.0\.0\.1/.test(origin)
  );

  try {
    await chrome.scripting.unregisterContentScripts({ ids: ["granted-sites"] });
  } catch (_e) {
    // Was not registered.
  }

  if (!matches.length) return;

  await chrome.scripting
    .registerContentScripts([
      { id: "granted-sites", matches, excludeMatches: NEVER, js: CONTENT_FILES, runAt: "document_idle" },
    ])
    .catch(() => {});
}

chrome.runtime.onStartup.addListener(syncGrantedSites);
chrome.runtime.onInstalled.addListener(syncGrantedSites);
chrome.permissions.onAdded.addListener(syncGrantedSites);
chrome.permissions.onRemoved.addListener(syncGrantedSites);

// Right-click on selected text → "Add note in m3hungry".
chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (info.menuItemId !== MENU_ID || !tab) return;
  // Open first: must happen straight from the click.
  chrome.sidePanel.open({ tabId: tab.id }).catch(() => {});
  ensureInjected(tab.id).then(async (ok) => {
    if (!ok) return;
    const reply = await chrome.tabs.sendMessage(tab.id, { type: "selection" }).catch(() => null);
    if (reply && reply.selection) await chrome.storage.session.set({ [pendingKey(tab.id)]: reply.selection });
    chrome.runtime.sendMessage({ type: "injected", tabId: tab.id }).catch(() => {});
  });
});

chrome.action.onClicked.addListener((tab) => {
  // Must be called straight from the click, before anything is awaited.
  chrome.sidePanel.open({ tabId: tab.id }).catch(() => {});
  // Tell the panel (it may have asked the page before the script was there).
  ensureInjected(tab.id).then((ok) => {
    if (ok) chrome.runtime.sendMessage({ type: "injected", tabId: tab.id }).catch(() => {});
  });
});

// Start the page script in a tab where it is not running yet. Works when the
// site is one of ours, was allowed with "Always on this site", or the toolbar
// button was just pressed on it (activeTab).
async function ensureInjected(tabId) {
  try {
    await chrome.tabs.sendMessage(tabId, { type: "ping" });
    return true;
  } catch (_e) {
    // Not running there.
  }

  try {
    await chrome.scripting.executeScript({ target: { tabId }, files: CONTENT_FILES });
    return true;
  } catch (_e) {
    return false; // chrome:// pages, the Web Store, a site we have no access to
  }
}

function pendingKey(tabId) {
  return "pending:" + tabId;
}

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!message || typeof message.type !== "string") return false;

  switch (message.type) {
    // Page script → the notes for the paper on this page (to mark them).
    case "lookup":
      M3H.api
        .lookup(message.ids)
        .then((data) => sendResponse({ ok: true, data }))
        .catch((error) => sendResponse({ ok: false, status: error.status || 0 }));
      return true;

    // Page script → "Add note" was pressed on a selection.
    case "compose": {
      const tabId = sender.tab && sender.tab.id;
      if (tabId == null) return false;
      // Open first: this handler still runs inside the page's click.
      chrome.sidePanel.open({ tabId }).catch(() => {});
      chrome.storage.session
        .set({ [pendingKey(tabId)]: message.selection })
        .then(() => chrome.runtime.sendMessage({ type: "pending", tabId }).catch(() => {}));
      return false;
    }

    // Side panel → start the page script in a tab (after "Always on this site").
    case "inject":
      ensureInjected(message.tabId).then((ok) => sendResponse({ ok }));
      return true;

    default:
      return false;
  }
});

chrome.tabs.onRemoved.addListener((tabId) => {
  chrome.storage.session.remove(pendingKey(tabId)).catch(() => {});
});
