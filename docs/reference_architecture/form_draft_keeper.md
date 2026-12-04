# Keeping unsaved form text across a dropped connection

**Use this when** a LiveView form holds text someone would be upset to lose (clinical
notes, a long answer) **and** the form only exists while a modal or an edit mode is
open.

## The problem

When the WebSocket drops, LiveView reconnects by **remounting** the view. `mount/3`
resets assigns, so `show_visit_form: false` and the modal is gone from the new
render. LiveView's built-in *form recovery* only re-sends a form's values when a form
with the same `id` exists in the new render. Here it doesn't, so whatever was typed
disappears silently. A permanent form (always rendered, with `phx-change` and an
`id`) doesn't need this pattern; built-in recovery covers it.

## The pattern

Two halves (first built for the nutritionist workspace, worklist P1-03):

1. **Browser: `Hooks.DraftKeeper`** (`apps/mehungry_web/assets/js/hooks.js`), on the
   `<form>`:
   - On every `input` or `change`, it snapshots the named fields into
     `sessionStorage` under `mh-draft:<key>`. Hidden, `_csrf` and file fields are
     skipped. A snapshot equal to what the form opened with removes the draft.
   - On `mounted`, if a draft exists and is under 24h old, it writes the values back
     and dispatches `input` so `phx-change` sees them. It then un-hides the notice
     element.
   - `sessionStorage` is per tab, survives a remount and a reload, and is gone when
     the tab closes. Every access is wrapped in try/catch, so private mode can't
     break the form.

2. **Server: `MehungryWeb.DraftKeeper`**:
   - `key(kind, owner_id, record_id)` gives one key per form per record, e.g.
     `"visit:12:new"`, so drafts for two clients or two records never mix.
   - `clear(socket, key)` is called **only on a successful save**. It
     `push_event`s `draft:clear`; the hook listens for it on `window`
     (`phx:draft:clear`), because the form, and with it the hook, is usually removed
     in the same patch. A failed save keeps the draft.

```heex
<.form
  id="new-visit-form"
  phx-hook={@draft_key && "DraftKeeper"}
  data-draft-key={@draft_key}
  data-draft-notice="visit-draft-notice"
  ...
>
  <p id="visit-draft-notice" phx-update="ignore" class="hidden ..." role="status">
    {gettext("We restored what you typed before. Check it and save.")}
  </p>
```

The notice needs `phx-update="ignore"`. Without it the next server patch puts the
`hidden` class back.

## Pair it with a visible connection state

Restoring is only half of the reassurance. The layout should also say that the
connection is down while it is. The nutritionist layout has a `#connection-lost` bar
shown by `phx-disconnected` with `JS.show(to: ".phx-client-error #connection-lost")`
(and the same for `.phx-server-error`), and hidden by `phx-connected`. Scoping the
selector to those classes keeps it hidden during the first page load.

## Testing

`LiveViewTest` can check the server half: the form's `data-draft-key`, and
`assert_push_event(view, "draft:clear", %{key: ^key})` after a save
(`nutritionist_live/connection_lost_test.exs`). The browser half was checked by hand
with DevTools offline emulation: type, go offline (the bar shows), go online (the
modal is gone), reopen (the text and the notice are back).
