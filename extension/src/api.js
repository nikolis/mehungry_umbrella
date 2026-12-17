// The extension's client for the m3hungry server (`/api/v1/extension`, API spec
// §22) and the connect flow. Loaded by the service worker (importScripts) and
// the side panel (<script>): both are extension pages, so with the server in
// host_permissions their requests are not subject to CORS. Content scripts
// never call the server themselves — they ask the service worker.
(function () {
  const M3H = (globalThis.M3H = globalThis.M3H || {});

  const DEFAULT_BASE = "https://www.m3hungry.com";

  async function base() {
    const { api_base } = await chrome.storage.local.get("api_base");
    return (api_base || DEFAULT_BASE).replace(/\/+$/, "");
  }

  async function session() {
    const { token, user } = await chrome.storage.local.get(["token", "user"]);
    return token ? { token, user: user || null } : null;
  }

  async function clearSession() {
    await chrome.storage.local.remove(["token", "user"]);
  }

  class ApiError extends Error {
    constructor(status, detail) {
      super(detail || "Request failed (" + status + ")");
      this.status = status;
    }
  }

  // status 0 = the server could not be reached; 401 = not connected (any more).
  async function request(method, path, body, { auth = true } = {}) {
    const headers = { accept: "application/json" };
    if (body !== undefined) headers["content-type"] = "application/json";

    if (auth) {
      const current = await session();
      if (!current) throw new ApiError(401, "Not connected");
      headers.authorization = "Bearer " + current.token;
    }

    let response;
    try {
      response = await fetch((await base()) + "/api/v1/extension" + path, {
        method,
        headers,
        body: body === undefined ? undefined : JSON.stringify(body),
        credentials: "omit",
      });
    } catch (_e) {
      throw new ApiError(0, "The server could not be reached");
    }

    if (response.status === 204) return null;

    let json = null;
    try {
      json = await response.json();
    } catch (_e) {
      // A non-JSON body (a proxy error page): fall through to the status.
    }

    if (!response.ok) {
      if (response.status === 401 && auth) await clearSession();
      throw new ApiError(response.status, json && json.errors && json.errors.detail);
    }

    return json ? json.data : null;
  }

  function query(ids) {
    const params = new URLSearchParams();
    for (const key of ["pmid", "pmcid", "doi"]) if (ids && ids[key]) params.set(key, ids[key]);
    return params.toString();
  }

  // ── Connect (authorization code + PKCE through the website) ────────────────

  function base64url(bytes) {
    let binary = "";
    for (const b of bytes) binary += String.fromCharCode(b);
    return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  }

  async function connect() {
    const verifier = base64url(crypto.getRandomValues(new Uint8Array(48)));
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier));
    const challenge = base64url(new Uint8Array(digest));
    const state = base64url(crypto.getRandomValues(new Uint8Array(16)));

    const params = new URLSearchParams({
      redirect_uri: chrome.identity.getRedirectURL("cb"),
      code_challenge: challenge,
      state,
    });

    // Opens the website in the person's own browser profile: whoever is logged
    // in there agrees on the page, and Chrome hands the redirect back to us.
    const returned = await chrome.identity.launchWebAuthFlow({
      url: (await base()) + "/extension/connect?" + params.toString(),
      interactive: true,
    });

    const result = new URL(returned).searchParams;
    if (result.get("state") !== state || !result.get("code")) throw new ApiError(401, "Connect was not completed");

    const data = await request("POST", "/token", { code: result.get("code"), code_verifier: verifier }, { auth: false });
    await chrome.storage.local.set({ token: data.token, user: data.user });
    return data.user;
  }

  async function disconnect() {
    try {
      await request("DELETE", "/token");
    } catch (_e) {
      // Already gone on the server, or offline: forget it here all the same.
    }
    await clearSession();
  }

  M3H.api = {
    DEFAULT_BASE,
    ApiError,
    base,
    session,
    connect,
    disconnect,
    me: () => request("GET", "/me"),
    lookup: (ids) => request("GET", "/papers/lookup?" + query(ids)),
    createNote: (payload) => request("POST", "/notes", payload),
    updateNote: (id, body) => request("PATCH", "/notes/" + encodeURIComponent(id), { body }),
    deleteNote: (id) => request("DELETE", "/notes/" + encodeURIComponent(id)),
    savePaper: (ids) => request("PUT", "/papers/saved", { paper: ids }),
    unsavePaper: (studyId) => request("DELETE", "/papers/" + encodeURIComponent(studyId) + "/saved"),
  };
})();
