# Event query API

`GET /api/v1/occurrences` answers "which occurrences match this subject in this time window", past or future. It is read-only. The caller is expected to be a language model tool (Chat Hacksman `find_events`); the tool definition lives in that app, which calls this endpoint over HTTP.

`/events.json` is unchanged. It still returns every occurrence that has not ended, with no filters, masked only by public or not. Signs and events2rag keep using it.

## Turning it on

Two optional environment variables. Neither set: the endpoint is 404.

```bash
openssl rand -hex 32
# QUERY_API_TOKEN_PUBLIC=
# QUERY_API_TOKEN_MEMBERS=
```

Set them on the web container (see `docker-compose.yml` and `.env.production.example`). Give the caller:

- `EVENTS_API_URL` — this site's origin, no path
- `EVENTS_API_TOKEN` — the members token if it should see members-only rows, otherwise the public token

```bash
curl -H "Authorization: Bearer $QUERY_API_TOKEN_MEMBERS" \
  "https://events.example.org/api/v1/occurrences?q=glowforge&limit=5"
```

The token is accepted only as `Authorization: Bearer`. A query parameter is ignored, same as `/metrics`. Comparison is constant time. A missing or wrong token is 401. Requests are counted as `event_manager_query_api_requests_total` (see [METRICS.md](METRICS.md)) and throttled at 60 per minute per visitor on top of the general limit.

| Token | Sees in full | Sees as "Private Event", times only | Never sees |
|---|---|---|---|
| public | `visibility: public` | members and private | drafts, deleted |
| members | public and members | private | drafts, deleted |

A members-only equipment calendar follows the same rule. Masked rows keep their times, because "the space is booked then" is already public on `/events.json`. They do not match `q`. Their title is "Private Event", and the description, hosts, location, resource, URL, and RSVP are left out. The URL is left out because the slug often contains the title.

## Kinds

Events have no category column. This endpoint uses the models the equipment work already added:

| `kind` | What it is |
|---|---|
| `event` | An event with no equipment |
| `training` | An event linked to a machine (the equipment page calls these training) |
| `reservation` | A calendar block of kind reservation |
| `maintenance` | A calendar block of kind maintenance |

`event_id` is null for a reservation or maintenance row, and `id` is that block's id. `url` for those rows is the equipment page. A reservation note is never searched or returned. A maintenance note is the description. A reserver's name is included only when they opted in on that booking or on their profile; the token does not make someone the owner.

## Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `direction` | `upcoming` | `upcoming`: not yet ended, soonest first. `past`: ended, latest first |
| `start` | none | Local date `YYYY-MM-DD`; rows starting on or after it |
| `end` | none | Local date; rows starting on or before it |
| `q` | none | Subject words. Every word must appear |
| `kind` | none | `event`, `training`, `maintenance`, `reservation` |
| `resource` | none | Equipment slug, such as `laser-cutter` |
| `event_ids` | none | Comma-separated event ids. Reservations are left out |
| `limit` | `5` | 1 to 20 |

Dates are read in the app timezone (`TZ`, `America/Los_Angeles`). With `start` and `end` both set, `direction` only sets the order. A bad parameter is 400 `{"error":"..."}` naming that parameter. No match is an empty list, not an error.

`q` is split on whitespace. A word may be in the event title, a date's own title, the event description, the occurrence's custom description, the equipment name, or a maintenance note. A date with its own title is returned under that title. `ILIKE` uses the existing title and description trigram indexes. Rows whose title contains every word sort first within the same start time. Time order is otherwise kept.

## Response

```json
{
  "now": "2026-12-07T15:42:00-08:00",
  "timezone": "America/Los_Angeles",
  "count": 1,
  "more": false,
  "occurrences": [
    {
      "id": 4211,
      "event_id": 37,
      "title": "Intro to the Glowforge",
      "kind": "training",
      "resource": "laser-cutter",
      "starts_at": "2026-12-12T14:00:00-08:00",
      "ends_at": "2026-12-12T16:00:00-08:00",
      "when_text": "Saturday, December 12, 2026, 2:00 PM to 4:00 PM PST",
      "relative_text": "in 5 days",
      "status": "scheduled",
      "status_text": null,
      "location": "Laser room",
      "open_to": "members",
      "hosts": ["Sam"],
      "recurrence_text": "Second Saturday",
      "rsvp": {"enabled": true, "requirement": "required", "capacity": 6, "spots_left": 2},
      "description": "Safety, focus, materials...",
      "url": "https://events.example.org/occurrences/intro-glowforge-2026-12-12"
    }
  ]
}
```

- `status` is `scheduled`, `in_progress`, `cancelled`, `postponed`, or `relocated`. `status_text` carries the reason, the new time, or the new place. Cancelled and postponed rows are returned.
- `when_text` and `relative_text` are built here, in the app timezone. `recurrence_text` is the same schedule sentence the event page shows. A reservation has no recurrence.
- `description` is plain text (`HtmlToPlainText`), the occurrence's custom description when it has one, cut to 500 characters.
- `rsvp.requirement` is `required` or `none`. The app has no optional RSVP: turning RSVPs on means they are required. `enabled` is whether someone can still RSVP right now. `capacity` and `spots_left` are the counts. A full row includes them for either token. There is no banner or image field.
- `more` is true when the limit cut the list. `count` is how many rows are in this response.

## History

Nothing deletes an occurrence because it is old. Generation only creates dates ahead (`max_occurrences`, up to a year out) and leaves dates that have already happened. `direction=past` therefore sees occurrences that were generated while they were upcoming and then kept, not a backfill of dates that were never created.
