# Notification System

**Status:** Phase 1 (in-app, durable) **and** Phase 2 backend (Expo OS push) implemented.
Mobile-side `expo-notifications` registration (requesting permission + calling
`POST /me/devices`) is the remaining client work.
**Scope:** user-facing activity notifications for the mobile app (`mehungry_android`,
Expo / React Native) backed by the Phoenix umbrella. Live types: **a comment on your
recipe**, **a reply to your comment**, and **a new follower**. Tapping a notification
deep-links to the relevant screen.

The REST/channel contract lives in `docs/new_dec_specs/mobile_api_spec.md` (§5.1 inbox,
§13 `user:<id>` channel) — that is the client contract and must not drift from the
implementation.

---

## 1. Core principle

**The database is the source of truth. The channel is a live "poke". OS push is the
offline fallback (Phase 2).** All deliveries carry the *same* enriched payload (§4), so
the mobile client has one render + route path regardless of how a notification arrived.

The live channel event is treated as an *invalidation signal* (prepend to the
React-Query cache + bump the badge), never the sole record — the inbox always reloads
from REST.

## 2. Data model — `Mehungry.Notifications` (core app)

Table `notifications` (migration `20261021090000_create_notifications.exs`):

| column | type | notes |
|---|---|---|
| `recipient_id` | FK users (delete_all) | who sees it |
| `actor_id` | FK users (nilify), null | who caused it (null = system/ai) |
| `type` | string | `follow` \| `comment` \| `comment_answer` \| `ai_ready` \| `invitation` \| `content_removed` \| `basket_invitation` \| `basket_joined` \| `recipe_filter_failed` \| `message` \| `appointment_rescheduled` \| `appointment_reminder` \| `plan_published` \| `questionnaire_requested` \| `appointment_request_expired` \| `appointment_cancelled` \| `record_deletion_requested` \| `food_preferences_requested` \| `consent_requested` |
| `subject_type` / `subject_id` | string / bigint, null | deep-link target |
| `data` | map (jsonb) | denormalized render bits (`recipe_title`, `preview`) |
| `read_at` | utc, null | nil until inbox opened |

Indexes: `(recipient_id, inserted_at)` (inbox); partial `(recipient_id) where read_at
IS NULL` (badge). Context (`lib/mehungry/notifications.ex`) is pure domain — never
broadcasts:
- `create/3` — insert; returns `:ignored` for self-notifications (`actor_id ==
  recipient_id`) and duplicate unread follows.
- `emit/3` — `create/3` then hand the persisted row to the configured **dispatcher**
  for delivery (channel + push). This is the single trigger contexts call.
- `list/2` (newest first, `:limit`/`:before` cursor, preloads `:actor`),
  `unread_count/1`, `mark_read/2`, `mark_all_read/1`.

## 3. Emission — triggered **in the context**, delivered via a dispatcher seam

Emission lives **inside the domain functions that create the resource**, so every client
— LiveView, REST, and the channel — fires a notification from one place (the
REST↔LiveView parity rule). Earlier the trigger lived in the `/api/v1` controllers only,
so web-client (LiveView) comments/follows produced nothing — that bug is why this moved
down.

`Notifications.emit/3` persists (`create/3`) then calls `dispatcher().deliver(notification)`.
The dispatcher is a config seam (`:notification_dispatcher`, like `:instagram_client`):
- default `Mehungry.Notifications.NoopDispatcher` keeps the core app web-free;
- the running app wires `MehungryWeb.Api.NotificationDispatcher`, which renders the §4
  payload, `Endpoint.broadcast`-es it to `user:<id>`, and calls `PushDispatch.enqueue/2`
  (presence-gated Expo push). It no-ops when the endpoint isn't running (core-only tests),
  leaving the already-persisted row as the record.

Trigger sites (context):
- **Comment on your recipe** — `Mehungry.Posts.create_comment/1` → `emit(recipe.user_id,
  "comment", actor_id: comment.user_id, subject: recipe, data: %{recipe_title, preview})`.
- **Shared shopping list** — `Inventory.Sharing.invite/3` → `emit(invitee.id,
  "basket_invitation", actor_id: inviter.id, subject: basket_invitation/<id>,
  data: %{basket_title, invitation_id})` when the invited email belongs to an
  account (and the pair is not blocked); accepting → `emit(owner.id, "basket_joined",
  actor_id: member.id, subject: basket/<id>, data: %{basket_title})`. See
  `docs/features/shared_basket.md`.
- **Reply to your comment** — `Posts.create_comment_answer/1` → `emit(comment.user_id,
  "comment_answer", actor_id: answer.user_id, subject: the recipe, data: %{preview})`.
- **New follower** — `Accounts.UserContent.save_user_follow/2` → `emit(target, "follow",
  actor_id: follower, subject: follower's user)`.
- **Nutritionist invited you** — `Professionals.invite_client_by_id/4` (and `invite_client/4`,
  which delegates) → `emit(client, "invitation", actor_id: professional, subject:
  tutor_invitation/<id>, data: %{invitation_id, professional_name})`, plus an email
  (`ClientConnectionMailerWorker`). When the questionnaire was sent with the invitation
  (`questionnaire: true`, D-6) `data` also has `"questionnaire" => true` (the key is absent
  otherwise) and the push text says so; no separate `questionnaire_requested` is emitted.
- **New message in the nutritionist–client thread** — `Professionals.send_message/4` →
  `emit(recipient, "message", actor_id: sender, subject: assignment_thread/<client user id>,
  data: %{professional_id, client_id})`. One unread `message` entry per sender (like follows),
  so a run of messages is a single inbox row until read. The first unread message also queues
  an email, sent ~2 minutes later and only if still unread.
- **Appointment moved** — `Professionals.update_appointment/2`, when an accepted appointment's
  start time changes → `emit(client, "appointment_rescheduled", actor_id: professional,
  subject: appointment/<id>, data: %{scheduled_at, professional_name})`, plus a `rescheduled`
  email with a new `.ics`.
- **Appointment moved by the client** (C-5) —
  `Professionals.reschedule_appointment_by_client/3` → `emit(professional,
  "appointment_rescheduled", actor_id: client, subject: appointment/<id>, data: %{scheduled_at,
  role: "professional", previous_scheduled_at})` (no `professional_name`), plus a
  `rescheduled_by_client` email to the nutritionist. The same type as the nutritionist's own
  move; `data.role` says which side the recipient is.
- **Appointment reminder** — the hourly `ObanWorkers.AppointmentReminderWorker` (not a
  context write) → `emit(each side, "appointment_reminder", actor_id: the other side,
  subject: appointment/<id>, data: %{scheduled_at, other_name})` for accepted appointments
  starting within 24h, once per appointment (`reminder_sent_at`).
- **Meal plan published** — `PlanDrafts.approve/1`, after the nutritionist approves an AI
  draft into the client's calendar, **and** `PlanDrafts.send_week/3`, the Plan's
  **"Send to client"** for a week planned by hand (8-E) → `emit(client, "plan_published",
  actor_id: professional, subject: meal_plan_week (no id), data: %{start_date, meals_created,
  professional_name})`, plus a `plan_published` email linking to the client's hub
  (`/my-nutritionist`, which leads with the week and its PDF) (`ClientConnectionMailerWorker`,
  only for an `emailable?/1` client). `send_week/3` refuses a client with no login yet
  (`client_reach/1` → `:no_login`): their plan goes out as the printout. The Plan shows
  "Sent on …" from `PlanDrafts.delivery/3` (the later of the approved draft and the last
  `plan_published` notification for that week, `last_sent_at/3`).
- **Questionnaire requested** — `Professionals.request_questionnaire/2` (the client file's
  "Send questionnaire") → `emit(client, "questionnaire_requested", actor_id: professional,
  subject: questionnaire/<professional user id>, data: %{professional_name})`, plus the
  `questionnaire` email (only while it is unanswered).
- **Food preferences requested** — `Professionals.request_food_preferences/2` (the client
  file's "Remind client" on the Food & safety card) → `emit(client,
  "food_preferences_requested", actor_id: professional, subject: food_preferences/<professional
  user id>, data: %{professional_name})`. In-app + push only, no email.
- **Consent requested** (5-B) — `Professionals.request_clinical_consent/2` (the client file's
  "Request consent" on the Food & safety card, current clients without consent only) →
  `emit(client, "consent_requested", actor_id: professional, subject:
  clinical_consent/<professional user id>, data: %{professional_name})`, plus the `consent`
  email (`ClientConnectionMailerWorker`, opens `/:locale/my-nutritionist`; skipped if the
  client has consented meanwhile).
- **Booking request lapsed** — the hourly `ObanWorkers.AppointmentRequestExpiryWorker` →
  `Professionals.expire_unanswered_requests/1`: a request still `requested` 48 h after it was
  made, or whose time has passed, is declined (any card hold released) and
  `emit(client, "appointment_request_expired", actor_id: professional, subject:
  appointment/<id>, data: %{scheduled_at, professional_name})`, plus an `expired` email ("didn't
  answer in time", link to the public profile or the hub).
- **Client cancelled** — `Professionals.cancel_appointment/1` (the client's cancel, web hub +
  `POST /api/v1/appointments/:id/cancel`) → `emit(professional, "appointment_cancelled",
  actor_id: client, subject: appointment/<id>, data: %{scheduled_at, role: "professional"})`,
  alongside the existing `cancelled_by_client` email. A nutritionist's own cancellation
  (`cancel_appointment_by_professional/1`) emits nothing to them. The web calendar
  (`/nutritionist/appointments`) lists the unread ones in its "Needs you" rail
  (`Professionals.list_unseen_client_cancellations/1`; "Got it" → `mark_read/2`) and, being
  subscribed to the `user:<id>` topic, shows a new one live. Subscribing a LiveView to that
  topic does not suppress push — presence is tracked only by the mobile `UserChannel`.
- **Deletion request** (P2-04) — `Professionals.request_record_deletion/2`, when a former
  client asks a past nutritionist to delete the file kept about them (button on the web
  "My nutritionist" hub) → `emit(professional, "record_deletion_requested", actor_id: client,
  subject: professional_client/<file id>)`, once per file. The web shows the request on
  `/nutritionist/clients?view=past`.

See `docs/features/professionals/client_connection.md`.

The `/api/v1` controllers and the LiveView components no longer emit — they just call the
context functions above.

## 4. Contract (shared by REST + channel + push)

Serialized by `Api.V1.NotificationJSON.render/1`:

```jsonc
{
  "id": 12345,
  "type": "comment",
  "actor": { "id": 42, "alias": "Maria", "avatar_url": "https://…" },  // null for system
  "subject": { "type": "recipe", "id": 987 },                          // deep-link target, nullable
  "data": { "recipe_title": "Fasolada", "preview": "Looks delicious!" },
  "read": false,
  "inserted_at": "2026-10-20T10:12:00Z"
}
```

## 5. REST inbox (authenticated, `/api/v1`)

Source of truth (`NotificationController`):
```
GET  /me/notifications               → { data: [Notification], meta: { page, page_size, has_more } }
GET  /me/notifications/unread_count   → { data: { count } }
POST /me/notifications/read           → mark all (body { id } for one) → { data: { unread_count } }
```

## 6. Mobile (`mehungry_android`)

- `types/api.ts` — the §4 `Notification` contract (`actor`, `subject`, `read`, `inserted_at`).
- `hooks/useNotifications.ts` — `useNotifications` (infinite inbox, persisted cache =
  offline inbox), `useUnreadCount`, `useMarkAllRead`.
- `hooks/useRealtime.ts` `useNotificationsRealtime` — on `"notification"`: prepend to the
  `qk.notifications` cache, invalidate `qk.unreadCount`, toast via the store.
- `store/notifications.ts` — slimmed to the live unread counter + latest (toast), seeded
  from the server count.
- `lib/routeForNotification.ts` `navigateToNotification` — `recipe` → `RecipeDetail`,
  `user`/`follow` → `PublicProfile`.
- `screens/profile/NotificationsScreen.tsx` — server-backed `FlatList`, infinite scroll,
  tap → deep-link, mark-all-read on mount.
- `navigation/TabNavigator.tsx` — unread badge on the Profile tab.

## 7. Phase 2 — OS push (Expo), backend implemented

Device tokens live in `user_devices` (migration `20261021100000`), managed by
`Mehungry.Notifications.{register_device,delete_device,delete_device_token,tokens_for_user}`
and the REST endpoints `POST /me/devices` / `DELETE /me/devices/:token`
(`Api.V1.DeviceController`). A token is unique and **moves** to whichever user last
registered it (shared hardware).

`MehungryWeb.Api.PushDispatch.enqueue/2` (called by `Broadcaster.dispatch/5`) is now real:
- **Presence-gated** — if `MehungryWeb.Presence.list("user:#{id}")` is non-empty the
  recipient is connected (tracked on `UserChannel` join) and already got the live
  broadcast, so no push is enqueued.
- Otherwise it enqueues `Mehungry.ObanWorkers.PushNotificationWorker` (`:mailers` queue),
  which loads the recipient's device tokens and sends one Expo message per token
  (`%{to, title, body, data: <§4 contract>}`) via the `Mehungry.Notifications.ExpoPushClient`
  seam (real impl `ExpoPush` → `https://exp.host/--/api/v2/push/send`, stubbed in tests
  via `:expo_push_client`). Title/body copy is in the **recipient's language**
  (`language_preference`, `en`/`el`, default `en`) — `copy_for/2` carries explicit EN/EL
  variants per type (core has no Gettext backend, same `tr/3` pattern as the appointment
  emails); the `appointment_reminder` body names the other person (`data.other_name`). A
  test asserts every known type has Greek copy. Tokens Expo reports as `DeviceNotRegistered` are pruned.

Optional runtime config `:expo_access_token` (`EXPO_ACCESS_TOKEN`) is sent as a bearer
when set. **Remaining client work**: `expo-notifications` in the RN app to obtain the
token + call `POST /me/devices` on login and `DELETE` on logout.
