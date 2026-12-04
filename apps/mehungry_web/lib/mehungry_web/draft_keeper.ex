defmodule MehungryWeb.DraftKeeper do
  @moduledoc """
  Server half of the `DraftKeeper` JS hook, which keeps what a nutritionist
  types into a clinical form (visit notes, intake, an appointment measurement)
  in the tab's `sessionStorage`.

  Why: these forms only exist while a modal or edit mode is open. When the
  connection drops, the LiveView remounts with them closed, so LiveView's own
  form recovery has nothing to restore into and the typing is lost. The hook
  saves on every input and puts the draft back, with a notice, the next time
  the same form opens. A successful save calls `clear/2`, which pushes a
  `draft:clear` event the hook listens for on `window` (the form is usually
  gone by then, so it can't be a per-hook event).

  A key names one form for one record, so two clients' drafts never mix:
  `key("visit", client_id, visit_id_or_nil)` → `"visit:12:new"`.
  """

  import Phoenix.LiveView, only: [push_event: 3]

  def key(kind, owner_id, record_id), do: "#{kind}:#{owner_id}:#{record_id || "new"}"

  def clear(socket, key), do: push_event(socket, "draft:clear", %{key: key})
end
