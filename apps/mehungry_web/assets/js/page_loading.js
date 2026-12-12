// Top-of-window progress bar for LiveView navigation and patches (the app had
// no feedback at all while a patch — e.g. the nutritionist Plan's week ‹ › —
// waited on the server). Styled in css/loader.css (#mh-progress).
//
// Shown only when a load lasts longer than SHOW_AFTER_MS, so fast patches
// don't flash; it creeps towards 90% while waiting and completes on stop.
// Any stop ends it, and a cap stops the creeping, so it can never hang moving.

const SHOW_AFTER_MS = 120
const CREEP_EVERY_MS = 200
const CREEP_CAP_MS = 20000

export function initPageLoading() {
  const bar = document.createElement("div")
  bar.id = "mh-progress"
  bar.setAttribute("aria-hidden", "true")
  document.body.appendChild(bar)

  let showTimer = null
  let creepTimer = null
  let capTimer = null
  let hideTimer = null
  let value = 0
  let active = false

  const set = (v) => {
    value = v
    bar.style.transform = `scaleX(${v})`
  }

  const clearTimers = () => {
    clearTimeout(showTimer)
    clearInterval(creepTimer)
    clearTimeout(capTimer)
    clearTimeout(hideTimer)
  }

  const show = () => {
    active = true
    bar.classList.add("is-active")
    set(0.1)
    creepTimer = setInterval(() => set(value + (0.9 - value) * 0.1), CREEP_EVERY_MS)
    capTimer = setTimeout(() => clearInterval(creepTimer), CREEP_CAP_MS)
  }

  window.addEventListener("phx:page-loading-start", () => {
    if (active) return
    clearTimers()
    showTimer = setTimeout(show, SHOW_AFTER_MS)
  })

  window.addEventListener("phx:page-loading-stop", () => {
    clearTimers()
    if (!active) return
    active = false
    set(1)
    hideTimer = setTimeout(() => {
      bar.classList.remove("is-active")
      hideTimer = setTimeout(() => set(0), 300)
    }, 200)
  })
}
