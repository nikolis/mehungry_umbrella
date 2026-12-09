// Light / dark theme switching.
//
// The first paint is handled by the inline script in head.html.heex, which reads
// localStorage "mh-theme" (light | dark | system, default dark) and sets
// data-theme on <html>. This module handles changes after load:
//   - [data-theme-toggle] buttons flip between light and dark
//   - [data-theme-select] <select>/radio inputs set light | dark | system
//   - with "system", follows the OS setting live
// It uses document-level delegation, so it works in dead views, LiveViews and
// after LiveView patches without hooks. Tokens: assets/css/theme.css.

// The nutritionist workspace keeps its own choice, default light (worklist 3-B).
const WORKSPACE = /^\/nutritionist(\/|$)/.test(window.location.pathname)
const KEY = WORKSPACE ? "mh-theme-workspace" : "mh-theme"
// The nutritionists' public pages (directory, profiles, their articles) open
// light like the workspace they are made in (5-I); the rest of the site is dark.
// A visitor's own saved choice wins everywhere. Same rule as head.html.heex.
const PRO_PUBLIC = /^\/((en|el)\/)?nutritionists(\/|$)/
const defaultTheme = () =>
  WORKSPACE || PRO_PUBLIC.test(window.location.pathname) ? "light" : "dark"
const COLORS = { light: "#F4EEDD", dark: "#17140F" }
const root = document.documentElement
const media = window.matchMedia ? window.matchMedia("(prefers-color-scheme: light)") : null

function locked() {
  return root.hasAttribute("data-theme-locked")
}

function storedPref() {
  try {
    return localStorage.getItem(KEY)
  } catch (_e) {
    return null
  }
}

function readPref() {
  return storedPref() || defaultTheme()
}

function writePref(pref) {
  try {
    localStorage.setItem(KEY, pref)
  } catch (_e) {
    // Private mode / blocked storage: the choice still applies to this page.
  }
}

function resolve(pref) {
  if (pref === "system") return media && media.matches ? "light" : "dark"
  return pref === "light" ? "light" : "dark"
}

function apply(pref) {
  if (locked()) return
  const theme = resolve(pref)
  root.setAttribute("data-theme", theme)
  root.setAttribute("data-theme-pref", pref)
  const meta = document.getElementById("mh-theme-color")
  if (meta) meta.setAttribute("content", COLORS[theme])
  syncControls(pref, theme)
}

function syncControls(pref, theme) {
  document.querySelectorAll("[data-theme-toggle]").forEach((el) => {
    el.setAttribute("aria-pressed", theme === "light" ? "true" : "false")
  })
  document.querySelectorAll("[data-theme-select]").forEach((el) => {
    if (el.type === "radio") el.checked = el.value === pref
    else el.value = pref
  })
}

function syncDensity() {
  const compact = root.getAttribute("data-density") === "compact"
  document.querySelectorAll("[data-density-toggle]").forEach((el) => {
    el.setAttribute("aria-pressed", compact ? "true" : "false")
  })
}

export function setTheme(pref) {
  writePref(pref)
  apply(pref)
}

export function initTheme() {
  document.addEventListener("click", (e) => {
    const btn = e.target.closest("[data-theme-toggle]")
    if (!btn) return
    e.preventDefault()
    const next = root.getAttribute("data-theme") === "light" ? "dark" : "light"
    setTheme(next)
    btn.classList.remove("is-switching")
    // Restart the icon animation (reflow), then clear it.
    void btn.offsetWidth
    btn.classList.add("is-switching")
    setTimeout(() => btn.classList.remove("is-switching"), 400)
  })

  // Compact density in the workspace (worklist 3-B): "mh-density" = compact.
  document.addEventListener("click", (e) => {
    const btn = e.target.closest("[data-density-toggle]")
    if (!btn) return
    e.preventDefault()
    const compact = root.getAttribute("data-density") !== "compact"
    if (compact) root.setAttribute("data-density", "compact")
    else root.removeAttribute("data-density")
    try {
      localStorage.setItem("mh-density", compact ? "compact" : "comfortable")
    } catch (_e) {
      // Blocked storage: applies to this page only.
    }
    syncDensity()
  })

  document.addEventListener("change", (e) => {
    const el = e.target.closest("[data-theme-select]")
    if (el) setTheme(el.value)
  })

  if (media) {
    const onChange = () => {
      if (readPref() === "system") apply("system")
    }
    if (media.addEventListener) media.addEventListener("change", onChange)
    else if (media.addListener) media.addListener(onChange)
  }

  // Controls rendered by a LiveView after load need their state painted.
  window.addEventListener("phx:page-loading-stop", () => {
    // Live navigation in or out of the nutritionists' public pages: without a
    // saved choice, follow that page's default (the head script only runs on a
    // full load).
    if (!locked() && !storedPref() && root.getAttribute("data-theme-pref") !== defaultTheme()) {
      apply(defaultTheme())
    }
    if (!locked()) syncControls(readPref(), root.getAttribute("data-theme"))
    syncDensity()
  })
  syncControls(readPref(), root.getAttribute("data-theme"))
  syncDensity()
}
