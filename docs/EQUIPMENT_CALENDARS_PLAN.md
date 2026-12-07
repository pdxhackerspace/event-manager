# Plan: Equipment Calendars (reservations + maintenance)

Status: not started. Audience: an LLM coding agent. Implement phases in order, one PR per phase.

## Summary

Add event-less calendars, one per piece of equipment, under `/equipment`. Trained members reserve time; trainers and admins add maintenance and manage everything. Authorization comes from directory groups (LDAP, with OIDC claims as fallback). Reservations never appear on the unified `/calendar`. Training sessions stay ordinary `Event`s linked to the equipment.

## Existing code to reuse (read first)

| Need | Where |
|---|---|
| Auth, claims → user | `app/models/user.rb` (`from_omniauth`), `lib/omniauth/strategies/authentik.rb`, `config/initializers/omniauth.rb` |
| Policies (Pundit) | `app/policies/event_policy.rb` |
| Embed + iframe header | `app/controllers/calendar_controller.rb` (`embed`, `allow_iframe`), `layouts/embed` |
| iCal (UTC rules) | `app/services/ical_builder.rb` |
| Event overlap logic | `app/services/schedule_conflict_checker.rb`, `EventOccurrence::END_TIME_SQL`, `EventOccurrence#event_location` |
| Audit log | `app/models/event_journal.rb` |
| Locations | `app/models/location.rb`, `locations_controller.rb` |
| Mailer/job patterns | `app/mailers/rsvp_mailer.rb`, `app/jobs/rsvp_cleanup_job.rb`, `config/sidekiq.yml` |

## Rules

- Do not change existing event, occurrence, RSVP or `/calendar` behavior except where a phase says so.
- Do not name a model `Equipment` (uncountable; breaks Rails route helpers). Use the names below.
- All new behavior gets RSpec coverage (models, policies, requests, services, jobs).
- Add a user-facing line to `CHANGELOG.md` under `[Unreleased]` in each PR.
- Store times as UTC; display in `Time.zone`, same as events.

## Data model

### `resource_calendars` (model `ResourceCalendar`)

| Column | Type | Notes |
|---|---|---|
| `name` | string, null: false, unique | |
| `slug` | string, null: false, unique | URL param |
| `description` | text | |
| `group_name` | string | Groups identical units on the index (e.g. "3D Printers") |
| `location_id` | FK locations, nullable | Where the equipment lives |
| `location_blocking` | string, default `none` | `none` \| `busy_only` \| `all`. See "Blocking by events" |
| `user_groups` | string[], default `{}` | Directory groups whose members may reserve |
| `trainer_groups` | string[], default `{}` | Directory groups whose members are trainers |
| `require_all_user_groups` | boolean, default false | false = any group suffices |
| `visibility` | string, default `public` | `public` \| `members` (login required to view) |
| `slot_minutes` | integer, default 30 | Start/end must align to this |
| `max_duration_minutes` | integer, nullable | nil = no limit |
| `max_advance_days` | integer, nullable | |
| `max_open_reservations` | integer, nullable | Per user, future active reservations on this calendar |
| `out_of_service_since` | datetime, nullable | Non-nil = out of service |
| `out_of_service_note` | text | |
| `archived_at` | datetime, nullable | Hidden, read-only |

### `calendar_blocks` (model `CalendarBlock`)

| Column | Type | Notes |
|---|---|---|
| `resource_calendar_id` | FK, null: false | |
| `user_id` | FK users, nullable (`on_delete: :nullify`) | Owner (reservation) or performer (maintenance) |
| `kind` | string, null: false | `reservation` \| `maintenance` |
| `starts_at`, `ends_at` | datetime, null: false | `ends_at > starts_at` check constraint |
| `status` | string, default `active` | `active` \| `cancelled` |
| `note` | text | Maintenance note is public; reservation note is private |
| `show_name` | boolean, nullable | nil = use user default |
| `cancelled_by_id` | FK users, nullable | |
| `cancellation_reason` | text | |

No-overlap guarantee (per calendar, across both kinds):

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;
ALTER TABLE calendar_blocks ADD CONSTRAINT calendar_blocks_no_overlap
  EXCLUDE USING gist (resource_calendar_id WITH =, tsrange(starts_at, ends_at) WITH &&)
  WHERE (status = 'active');
```

Also validate in the model for a friendly error; rescue `PG::ExclusionViolation` as the race-condition backstop.

### Changes to existing tables

- `users.show_name_on_reservations` boolean, default false.
- `users.reservation_feed_token` string, unique (lazy-generated).
- `users.directory_groups` string[], default `{}` (OIDC fallback snapshot, set at login).
- `events.resource_calendar_id` FK nullable: "this event is training on / uses this equipment".
- `event_journals.resource_calendar_id` FK nullable + `calendar_block_id` bigint nullable (no FK, like `occurrence_id`).

## Authorization

### Directory groups: `DirectoryGroups` service

- `DirectoryGroups.for(user)` → array of group names. `DirectoryGroups.members_of(group)` → array of emails (LDAP only; `nil` when LDAP is off).
- LDAP on when `LDAP_HOST` is set. Gem: `net-ldap`. ENV: `LDAP_HOST`, `LDAP_PORT` (636), `LDAP_TLS` (true), `LDAP_BIND_DN`, `LDAP_BIND_PASSWORD`, `LDAP_BASE_DN`, `LDAP_USER_FILTER` (default `(mail=%{email})`), `LDAP_GROUP_ATTRIBUTE` (default `memberOf`; return each DN's `cn`).
- Cache per user in `Rails.cache` for `LDAP_CACHE_SECONDS` (default 300).
- LDAP off → return `user.directory_groups` (from the OIDC `groups` claim; add `groups` to requested scopes if missing).
- LDAP error → use last cached value if any, else `[]` (fail closed), and log. Never raise to the request.
- Login stays OIDC. `admin?` stays as-is. LDAP is lookup only; never bind as the user.
- Document ENV in `docs/SETUP.md` and `docker-compose*.yml` examples.

### Roles per calendar

- **admin**: `user.admin?`
- **trainer**: admin, or in any of `trainer_groups`
- **member**: trainer, or satisfies `user_groups` (any/all per `require_all_user_groups`)
- **viewer**: everyone else (anonymous allowed when `visibility = public`)

### Policies

`ResourceCalendarPolicy`: `index?`/`show?` by visibility; `create?`/`update?`/`destroy?`/`archive?` admin; `set_out_of_service?` trainer.

`CalendarBlockPolicy`:

| Action | reservation | maintenance |
|---|---|---|
| create | member (for self); trainer (for anyone) | trainer |
| update / cancel | owner or trainer | trainer |
| see owner name | owner, trainer, or opted in | trainer |

## Reservation rules (`CalendarBlockBooker` service)

Enforce in order; return a specific error for each.

1. Calendar not archived, not out of service.
2. Caller passes policy.
3. `starts_at` in the future; times aligned to `slot_minutes`.
4. Limits (`max_duration_minutes`, `max_advance_days`, `max_open_reservations`). Trainers and admins are exempt.
5. No overlap with an active block on this calendar.
6. No overlap with a blocking event (below).

Maintenance: skips 3 (alignment only) and 4. If it overlaps active reservations, the form shows them and requires confirmation; on confirm, cancel them and insert the maintenance block in one transaction, then email each owner.

Early release: owner sets `ends_at` to now (rounded up to slot) on an in-progress reservation.

## Blocking by events

An active, published occurrence blocks a calendar when:

- its event has `resource_calendar_id` = this calendar (always), or
- its effective location (`event_location`) = `calendar.location_id` and
  - `location_blocking = all`, or
  - `location_blocking = busy_only` and the event is `busy?` or `exclusive_approved?`.

Implement as `ResourceCalendar#blocking_occurrences(range)`; reuse the candidate query shape from `ScheduleConflictChecker#candidates`. Show these on the equipment calendar as read-only "Unavailable: <event title>" entries linking to the occurrence.

Reverse direction: saving an event is never blocked by reservations. Extend the event form's conflict check to list overlapping reservations as a caution. No auto-cancel.

## Name privacy

- Effective opt-in = `block.show_name` if non-nil, else `user.show_name_on_reservations`.
- Not entitled to the name → render "Reserved". Never leak name, email or note in HTML, JSON, iCal, embed, or title attributes.
- Single helper `CalendarBlock#display_name_for(viewer)`; every renderer must use it.
- Embeds and public iCal render as anonymous viewer.
- Profile (`users/edit`): checkbox for `show_name_on_reservations`. Reservation form: per-reservation override.
- Training events: unchanged; hosts are already shown.

## Routes

```ruby
resources :resource_calendars, path: 'equipment', param: :slug do
  member do
    get :embed            # week grid, iframe-able
    get :now              # "now / next" kiosk view, iframe-able
    get :ical, defaults: { format: 'ics' }
    get :qr               # SVG QR code of the show URL (gem rqrcode)
    post :out_of_service
    post :back_in_service
    post :archive
  end
  resources :calendar_blocks, path: 'blocks', except: %i[index show] do
    member { post :cancel; post :release }
  end
end
get 'reservations/:token', to: 'reservation_feeds#show', defaults: { format: 'ics' }, as: :reservation_feed
```

- `/equipment`: index grouped by `group_name`, with status (available / in use / out of service).
- `/equipment/:slug`: week time-grid (default) and list view; `?week=YYYY-MM-DD`. Shows blocks, blocking events, upcoming linked training events, trainer list (via `members_of`, omit when nil), feed and embed links.
- Add "Equipment" to the main nav. Add equipment admin to the admin menu.
- Unified `/calendar`, `/calendar.ics`, RSS, eink feed: no blocks, ever.

## iCal

- Extend `IcalBuilder` with `add_block(block, viewer:)`. UID `block-<id>@<host>`. Summary = `display_name_for(viewer)` or "Maintenance". Cancelled blocks omitted.
- Per-equipment feed: anonymous viewer, next 6 months, includes blocking events as "Unavailable".
- Personal feed (`reservation_feed_token`): that user's own active reservations across calendars, with equipment name in summary.

## Notifications (`CalendarBlockMailer`)

Transactional, always sent to the reservation owner:

- `cancelled_by_staff` (trainer/admin cancelled or edited it)
- `cancelled_for_maintenance`
- `out_of_service` (sent to owners of reservations in the next 7 days; reservations are kept, not cancelled)
- `access_revoked`

## Jobs

- `ReservationAccessAuditJob` (daily, LDAP only): for each future active reservation, if owner is no longer a member → cancel + `access_revoked` email. Skip entirely if LDAP is off or the lookup errored.

## Audit

- `EventJournal.log_calendar_change(calendar, user, action, data, block: nil)`.
- Log: calendar created/updated/archived, out of service / back, block created/updated/cancelled/released, and any action taken on someone else's block.
- Show in the existing admin journal index.

## Admin UI

- CRUD for `ResourceCalendar` (admin only). Groups entered as comma-separated names.
- `Location` form: read-only list of equipment calendars at that location.
- Event form: optional "Equipment" select (`resource_calendar_id`), visible to users who are trainer on at least one calendar, plus admins.

## Phases

1. **Directory groups.** `net-ldap`, `DirectoryGroups`, `users.directory_groups`, OIDC `groups` capture, ENV docs. Done when: specs cover LDAP on/off, cache, and error fallback with a stubbed LDAP.
2. **Calendars.** `ResourceCalendar` model, migration, policy, admin CRUD, `/equipment` index and show (empty grid), nav. Done when: admin can create; visibility rules pass request specs.
3. **Blocks.** `CalendarBlock`, exclusion constraint, `CalendarBlockBooker`, policy, create/edit/cancel/release UI, limits. Done when: overlap is impossible under concurrent inserts (spec with two threads or direct SQL), each rule has a spec.
4. **Privacy.** User setting, per-block override, `display_name_for`. Done when: request specs assert no name/email/note in HTML, JSON and iCal for unentitled viewers.
5. **Event links.** `events.resource_calendar_id`, `location_blocking`, `blocking_occurrences`, event-form caution, linked training list. Done when: each blocking mode has a spec.
6. **Maintenance + out of service.** Maintenance-over-reservation flow, out-of-service toggle, mailer. Done when: mail specs and transaction rollback spec pass.
7. **Feeds + embeds.** Per-equipment iCal, personal feed, `embed`, `now`, `qr`. Done when: embeds render without `X-Frame-Options` and as anonymous viewer.
8. **Audit + revocation.** Journal entries, `ReservationAccessAuditJob`, sidekiq schedule. Write `docs/EQUIPMENT_CALENDARS.md`.

## Out of scope

- Moving events onto the block model.
- Recurring reservations, wait lists, check-in, no-show tracking, reservation reminders.
- Importing equipment or topics from the member zone.
- Payments or usage metering.

## Assumptions to confirm with the maintainer

1. Directory is Authentik's LDAP outpost; group `cn` values match what admins type into `user_groups` / `trainer_groups`.
2. Default is "any listed group grants access" (`require_all_user_groups = false`).
3. Trainers and admins are exempt from limits.
4. Out of service keeps existing reservations and notifies owners, rather than cancelling.
5. Events are never blocked by reservations (caution only).
6. Maintenance notes are public.
