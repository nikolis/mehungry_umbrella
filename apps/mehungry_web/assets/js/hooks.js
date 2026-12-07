let Hooks = {}

// Signals the first genuine user interaction to the server so the anonymous
// session aggregator (Mehungry.Meta.SessionAggregator) can tell a real visit
// from an idle/instant/bot load. Fires once, then detaches its listeners.
Hooks.VisitEngagement = {
  mounted() {
    const events = ["click", "keydown", "scroll", "touchstart", "pointerdown"]
    const opts = { once: true, passive: true, capture: true }
    const remove = () => events.forEach((e) => window.removeEventListener(e, fire, opts))
    const fire = () => {
      this.pushEvent("mh:visit_engaged", {})
      remove()
    }
    this._removeVisitListeners = remove
    events.forEach((e) => window.addEventListener(e, fire, opts))
  },
  destroyed() {
    if (this._removeVisitListeners) this._removeVisitListeners()
  }
}

// Keeps what a nutritionist types into a clinical form (visit notes, intake, a
// measurement) in this tab's sessionStorage. These forms only exist while a
// modal or edit mode is open; when the connection drops the LiveView remounts
// with them closed, so LiveView's own form recovery can't restore the typing.
// The next time the same form opens, the draft is put back and the notice
// element is shown. The server clears it on a successful save
// (MehungryWeb.DraftKeeper.clear/2 → window "phx:draft:clear").
//   data-draft-key     one form for one record, e.g. "visit:12:new"
//   data-draft-notice  id of a hidden element (phx-update="ignore") to reveal
const DRAFT_PREFIX = "mh-draft:"
const DRAFT_MAX_AGE_MS = 24 * 60 * 60 * 1000

const draftStore = {
  read(key) {
    try { return JSON.parse(window.sessionStorage.getItem(DRAFT_PREFIX + key)) } catch (_e) { return null }
  },
  write(key, values) {
    try { window.sessionStorage.setItem(DRAFT_PREFIX + key, JSON.stringify({ at: Date.now(), values })) } catch (_e) {}
  },
  remove(key) {
    try { window.sessionStorage.removeItem(DRAFT_PREFIX + key) } catch (_e) {}
  }
}

window.addEventListener("phx:draft:clear", (e) => {
  if (e.detail && e.detail.key) draftStore.remove(e.detail.key)
})

// A success flash hides itself after 5 s (worklist 3-A); errors stay until
// closed. Re-arms when the message changes on the same element.
Hooks.AutoDismissFlash = {
  mounted() { this.arm() },
  updated() { this.arm() },
  destroyed() { clearTimeout(this.timer) },
  arm() {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => {
      this.pushEvent("lv:clear-flash", { key: this.el.dataset.key })
    }, 5000)
  },
}

// Drag an appointment to another time or day (worklist Phase 4). The hook sits
// on the timeline; each column carries data-date, blocks carry data-appt-id.
// On drop the new start (the block's top edge, snapped to 15 minutes) goes to
// the server as "propose_move", which asks the nutritionist to confirm.
Hooks.DragReschedule = {
  mounted() {
    const startHour = parseInt(this.el.dataset.startHour || "6", 10)
    const hourPx = parseFloat(this.el.dataset.hourPx || "52")
    let dragging = null

    this.el.addEventListener("dragstart", (e) => {
      const block = e.target.closest && e.target.closest("[data-appt-id]")
      if (!block || block.getAttribute("draggable") !== "true") return
      const r = block.getBoundingClientRect()
      dragging = { id: block.dataset.apptId, grabY: e.clientY - r.top }
      e.dataTransfer.effectAllowed = "move"
      e.dataTransfer.setData("text/plain", block.dataset.apptId)
      block.classList.add("opacity-50")
    })
    this.el.addEventListener("dragend", (e) => {
      const block = e.target.closest && e.target.closest("[data-appt-id]")
      if (block) block.classList.remove("opacity-50")
    })
    this.el.addEventListener("dragover", (e) => {
      if (dragging && e.target.closest("[data-date]")) e.preventDefault()
    })
    this.el.addEventListener("drop", (e) => {
      const column = e.target.closest("[data-date]")
      if (!dragging || !column) return
      e.preventDefault()
      const top = e.clientY - column.getBoundingClientRect().top - dragging.grabY
      let minutes = startHour * 60 + Math.round(((top / hourPx) * 60) / 15) * 15
      minutes = Math.max(startHour * 60, Math.min(minutes, 23 * 60 + 45))
      const hh = String(Math.floor(minutes / 60)).padStart(2, "0")
      const mm = String(minutes % 60).padStart(2, "0")
      this.pushEvent("propose_move", { id: dragging.id, date: column.dataset.date, time: `${hh}:${mm}` })
      dragging = null
    })
  },
}

Hooks.DraftKeeper = {
  mounted() {
    this.key = this.el.dataset.draftKey
    if (!this.key) return
    this.initial = this.snapshot()
    this.restore()
    this.onInput = () => this.save()
    this.el.addEventListener("input", this.onInput)
    this.el.addEventListener("change", this.onInput)
  },
  destroyed() {
    if (!this.onInput) return
    this.el.removeEventListener("input", this.onInput)
    this.el.removeEventListener("change", this.onInput)
  },
  fields() {
    const skip = ["hidden", "submit", "button", "file", "reset"]
    return Array.from(this.el.elements).filter(
      (f) => f.name && !f.disabled && !skip.includes(f.type) && !f.name.startsWith("_")
    )
  },
  // Checkboxes and radios are keyed by name + value (several share a name).
  fieldKey(f) {
    return f.type === "checkbox" || f.type === "radio" ? `${f.name}\u0000${f.value}` : f.name
  },
  read(f) {
    if (f.type === "checkbox" || f.type === "radio") return f.checked
    if (f.multiple) return Array.from(f.selectedOptions).map((o) => o.value)
    return f.value
  },
  write(f, value) {
    if (f.type === "checkbox" || f.type === "radio") f.checked = !!value
    else if (f.multiple) Array.from(f.options).forEach((o) => { o.selected = value.includes(o.value) })
    else f.value = value
  },
  snapshot() {
    const values = {}
    this.fields().forEach((f) => { values[this.fieldKey(f)] = this.read(f) })
    return values
  },
  save() {
    const values = this.snapshot()
    // Nothing changed from what the form opened with: no draft to keep.
    if (JSON.stringify(values) === JSON.stringify(this.initial)) draftStore.remove(this.key)
    else draftStore.write(this.key, values)
  },
  restore() {
    const draft = draftStore.read(this.key)
    if (!draft || !draft.values) return
    if (Date.now() - (draft.at || 0) > DRAFT_MAX_AGE_MS) return draftStore.remove(this.key)

    let changed = null
    this.fields().forEach((f) => {
      const k = this.fieldKey(f)
      if (!(k in draft.values)) return
      if (JSON.stringify(this.read(f)) === JSON.stringify(draft.values[k])) return
      this.write(f, draft.values[k])
      changed = changed || f
    })
    if (!changed) return

    // Let LiveView see the restored values (phx-change), then tell the person.
    changed.dispatchEvent(new Event("input", { bubbles: true }))
    const notice = this.el.dataset.draftNotice && document.getElementById(this.el.dataset.draftNotice)
    if (notice) notice.classList.remove("hidden")
  }
}

// Timezone <select> on the nutritionist profile editor: while nothing is chosen
// yet, pre-select the browser's IANA zone and tell LiveView, so a new profile is
// saved with the right zone instead of silently falling back to UTC. When the
// browser's zone can't be read, `data-fallback-zone` (Europe/Athens for Greek)
// is used. A saved value is never replaced.
Hooks.TimezoneDefault = {
  mounted() {
    if (this.el.value) return
    const known = (z) => z && Array.from(this.el.options).some((o) => o.value === z)
    let zone
    try {
      zone = Intl.DateTimeFormat().resolvedOptions().timeZone
    } catch (_e) {
      zone = null
    }
    if (!known(zone)) zone = this.el.dataset.fallbackZone
    if (!known(zone)) return
    this.el.value = zone
    this.el.dispatchEvent(new Event("change", { bubbles: true }))
  }
}

// Landing page (/welcome) scroll motion — progressive enhancement over a page
// that is complete without JS (see MehungryWeb.LandingLive + css/landing.css).
//   [data-reveal]        → gets `is-in` once when it scrolls into view
//   [data-track="pin"]   → `--p` = progress through the section (0..1); the
//                          step under it ([data-step]) gets `is-active`, it and
//                          the ones before it get `is-lit`
//   [data-track="words"] → `--p` = progress of the section across the viewport
Hooks.LandingScroll = {
  mounted() {
    const root = this.el
    this.reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches
    // What is already on screen stays put: mark it revealed before the reveal
    // styles switch on, so nothing blinks out and fades back in.
    const reveals = Array.from(root.querySelectorAll("[data-reveal]"))
    reveals.forEach((el) => {
      const r = el.getBoundingClientRect()
      if (r.top < window.innerHeight && r.bottom > 0) el.classList.add("is-in")
    })
    root.classList.add("lp-enhanced")
    if (this.reduced) root.classList.add("lp-reduced")

    this.io = new IntersectionObserver((entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add("is-in")
          this.io.unobserve(entry.target)
        }
      })
    }, { rootMargin: "0px 0px -10% 0px", threshold: 0.12 })
    reveals.filter((el) => !el.classList.contains("is-in")).forEach((el) => this.io.observe(el))

    // Pinned slider: when keyboard focus enters a slide that is not the one on
    // screen, scroll to that slide's step so the focused control is visible.
    this.onFocusIn = (event) => {
      const slide = event.target.closest(".lp-slide")
      const track = slide && slide.closest("[data-track='pin']")
      if (!track || slide.classList.contains("is-active")) return
      if (getComputedStyle(slide).position !== "absolute") return
      const count = parseInt(track.dataset.steps || "0", 10)
      const step = parseInt(slide.dataset.step, 10)
      if (!count || Number.isNaN(step)) return
      const r = track.getBoundingClientRect()
      const span = Math.max(1, r.height - window.innerHeight)
      window.scrollTo({ top: r.top + window.scrollY + ((step + 0.5) / count) * span, behavior: "auto" })
    }
    root.addEventListener("focusin", this.onFocusIn)

    // Phone/tablet menu (<details>): Escape or a tap outside closes it.
    const menu = root.querySelector("#landing-menu")
    this.onMenuKey = (event) => {
      if (event.key !== "Escape" || !menu || !menu.open) return
      menu.open = false
      const summary = menu.querySelector("summary")
      if (summary) summary.focus()
    }
    this.onMenuOutside = (event) => {
      if (menu && menu.open && !menu.contains(event.target)) menu.open = false
    }
    document.addEventListener("keydown", this.onMenuKey)
    document.addEventListener("click", this.onMenuOutside)

    this.tracks = Array.from(root.querySelectorAll("[data-track]")).map((el) => ({
      el,
      mode: el.dataset.track,
      steps: Array.from(el.querySelectorAll("[data-step]")),
      count: parseInt(el.dataset.steps || "0", 10),
      active: -1
    }))

    this.onScroll = () => {
      if (this.frame) return
      this.frame = requestAnimationFrame(() => {
        this.frame = null
        this.update()
      })
    }
    window.addEventListener("scroll", this.onScroll, { passive: true })
    window.addEventListener("resize", this.onScroll)
    this.update()
  },

  update() {
    const vh = window.innerHeight
    const clamp = (n) => Math.min(1, Math.max(0, n))

    this.tracks.forEach((track) => {
      const r = track.el.getBoundingClientRect()
      if (r.bottom < -vh || r.top > 2 * vh) return

      if (track.mode === "words") {
        // 0 as the heading enters the bottom of the screen, 1 by mid-screen.
        track.el.style.setProperty("--p", clamp((vh - r.top) / (vh * 0.55 + r.height * 0.45)).toFixed(3))
        return
      }

      const p = clamp(-r.top / Math.max(1, r.height - vh))
      track.el.style.setProperty("--p", p.toFixed(3))
      const active = Math.min(track.count - 1, Math.floor(p * track.count))
      if (active === track.active) return
      track.active = active
      track.steps.forEach((s) => {
        const i = parseInt(s.dataset.step, 10)
        s.classList.toggle("is-active", i === active)
        s.classList.toggle("is-lit", i <= active)
      })
    })
  },

  destroyed() {
    window.removeEventListener("scroll", this.onScroll)
    window.removeEventListener("resize", this.onScroll)
    this.el.removeEventListener("focusin", this.onFocusIn)
    document.removeEventListener("keydown", this.onMenuKey)
    document.removeEventListener("click", this.onMenuOutside)
    if (this.frame) cancelAnimationFrame(this.frame)
    if (this.io) this.io.disconnect()
  }
}

import "vega"
import "vega-lite"
import vegaEmbed from "vega-embed"

Hooks.ResponsiveChart = {
  mounted() {
    this.el._id = this.el.dataset.id
    const componentId = this.el.dataset.origin_id;
    const measure = () => {
      const width = this.el.offsetWidth

      this.pushEventTo(componentId, "resize", {
        width: width
      })
    }

    // initial measure (IMPORTANT for mobile)
    setTimeout(measure, 0)

    window.addEventListener("resize", measure)
  }
}


Hooks.VegaLite = {
  mounted() {
    const spec = JSON.parse(this.el.dataset.spec)
    vegaEmbed(this.el, spec).then(result => { this._view = result.view })

    this.handleResize = () => {
      const width = this.el.offsetWidth
      this.pushEvent("resize_chart", { width })
    }

    window.addEventListener("resize", this.handleResize)
    this.handleResize()
  },
  updated() {
    if (this._view) { this._view.finalize(); this._view = null }
    const spec = JSON.parse(this.el.dataset.spec)
    vegaEmbed(this.el, spec).then(result => { this._view = result.view })
  },
  destroyed() {
    window.removeEventListener("resize", this.handleResize)
    if (this._view) { this._view.finalize(); this._view = null }
  }
}


Hooks.RecipeDetailTimer = {
  mounted() {
    // The recipe detail content is now in the DOM — data is present, so tell
    // app.js to drop the instant loading skeleton. This is the deterministic
    // hide signal (page-loading-stop and the safety timeout are backstops).
    window.dispatchEvent(new CustomEvent('mehungry:recipe-loaded'))
  }
}

// "Get the Android app" strip (live layout, logged-in users only). Rendered
// hidden; shown only in an Android browser, never on a return trip from the
// app itself (?booking= / ?src=app), and not again for 90 days once the person
// closes it or taps through to the store.
Hooks.AndroidAppBanner = {
  mounted() {
    const KEY = "mh:android_app_banner_dismissed_at";
    const TTL_MS = 90 * 24 * 60 * 60 * 1000;

    if (!/Android/i.test(navigator.userAgent)) return;

    const params = new URLSearchParams(window.location.search);
    if (params.has("booking") || params.get("src") === "app") return;

    let dismissedAt = 0;
    try {
      dismissedAt = parseInt(localStorage.getItem(KEY) || "0", 10) || 0;
    } catch (_e) {}
    if (Date.now() - dismissedAt < TTL_MS) return;

    const dismiss = () => {
      try {
        localStorage.setItem(KEY, String(Date.now()));
      } catch (_e) {}
      this.el.classList.add("hidden");
    };

    this.el.querySelectorAll("[data-dismiss]").forEach((el) => {
      el.addEventListener("click", dismiss);
    });
    this.el.classList.remove("hidden");
  },
}

// Copy to the clipboard: `data-to` (a selector whose value is copied) or
// `data-text` (the literal text). `data-copied-label` is the localized
// "Copied!" (worklist 3-B: one copy pattern, `<.copy_button>`).
Hooks.Copy = {
  mounted() {
    const showFeedback = () => {
      const span = this.el.querySelector("span") || this.el;
      const prev = span.textContent;
      span.textContent = this.el.dataset.copiedLabel || "Copied!";
      setTimeout(() => { span.textContent = prev; }, 2000);
    };
    this.el.addEventListener("click", (ev) => {
      ev.preventDefault();
      const { to, text: literal } = this.el.dataset;
      if (literal !== undefined) {
        navigator.clipboard.writeText(literal).then(showFeedback).catch(() => {});
        return;
      }
      const target = document.querySelector(to);
      if (!target) return;
      const text = target.value;
      navigator.clipboard.writeText(text)
        .then(showFeedback)
        .catch(() => {
          // last-resort fallback for HTTP or old browsers
          target.removeAttribute("readonly");
          target.select();
          document.execCommand("copy");
          target.setAttribute("readonly", "");
          showFeedback();
        });
    });
  },
}

Hooks.WebShare = {
  mounted() {
    // Labels come from the server (data-*-label) so they are localized; the
    // English literals are only the fallback for buttons that don't pass them.
    const copyLabel = this.el.dataset.copyLabel || "Copy Link";
    const copiedLabel = this.el.dataset.copiedLabel || "Copied!";
    const sharedLabel = this.el.dataset.sharedLabel || "Shared!";
    if (!navigator.share) {
      const span = this.el.querySelector("span");
      if (span) span.textContent = copyLabel;
    }
    this.el.addEventListener("click", (ev) => {
      ev.preventDefault();
      ev.stopPropagation();
      const url = this.el.dataset.url;
      const title = this.el.dataset.title || "Check out this recipe on Mehungry";
      // Optional long-form body (e.g. a text-only plan caption). When present it
      // rides along in the native share sheet, and is what we copy on fallback.
      const text = this.el.dataset.text;
      const btn = this.el;
      const originalText = btn.querySelector("span") ? btn.querySelector("span").textContent : btn.textContent.trim();

      const showFeedback = (msg) => {
        const span = btn.querySelector("span") || btn;
        const prev = span.textContent;
        span.textContent = msg;
        setTimeout(() => { span.textContent = prev; }, 2000);
      };

      // When a body is supplied, copying it (not just the URL) preserves the
      // whole post on platforms without a native share sheet.
      const clipboardText = text ? (url ? `${text}\n${url}` : text) : url;

      if (navigator.share) {
        const payload = text ? { title, text, url } : { title, url };
        navigator.share(payload)
          .then(() => showFeedback(sharedLabel))
          .catch((err) => { if (err.name !== "AbortError") console.error("Share failed", err); });
      } else {
        navigator.clipboard.writeText(clipboardText)
          .then(() => showFeedback(copiedLabel))
          .catch(() => {
            // last-resort fallback for HTTP or old browsers
            const ta = document.createElement("textarea");
            ta.value = clipboardText;
            ta.style.position = "fixed";
            ta.style.opacity = "0";
            document.body.appendChild(ta);
            ta.select();
            document.execCommand("copy");
            document.body.removeChild(ta);
            showFeedback(copiedLabel);
          });
      }
    });
  },
}

Hooks.FocusHook = {
  mounted() {
  }
}

Hooks.ViewportResizeHooks = {

  mounted () {
    // Direct push of current window size to properly update view
    this.pushResizeEvent()
    resizeHandler = _.debounce(() => {
      this.pushResizeEvent()
    }, 100)
    window.addEventListener('resize', resizeHandler)
  },

  pushResizeEvent () {
    console.log("Hereerereerer")
    console.log(window.screen.width)
    console.log(window)
    this.pushEvent('viewport_resize', {
      width: window.screen.width,
      height: window.screen.height
    })
  },

  turbolinksDisconnected () {
    window.removeEventListener('resize', resizeHandler)
  }
}
Hooks.SelectComponentList = {
  mounted() {
    setTimeout(() => {
    console.log(this.el.scrollIntoView({block: "center", behavior: "smooth"}));
}, 200);
  },
  updated() {
    console.log("updated:")
    this.el.scrollIntoView({block: "center", behavior: "smooth"});  
  },
}

Hooks.ScrolledIntoEndOfScreen = {
  mounted() {
    setTimeout(() => {
    console.log(this.el.scrollIntoView({block: "end", behavior: "smooth"}));
}, 200);
  },
  updated() {
    console.log("updated:")
    this.el.scrollIntoView({block: "end", behavior: "smooth"});  
  },
}


Hooks.SelectComponent = {
  // Keeps the keyboard-highlighted option (data-active) in view.
  updated() {
    const active = this.el.querySelector('[role="option"][data-active="true"]')
    if (active) active.scrollIntoView({block: "nearest"})
  },
  mounted() {
    // Enter/arrows in the search box drive the option list (handled on keyup
    // by the component). Without this, Enter would submit the surrounding form
    // and the arrows would move the caret.
    this.el.addEventListener("keydown", (e) => {
      if (!e.target.matches('input[type="text"]')) return
      if (e.key === "Enter" || e.key === "ArrowDown" || e.key === "ArrowUp") e.preventDefault()
    })
    this.ref = this.el;
    const refAt = this.ref.getAttribute("data-reference-id")

    const originalID = this.el.id
    const referenceIndex = this.ref.getAttribute("data-reference-index")

    var event_listener;
    if (referenceIndex) {
      event_listener = "phx:selected_id"+ referenceIndex + refAt
    }
    else {
      event_listener = "phx:selected_id"+ refAt
    }
    window.addEventListener(event_listener, (e) => {
      console.log("Event Listener")
      let el = document.getElementById(originalID)
      for (const child of this.el.children) {
        if(child.id !=null && child.id.includes(refAt)){
            if(child.tagName == "INPUT"){
              
              child.value = e.detail.id
      			  $("#" + child.id).val(e.detail.id).change()
              var ret = child.dispatchEvent(new Event("input", {
                  bubbles: true,
                  cancelable: false,
                  detail: {id: e.detail.id},
              }));
            }
        }
      }
    });
  }
}
// In your app.js or hooks file
Hooks.SelectComponentDeep = {
  mounted() {
    // Store component ID for reference
    this.componentId = this.el.id
    
    // Handle selection events to update hidden input
    this.handleEvent("select_item_selected", ({id, input_key, component_id}) => {
      // Only process if it's for this component
      if (component_id !== this.componentId) return
      
      const hiddenInput = this.el.querySelector(`input[name$="[${input_key}]"]`)
      if (hiddenInput) {
        hiddenInput.value = id
        hiddenInput.dispatchEvent(new Event("change", { bubbles: true }))
      }
    })

    this.handleEvent("selection_cleared", ({input_key, component_id}) => {
      // Only process if it's for this component
      if (component_id !== this.componentId) return
      
      const hiddenInput = this.el.querySelector(`input[name$="[${input_key}]"]`)
      if (hiddenInput) {
        hiddenInput.value = ""
        hiddenInput.dispatchEvent(new Event("change", { bubbles: true }))
      }
    })
  }
}



//The clickable area falls within  the drop zone which creates problems to the click to upload functionality which is why This triggered is used to propagate the click to the apropriate ellement  
Hooks.ImageSelect = {
	mounted() {
		$('#lab1').click(function() {
			var idd = $('#lab1').attr('for')
			$("#" + idd).trigger("click")
		});
	}
}


function swap_ingredients() {
	if ( document.getElementById("flip_card").classList.contains('flip_card_turned') ) {
  		document.getElementById("flip_card").classList.remove('flip_card_turned');
	} else {
  		document.getElementById("flip_card").classList.add('flip_card_turned');
	}

}
Hooks.SwapElement = {
	mounted() {
		document.getElementById("button_swap_ingredients").onclick = function() {swap_ingredients()};
	}
}


let scrollAt = () => {
	let scrollTop = document.documentElement.scrollTop || document.body.scrollTop
	let scrollHeight = document.documentElement.scrollHeight || document.body.scrollHeight
	let clientHeight = document.documentElement.clientHeight

	return scrollTop / (scrollHeight - clientHeight) * 100
}



Hooks.InfiniteScroll = {
	page() {
		return this.el.dataset.page
	},
	mounted() {
		this.pending = this.page()
		window.addEventListener("scroll", e => {
			if (this.pending == this.page() && scrollAt() > 84) {
				this.pending = Number(this.page()) + Number(1)
				this.pushEvent("load-more", {})
			}
		})
	},
	reconnected() {
		this.pending = this.page()
	},
	updated() {
		this.pending = this.page()
	}
}
/*
Hooks.AccordionHook = {
	page() {
	},
	mounted() {
		const accordion = document.querySelector(".accordion");
    console.log(accordion.id);

    accordion.addEventListener("click", (e) => {
  const activePanel = e.target.closest(".accordion-panel");
  if (!activePanel) return;
  toggleAccordion(activePanel);
  e.stopPropagation();
});

function toggleAccordion(panelToActivate) {
  const activeButton = panelToActivate.querySelector("button");
  const activePanel = panelToActivate.querySelector(".accordion-content");
  const activePanelIsOpened = activeButton.getAttribute("aria-expanded");
  console.log(activePanelIsOpened)
  console.log("adfs")
  if (activePanelIsOpened === true || activePanelIsOpened === "true") {
    console.log("Got in here")
    panelToActivate
      .querySelector("button")
      .setAttribute("aria-expanded", false);

    panelToActivate
      .querySelector(".accordion-content")
      .setAttribute("aria-hidden", true);
  } else {
    console.log("Got in here through")
    panelToActivate.querySelector("button").setAttribute("aria-expanded", true);
    panelToActivate
      .querySelector(".accordion-content")
      .setAttribute("aria-hidden", false);
  }
}

	},
	reconnected() {
	},
	updated() {
	}
}
*/
Hooks.GoogleLoginHook = {
	mounted() {
		console.log("Mounter")
	}

}


import flatpicker from "flatpickr";


Hooks.DatePicker = {

	updated() {
		console.log("Update")
		console.log(this.picker.open())
	},
	mounted()
	{
		// Local midnight for the picked day as a naive ISO string. `toISOString()`
		// would convert to UTC first, so for a user east of UTC (e.g. Greece,
		// UTC+2/+3) the selected day would be shifted back by one, pulling the
		// basket's meal-range query onto the wrong days. The server parses this
		// with `NaiveDateTime.from_iso8601!/1`, which ignores any offset anyway.
		const toNaive = (d) => {
			const pad = (n) => String(n).padStart(2, '0')
			return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate()) + "T00:00:00"
		}
		const setDate = (el, d) => {
			el.value = toNaive(d)
			el.dispatchEvent(new Event('input', { view: window, bubbles: true, cancelable: true }))
		}

		this.picker = flatpickr("#container", {appendTo: this.el, static: false, inline: true, wrap: false, clickOpens: true, mode: 'range', onChange: (e) =>
		{
			var end = document.getElementById('shopping_basket_end_dt')
			var st = document.getElementById('shopping_basket_start_dt');

			if(e[0]) {
				setDate(st, e[0])
			}

			if(e[1]) {
				setDate(end, e[1])
			}
		}
       })
	this.picker.open()
   }
	
}


import 'tui-date-picker/dist/tui-date-picker.css';
import 'tui-time-picker/dist/tui-time-picker.css';

function formatTime(time) {
  const hours = `${time.getHours()}`.padStart(2, '0');
  const minutes = `${time.getMinutes()}`.padStart(2, '0');

  return `${hours}:${minutes}`;
}

function get_default_view() {
	if(window.innerWidth > 700){
		return "week";
	} else {
		return "day";
	}
}

function for_calendar(meals, calendar) {

	var date = new Date();
	for (let i = 0; i < meals.length; i++) {
		let meal = meals[i];
		const startDt = Date.parse(meal.start)
		const endDT = Date.parse(meal.end)
		const newDate = startDt - (date.getTimezoneOffset() * 60 * 1000)
		const newDateAfter = endDT - (date.getTimezoneOffset() * 60 * 1000)
		const dt = new Date(newDate)
		const dta = new Date(newDateAfter)

		let colorText = "#004300";
		let colorBack = "#ffcc90";
		let lightColorBack = "#c8e6c9";

		calendar.createEvents([{
			id: meal.id,
			calendarId: 'cal1',
			title: meal.title + "(" + meal.sub_title + ")",
			start: dt,
			body: meal.sub_title,
			end: dta,
			location: 'Meeting Room A',
			attendees: ['A', 'B', 'C'],
			category: 'time',
			state: 'Busy',
			isReadOnly: false,
			color: colorText,
			backgroundColor: colorBack,
			customStyle: {
				fontStyle: 'italic',
				fontSize: '15px',
			},
		}, // EventObject
		]);
	}
  return calendar; 
}



function  mount_callendar(parent_view) {
		const Calendar = tui.Calendar;
		const container = document.getElementById('calendar');
		const options = {
			defaultView: get_default_view(),
			usageStatistics: false,
			isReadOnly: false,
			useFormPopup: false,
			useDetailPopup: false,
			  theme: {
   				 week: {
    				},
			  },
			week: {
				startDayOfWeek: 1,
				visibleScheduleCount: 14,
				showNowIndicator: false,
				scheduleView: true,
				hourStart: 6,
				hourEnd: 24,
				eventView: ['time'],
				taskView: false,
			},
			timezone: {
				zones: [{
					timezoneName: 'Europe/Athens',
					displayLabel: 'Athens',
				}, ],
			},
			calendars: [{
				id: 'cal1',
				name: 'Personal',
				backgroundColor: 'blue',
			}, ],
		};//options

		const calendar = new Calendar(container, options);
		const prevButton = document.getElementById('callendar_prev_button');
		prevButton.addEventListener('click', function(e) {
			calendar.prev();
    });

		const nextButton = document.getElementById('callendar_next_button');
		nextButton.addEventListener('click', function(e) {
			calendar.next();
    });

		window.addEventListener(`phx:create-meal`, (e) => {
			var start = e.detail.start
			var end = e.detail.end
      calendar.clear();
			calendar.createEvents([{
				id: 'event1',
				calendarId: 'cal1',
				title: 'Some Title',
				start: start,
				end: end,
			}, ]);

		})

		calendar.on('clickEvent', ({
			event
		}) => {
			parent_view.pushEvent("edit_modal", {
				id: event.id
			})
		});

		calendar.on('selectDateTime', ({
			start,
			end
		}) => {
			console.log("Click Event9")
			parent_view.pushEvent("initial_modal", {
				start: start,
				end: end
			})
		});

		calendar.on({
			'clickSchedule': function(e) {
				console.log('clickSchedule', e);
			},
			'beforeCreateSchedule': function(e) {
				console.log('beforeCreateSchedule', e);
				// open a creation popup (your custom popup)!!
			},
			'beforeCreateEvent': function(e) {
				console.log('beforeCreateEvent', e);
				// open a creation popup (your custom popup)!!
			},
			'beforeUpdateEvent': function(e) {
				console.log('beforeUpdateEvent', e);
				// open a creation popup (your custom popup)!!
			},
			'clickDayName': function(e) {
				console.log('clickDayName', e);
				// open a creation popup (your custom popup)!!
			},
			'clickEvent': function(e) {
				console.log('clickEvent', e);
				// open a creation popup (your custom popup)!!
			},
			'selectDateTime': function({
				start,
				end
			}) {
				console.log('selectDateTime', start);
				console.log('selectDateTimeEnd', end)
				// open a creation popup (your custom popup)!!
			},

			'beforeUpdateSchedule': function(e) {
				console.log('beforeUpdateSchedule', e);
				e.schedule.start = e.start;
				e.schedule.end = e.end;
				cal.updateSchedule(e.schedule.id, e.schedule.calendarId, e.schedule);
			},
			'beforeDeleteSchedule': function(e) {
				console.log('beforeDeleteSchedule', e);
				cal.deleteSchedule(e.schedule.id, e.schedule.calendarId);
			}
		});
		return calendar ;

}
		const options = {
			defaultView: "month",
			usageStatistics: false,
			isReadOnly: false,
			useFormPopup: false,
			useDetailPopup: false,
			  theme: {
				 month: {
					backgroundColor: 'white',
				 },
   				 week: {
    				},
			  },

			week: {
				startDayOfWeek: 1,
				visibleScheduleCount: 14,
				showNowIndicator: false,
				scheduleView: true,
				hourStart: 6,
				hourEnd: 12,
				eventView: ['time'],
				taskView: false,
			},
			timezone: {
				zones: [{
					timezoneName: 'Europe/Athens',
					displayLabel: 'Athens',
				}, ],
			},
			calendars: [{
				id: 'cal2',
				name: 'Personal',
				backgroundColor: 'blue',
			}, ],
		};

Hooks.HiddenCalendar = {

	mounted() {
		const toggle_button = document.getElementById('button_hidde_calendar');
		toggle_button.addEventListener("click", () => {
	        	this.para = document.getElementById("calendar_controlls");
			this.para.classList.toggle("calendar_controlls_open")
		});

	  this.origin_callendar = mount_callendar(this);
    console.log(this.origin_callendar)
    console.log("This origin callendar ");
		mounted_func(this, null, this.origin_callendar);
		window.addEventListener(`phx:create_meals`, (e) => {
			this.meals = e.detail['meals']
			for_calendar(this.meals, this.origin_callendar);
		})
		window.addEventListener(`phx:go_to_date`, (e) => {
			var date = e.detail['date']
      console.log(date)
			result = this.origin_callendar.setDate(date)
      console.log(result)
		})

	}
}

	function mounted_func(parent_view, start_date, origin_callendar) {
    console.log("original calldndar mounted")
    console.log(origin_callendar)
    console.log("----")
    const ori_cale = origin_callendar;
    console.log("ori_cale")
    console.log(ori_cale)
		if(! origin_callendar) {
		  parent_view.origin_callendar = mount_callendar(parent_view); 
			origin_callendar = parent_view.origin_callendar;
		}
	

		const Calendar = tui.Calendar;
		const container = document.getElementById('hidden_calendar');

		var calendar = new Calendar(container, options);
		if(start_date) {
			console.log(start_date)
			console.log(origin_callendar);
			console.log("Start date--------------------------------------")
      console.log(origin_callendar)
    
			parent_view.origin_callendar.setDate(start_date);
		}
		calendar.on('afterRenderEvent', ({
			event
		}) => {
			console.log("Hei ho---------------->")
			var elements2 = document.getElementsByClassName('toastui-calendar-accumulated');
			console.log(elements2)
			console.log("element 222")
			for (let s of elements2) {
				console.log(s)
				console.log("22222")
				s.remove();
			}
			return null;

		});

  calendar.setTheme({
    month: {
      dayExceptThisMonth: {
      },
      moreView: {
        backgroundColor: 'red'
      }
    },
  });
		calendar.on('selectDateTime', ({
			start,
			end
		}) => {
			origin_callendar.setDate(start);
			calendar.setDate(start);
			var elements2 = document.getElementsByClassName('toastui-calendar-accumulated');
	        	let para = document.getElementById("calendar_controlls");
			para.classList.toggle("calendar_controlls_open")
			calendar.destroy();
			origin_callendar.destroy();
			mounted_func(parent_view, start, null);
			for_calendar(parent_view.meals, parent_view.origin_callendar);
		});

		calendar.on('clickEvent', ({
			event
		}) => {
			console.log("another event")
			console.log(event)
		});
		calendar.on('clickSchedule', ({
			event
		}) => {
			console.log(event)
		});

		calendar.on('beforeCreateSchedule', ({
			event
		}) => {
			console.log("Click Event4")
			console.log(event)
		});

		calendar.on('beforeCreateEvent', ({
			event
		}) => {
			console.log("Click Event5")
			console.log(event)
		});

		calendar.on('beforeUpdateEvent', ({
			event
		}) => {
			console.log("Click Event6")
			console.log(event)
		});

		calendar.on('clickDayName', ({
			event
		}) => {
			console.log("Click Event7")
			console.log(event)
		});

		calendar.on('afterRenderEvent', ({
			event
		}) => {});


		calendar.on('clickMoreEventsBtn', ({
			event
		}) => {
			console.log("Click Event10")
			console.log(event)
		});

		calendar.on('clickTimezoneCollapseBtn', ({
			event
		}) => {
			console.log("Click Event11")
			console.log(event)
		});
	}




// assets/js/hooks/accordion_hook.js
// assets/js/hooks/accordion_hook.js

Hooks.AccordionHook = {
  mounted() {
    this.accordion = this.el;
    this.initPanels();
    this.handleClick = this.handleClick.bind(this);
    this.accordion.addEventListener("click", this.handleClick);
  },
  
  initPanels() {
    const panels = this.accordion.querySelectorAll(".accordion-panel");
    
    panels.forEach((panel) => {
      const button = panel.querySelector("button");
      const content = panel.querySelector(".accordion-content");
      
      if (button && content) {
        // Store initial closed state
        button.setAttribute("aria-expanded", "false");
        content.setAttribute("aria-hidden", "true");
      }
    });
  },
  
  handleClick(event) {
    const panel = event.target.closest(".accordion-panel");
    if (!panel) return;
    
    const button = panel.querySelector("button");
    const content = panel.querySelector(".accordion-content");
    
    if (!button || !content) return;
    
    const isExpanded = button.getAttribute("aria-expanded") === "true";
    
    if (isExpanded) {
      // Close
      button.setAttribute("aria-expanded", "false");
      content.setAttribute("aria-hidden", "true");
      content.classList.add("hidden");
    } else {
      // Open
      button.setAttribute("aria-expanded", "true");
      content.setAttribute("aria-hidden", "false");
      content.classList.remove("hidden");
    }
    
    event.stopPropagation();
  },
  
  updated() {
    // Re-attach to any new panels after LiveView updates
    this.initPanels();
  },
  
  destroyed() {
    if (this.accordion && this.handleClick) {
      this.accordion.removeEventListener("click", this.handleClick);
    }
  }
};





// Renders a Cloudflare Turnstile widget inside a LiveView-managed form.
// Loads the Turnstile api.js once, then explicitly renders the widget so it
// survives LiveView DOM patching (the auto `.cf-turnstile` render does not).
// The widget injects a hidden `cf-turnstile-response` input into the form, so
// its token is included in the `phx-submit` params.
Hooks.Turnstile = {
  mounted() {
    this.renderWidget()
  },
  renderWidget() {
    const sitekey = this.el.dataset.sitekey
    if (!sitekey) return

    const doRender = () => {
      if (window.turnstile && this.el && !this.el.dataset.rendered) {
        this.widgetId = window.turnstile.render(this.el, { sitekey })
        this.el.dataset.rendered = "true"
      }
    }

    if (window.turnstile) {
      doRender()
    } else if (!document.getElementById("cf-turnstile-script")) {
      const script = document.createElement("script")
      script.id = "cf-turnstile-script"
      script.src = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit"
      script.async = true
      script.defer = true
      script.onload = doRender
      document.head.appendChild(script)
    } else {
      // Script tag exists but turnstile not ready yet — poll briefly.
      const t = setInterval(() => {
        if (window.turnstile) {
          clearInterval(t)
          doRender()
        }
      }, 100)
      setTimeout(() => clearInterval(t), 5000)
    }
  },
  destroyed() {
    if (this.widgetId && window.turnstile) {
      try { window.turnstile.remove(this.widgetId) } catch (_e) {}
    }
  }
}

// Research reader: when the server has put the page in "note mode"
// (data-note-mode="true"), capturing a text selection in the article pushes the
// selected passage + its paragraph/section anchors back so the note form can
// prefill the sub-text. Cursor affordance is handled server-side via a CSS class.
Hooks.NoteSelection = {
  mounted() {
    this.onMouseUp = () => {
      if (this.el.dataset.noteMode !== "true") return

      const selection = window.getSelection()
      // Collapse whitespace so the stored quote matches the paragraph text (which
      // the server re-locates with a whitespace-tolerant search to highlight it).
      const text = selection ? selection.toString().replace(/\s+/g, " ").trim() : ""
      if (!text) return

      let node = selection.anchorNode
      if (node && node.nodeType === Node.TEXT_NODE) node = node.parentElement

      const paragraph = node && node.closest('[id^="par-"]')
      const section = node && node.closest('[id^="sec-"]')

      // Only accept selections that land inside the article.
      if (!this.el.contains(node)) return

      this.pushEvent("select_passage", {
        text: text,
        paragraph_id: paragraph ? paragraph.id.replace(/^par-/, "") : null,
        section_id: section ? section.id.replace(/^sec-/, "") : null
      })
    }

    this.el.addEventListener("mouseup", this.onMouseUp)
  },
  destroyed() {
    this.el.removeEventListener("mouseup", this.onMouseUp)
  }
}

// Submit a message composer on Enter; Shift+Enter inserts a newline.
Hooks.EnterToSend = {
  mounted() {
    this.el.addEventListener("keydown", (e) => {
      if (e.key === "Enter" && !e.shiftKey) {
        e.preventDefault()
        if (this.el.form) this.el.form.requestSubmit()
      }
    })
    // Clear the compose box after submit. The server-side @body is "" before
    // and after a send, so LiveView emits no diff for this textarea and the
    // typed text would otherwise linger (inviting a double-send). Deferred a
    // frame so LiveView serializes the form before the value is wiped.
    if (this.el.form) {
      this.el.form.addEventListener("submit", () => {
        requestAnimationFrame(() => { this.el.value = "" })
      })
    }
  }
}

// Shopping list (/basket): ticking an item off works on a bad connection.
//
// A tick is shown at once, written to localStorage, and sent to the server
// ("sync_ticks") until the server acknowledges it. The server sets the state it
// is given rather than flipping, so sending a tick twice is harmless. Ticks
// survive a dropped socket and a page reload; they are sent again on mount, on
// reconnect, and on a slow timer while any are waiting.
//
// Only ticks are queued. Adding, editing and deleting still need a connection.
// See docs/implementation/inventory_basket.md § "Ticking on a bad connection".
Hooks.BasketTicks = {
	mounted() {
		this.storageKey = "mh:basket-ticks:" + (this.el.dataset.userId || "")
		this.inFlight = false
		this.offline = false

		// Capture phase, so LiveView's own click handling (the button keeps
		// phx-click="toggle_basket" for pages without this hook) never sees it.
		this.onClick = (e) => {
			const button = e.target.closest && e.target.closest("[data-tick]")
			const row = button && button.closest("[data-tick-row]")
			if (!row || !this.el.contains(row)) return
			e.preventDefault()
			e.stopPropagation()

			const pending = this.read()
			pending[row.dataset.tickRow] = {
				acquired: row.dataset.acquired !== "true",
				n: Date.now()
			}
			this.write(pending)
			this.paint()
			this.flush()
		}
		this.el.addEventListener("click", this.onClick, true)

		this.retry = setInterval(() => this.flush(), 10000)
		this.paint()
		this.flush()
	},
	updated() {
		// The server just re-rendered: put ticks it has not seen yet back on top.
		this.paint()
	},
	disconnected() {
		this.offline = true
		this.inFlight = false
		this.paint()
	},
	reconnected() {
		this.offline = false
		this.inFlight = false
		this.paint()
		this.flush()
	},
	destroyed() {
		clearInterval(this.retry)
		clearTimeout(this.unanswered)
		this.el.removeEventListener("click", this.onClick, true)
	},
	read() {
		if (this.memory) return Object.assign({}, this.memory)
		try {
			return JSON.parse(localStorage.getItem(this.storageKey)) || {}
		} catch (_e) {
			return {}
		}
	},
	write(pending) {
		try {
			if (Object.keys(pending).length) {
				localStorage.setItem(this.storageKey, JSON.stringify(pending))
			} else {
				localStorage.removeItem(this.storageKey)
			}
			this.memory = null
		} catch (_e) {
			// Storage full or blocked: the tick still shows and is sent, it just
			// would not survive a reload.
			this.memory = pending
		}
	},
	// Shows each row as its waiting tick says, else as the server rendered it,
	// and recounts the header (left to buy, progress bar, waiting line).
	paint() {
		const pending = this.read()
		const rows = this.el.querySelectorAll("[data-tick-row]")
		let done = 0
		rows.forEach((row) => {
			const tick = pending[row.dataset.tickRow]
			const acquired = tick ? tick.acquired : row.dataset.serverAcquired === "true"
			row.dataset.acquired = acquired ? "true" : "false"
			if (acquired) done += 1
		})

		const left = this.el.querySelector("[data-ticks-left]")
		if (left) left.textContent = rows.length - done
		const bar = this.el.querySelector("[data-ticks-bar]")
		if (bar && rows.length) bar.style.width = Math.round((done / rows.length) * 100) + "%"

		const status = this.el.querySelector("#basket-ticks-status")
		if (!status) return
		const waiting = Object.keys(pending).length
		status.hidden = !(this.offline || waiting)
		status.querySelector("[data-ticks-offline]").hidden = !this.offline
		status.querySelector("[data-ticks-waiting]").hidden = !waiting
		status.querySelector("[data-ticks-pending]").textContent = waiting
	},
	flush() {
		const pending = this.read()
		const keys = Object.keys(pending)
		if (this.inFlight || !keys.length || !this.liveSocket.isConnected()) return

		const ticks = keys.map((key) => {
			const [type, id] = key.split(":")
			return {type, id, acquired: pending[key].acquired, n: pending[key].n}
		})

		// A stalled socket accepts the push and never answers; let the timer
		// send again rather than wait on it for ever.
		this.inFlight = true
		clearTimeout(this.unanswered)
		this.unanswered = setTimeout(() => { this.inFlight = false }, 8000)

		this.pushEvent("sync_ticks", {ticks})
			.then((reply) => {
				clearTimeout(this.unanswered)
				this.inFlight = false
				// Forget a tick only if it is still the one that was sent: the
				// same item may have been ticked again while this was in the air.
				const now = this.read()
				;((reply && reply.acked) || []).forEach(({key, n}) => {
					if (now[key] && now[key].n === n) delete now[key]
				})
				this.write(now)
				this.paint()
				// More waiting (ticked meanwhile, or over the server's batch
				// size): go again, unless this round changed nothing, which
				// would only repeat it; the timer retries those.
				const unsent = Object.keys(now).some((key) => !pending[key] || pending[key].n !== now[key].n)
				if (unsent || Object.keys(now).length < keys.length) this.flush()
			})
			.catch(() => {
				clearTimeout(this.unanswered)
				this.inFlight = false
			})
	}
}

export {Hooks}
