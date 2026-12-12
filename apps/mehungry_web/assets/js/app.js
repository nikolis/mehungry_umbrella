import "phoenix_html"
import {
	Socket
} from "phoenix"
import {
	LiveSocket
} from "phoenix_live_view"
import jQuery from "jquery"
// The only global jQuery: Hooks.SelectComponent and Hooks.ImageSelect call $().
window.$ = window.jQuery = jQuery
import { fix_navigation_active } from './navigation.js';
import { Hooks } from './hooks.js'
import { Uploaders } from './uploaders.js'
import { initTheme } from './theme.js'
import { initConfirmDialog } from './confirm_dialog.js'
import { initPageLoading } from './page_loading.js'
import Alpine from 'alpinejs'

window.Alpine = Alpine
Alpine.start()
initTheme()
initConfirmDialog()
initPageLoading()

window.addEventListener("phx:js-exec", ({detail}) => {
  document.querySelectorAll(detail.to).forEach(el => {
      liveSocket.execJS(el, el.getAttribute(detail.attr))
  })
})

// Opens a server-provided URL (e.g. a presigned S3 download from the S3 browser)
// in a new tab. Pushed from LiveView via push_event(socket, "open_url", %{url:}).
window.addEventListener("phx:open_url", ({detail}) => {
  if (detail && detail.url) {
    window.open(detail.url, "_blank", "noopener")
  }
})

// Generic bridge for LiveView-driven GA4 custom events pushed via
// MehungryWeb.GoogleAnalytics.track/3. Consent Mode (set in head.html.heex)
// handles the pre-consent cookieless-ping downgrade automatically, so no
// consent check is needed here.
window.addEventListener("phx:ga_event", ({detail}) => {
  if (typeof gtag === "function" && detail && detail.name) {
    gtag('event', detail.name, detail.params || {})
  }
})

// Instant recipe-loading skeleton (shown the moment a feed card is clicked) so
// the user gets feedback while the server loads the recipe. Show/hide is
// centralized here so hiding can be triggered from several independent signals —
// the skeleton must NEVER get stuck on screen:
//   1. the real recipe modal mounting ("mehungry:recipe-loaded" from the
//      RecipeDetailTimer hook) — the deterministic "data is present" moment;
//   2. any navigation/patch settling (phx:page-loading-stop) — covers the
//      recipe-not-found redirect where the modal never mounts;
//   3. an absolute safety timeout — a backstop in case a click shows the
//      skeleton but no navigation follows (e.g. a no-op patch), which is what
//      caused it to hang permanently before.
let _recipeSkeletonTimeout = null

function hideRecipeSkeleton() {
  if (_recipeSkeletonTimeout) {
    clearTimeout(_recipeSkeletonTimeout)
    _recipeSkeletonTimeout = null
  }
  const el = document.getElementById("recipe-loading-skeleton")
  if (el) {
    // JS.show sets an inline display style; inline wins over the `hidden`
    // class, so clear it explicitly as well as re-adding the class.
    el.style.display = "none"
    el.classList.add("hidden")
  }
}

function showRecipeSkeleton() {
  const el = document.getElementById("recipe-loading-skeleton")
  if (!el) return
  el.classList.remove("hidden")
  el.style.display = ""
  if (_recipeSkeletonTimeout) clearTimeout(_recipeSkeletonTimeout)
  _recipeSkeletonTimeout = setTimeout(hideRecipeSkeleton, 12000)
}

window.addEventListener("mehungry:recipe-open", showRecipeSkeleton)
window.addEventListener("mehungry:recipe-loaded", hideRecipeSkeleton)

// GA's automatic page_view only fires once, on the very first script load —
// this app is a LiveView SPA, so subsequent in-app navigation needs a manual
// page_view per navigation. `send_page_view: false` is set in head.html.heex
// so this is the only page_view source (initial load included).
window.addEventListener("phx:page-loading-stop", (e) => {
  hideRecipeSkeleton()

  if (typeof gtag === "function" && (!e.detail || e.detail.kind !== "error")) {
    gtag('event', 'page_view', {
      page_location: window.location.href,
      page_path: window.location.pathname + window.location.search,
      page_title: document.title
    })
  }
})



var dirty_bit = document.getElementById('page_is_dirty');

function mark_page_dirty() {
	if (dirty_bit) {
		dirty_bit.value = '1';
	}
}

mark_page_dirty();


let csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")

// Per-tab visit token for anonymous, consent-independent session metrics
// (Mehungry.Meta.SessionAggregator). sessionStorage survives in-tab navigation
// and soft reconnects, and dies on tab close — so one tab = one visit.
let visitToken = sessionStorage.getItem("mh_visit")
if (!visitToken) {
  visitToken = (window.crypto && crypto.randomUUID)
    ? crypto.randomUUID()
    : `${Date.now()}-${Math.random().toString(36).slice(2)}`
  sessionStorage.setItem("mh_visit", visitToken)
}

//LiveSocket Creation
let liveSocket = new LiveSocket("/live", Socket, {
	hooks: Hooks,
	uploaders: Uploaders,
  dom: {
    onBeforeElUpdated(from, to) {
      // Preserve Alpine v3 component state across LiveView DOM patches.
      // (Alpine v3 marks managed elements with `_x_dataStack`, not the v2
      // `__x`; without this, patches reset Alpine state and re-strip the
      // x-cloak/display:none that keeps menus like the week-options
      // dropdown hidden, so they flash open by default.)
      if (from._x_dataStack) {
        window.Alpine.clone(from, to)
      }
    }
  },
	params: {
		_csrf_token: csrfToken,
    visit_token: visitToken,
    // The browser's IANA zone, so client-facing pages can show times on the
    // viewer's own clock (MyNutritionistLive, 8-A).
    timezone: (() => {
      try { return Intl.DateTimeFormat().resolvedOptions().timeZone } catch (_e) { return null }
    })(),
    viewport: {
      width: window.screen.width,
      height: window.screen.height
    }
	}
})


//Use the liveSocket to create navigation bar highlighting using 
//naviagation modules functions 
var currentLocationProxy = new Proxy(liveSocket, {
	set: function(target, key, value) {
		if (key == "href") {
			fix_navigation_active()
		}
		target[key] = value;
		return true;
	}
});



currentLocationProxy.connect()

// connect if there are any LiveViews on the page
//liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = currentLocationProxy;
