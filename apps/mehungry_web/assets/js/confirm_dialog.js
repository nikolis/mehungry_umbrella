// The workspace confirm dialog (worklist 3-B), in place of the browser's
// native confirm() for every `data-confirm` control.
//
// A window capture-phase click listener runs before phoenix_html (which would
// call window.confirm) and before LiveView's phx-click. It stops the click,
// opens <dialog id="confirm-dialog"> (rendered once by the nutritionist layout,
// `<.confirm_dialog />`) with the message and a red button named after the
// control itself ("Delete", "Remove", "Cancel appointment"…), and on confirm
// replays the click with data-confirm removed. Pages without the dialog keep
// the native behaviour.

function verbFor(el) {
  const own = (el.getAttribute("data-confirm-verb") || el.textContent || "").trim()
  return own.replace(/\s+/g, " ") || (el.getAttribute("aria-label") || "").trim()
}

export function initConfirmDialog() {
  // The dialog's two buttons (plain buttons, not a form, so the page keeps a
  // single <form> for its own content).
  document.addEventListener("click", (e) => {
    const dialog = document.getElementById("confirm-dialog")
    if (!dialog || !dialog.open) return
    if (e.target.closest("[data-confirm-ok]")) dialog.close("ok")
    else if (e.target.closest("[data-confirm-cancel]")) dialog.close("cancel")
  })

  window.addEventListener(
    "click",
    (e) => {
      const dialog = document.getElementById("confirm-dialog")
      if (!dialog || typeof dialog.showModal !== "function") return
      const el = e.target && e.target.closest && e.target.closest("[data-confirm]")
      if (!el || dialog.contains(el)) return

      e.preventDefault()
      e.stopImmediatePropagation()

      dialog.querySelector("[data-confirm-message]").textContent = el.getAttribute("data-confirm")
      const ok = dialog.querySelector("[data-confirm-ok]")
      const verb = verbFor(el)
      ok.textContent = verb || ok.getAttribute("data-default-label")

      dialog.onclose = () => {
        if (dialog.returnValue !== "ok" || !el.isConnected) return
        const message = el.getAttribute("data-confirm")
        el.removeAttribute("data-confirm")
        try {
          el.click()
        } finally {
          if (el.isConnected) el.setAttribute("data-confirm", message)
        }
      }
      dialog.returnValue = ""
      dialog.showModal()
      dialog.querySelector("[data-confirm-cancel]").focus()
    },
    true
  )
}
