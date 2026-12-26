# Geodata schedules for external workers

**Atlas Admin → Geodata updates** (`/admin/geodata`) edits timing for datasets
managed outside the Atlas container. This integration is opt-in. The Services
auto-update switch still requests a Docker image pull. The separate transit
source importer still manages Atlas-local timetables.

## Configuration

Set the usual admin credentials and persist the Atlas database. Mount two
read-only files outside the static directory and pass their paths to the app.

* `ATLAS_GEODATA_POLICY` points to a JSON catalog. Each dataset supplies
  a host, a publication note and a schedule. Job IDs must be unique across
  hosts. A schedule of `"continuous"` is displayed without controls.
* `ATLAS_GEODATA_TOKENS` points to a secret JSON object mapping host names
  to distinct, randomly generated bearer credentials. Use 32 random bytes
  encoded as hex per host. Never commit the file or send it to the browser.
  Each worker gets only its own credential.

Example catalog for a single job

```json
{
  "datasets": {
    "routing": {
      "host": "routing-worker",
      "tool": "valhalla",
      "publication_mode": "manual",
      "max_age_seconds": 3888000,
      "publication": "Manual approval after validation.",
      "schedule": {
        "graph": {
          "label": "Routing graph",
          "zone": "Europe/Berlin",
          "kinds": ["first_weekday", "weekly"],
          "default": {"kind": "first_weekday", "day": "Thu", "at": "00:30"}
        }
      }
    }
  }
}
```

### Shared schedules

For two sources refreshed by a single worker job, keep the existing timer ID
on the owning dataset. Give the second dataset its own health limits and use
this schedule in its policy entry.

```json
{"schedule": {"shared_with": "nominatim-wiki", "label": "Regional importance raster"}}
```

The reference must identify a timed job on the same host and tool. Missing
targets, continuous jobs and chains of references invalidate the catalog.
The second dataset ID must be unique among job IDs. Its admin row links to
the owning editor. Both datasets in `GET /api/v1/auto-updates` expose the
same schedule under the owner's job ID and keep independent reports. The
agent plan contains that job once. Update Atlas before mounting this policy,
then migrate the worker and retire the redundant timer while polling is paused.

### Timing

Allowed clocks are UTC and Europe/Berlin. Use 24-hour HH:MM and the clock
shown on each row. With systemd calendars, avoid 02:00–02:59 on Berlin
clock-change Sundays. The spring transition skips that hour and the autumn
transition can make the local time ambiguous. For hourly jobs, select the minute after the hour. The
policy, API and worker use `"kind": "hourly", "day": "", "at": "00:10"` for
minute 10 of every hour. Upgrade the worker before adding hourly jobs.
For daily jobs use an empty day string, for weekly and
first-weekday jobs use Mon through Sun. Monthly jobs use strings 1 through
24, leaving room for four verification days in February. An edit changes only
the frequency, day and time. The policy controls the allowed frequencies.
Each draft retains its original revision when another row is saved. Reload
and reapply a conflicting edit after checking the new values.

Atlas stores overrides and worker confirmations in the existing settings table.
Keep job IDs stable. Before restoring an older database or changing hosts,
pause polling so a past schedule cannot overwrite a newer local schedule.
Coordinate policy changes with the workers. Invalid catalogs fail closed.

## Read update information

`GET /api/v1/auto-updates` is read-only and uses the same access policy as
`/api/v1/coverage`. The response is documented in `/api/v1/openapi.json`.
Tool, dataset, feed and job IDs are public. Use non-sensitive identifiers.
Host names, worker tokens, private notes, URLs and errors remain internal.

* `data.tools.<tool>.image` shows the Docker update switch, UTC cron, last
  attempt (`last_checked_at`, `last_status`) and last successful pull
  (`last_updated_at`). An external-only tool has a null image. A missing
  cron has no scheduled run even if the switch is on.
* `data.tools.<tool>.datasets.<dataset>` shows the desired `schedules` by job,
  `sync_status`, `publication_mode` and `max_age_seconds`. A continuous job
  has only `kind: continuous`. Optional policy fields include `tool` (defaults
  to dataset ID), `publication_mode` (`manual` or `automatic`) and a positive
  `max_age_seconds`. Multiple datasets can share one tool.
* For datasets, `last_updated_at` is the source timestamp of the last known
  active version. `last_change_observed_at` records the first check that
  observed a different version, including a rollback. It starts as null.
  Exact publication time may be earlier. Check `last_checked_at` and
  `refresh_ok` separately. Failures preserve the last known version, and
  a missing report leaves the prior check time unchanged.
* When local transit sources are configured, the selected backend also has
  `local_transit` with the UTC cron, global switch and `feeds` by ID. Each
  feed has an enabled flag and the last successful validated download time.
* Times use ISO 8601 UTC. Unknown dates are null. `data.policy` is
  `configured`, `disabled` (no policy) or `unavailable` (invalid or unreadable).
  The latter two still return local settings.

## Worker protocol

Route `/internal/geodata/schedule` privately to the app over verified HTTPS.
Keep this path off the public proxy and preserve the Authorization header.
Use a dedicated route if an outer gateway consumes Basic authentication.
Atlas needs no SSH, Docker access or worker credentials beyond the token file.

1. GET with `Authorization: Bearer <node credential>` and JSON Accept header.
   The response contains `host`, an opaque `revision` and `jobs` keyed by ID.
   Each timing contains `kind`, `day`, `at` and `zone`.
2. Reject a host mismatch, unknown IDs, missing jobs or invalid timing.
   The worker owns the mapping to local executables and its own safety limits.
   Apply and verify timers locally. Preserve the previous working timers on error.
3. POST JSON `{"revision":"<applied revision>"}` with the same credential.
   Expect 204. A 409 indicates a changed plan or concurrent acknowledgement.
   Fetch the current revision and resubmit measurements on the next poll.
   Reconfirm unchanged schedules regularly. A missing confirmation for over
   ten minutes shows **Sync overdue**. The page checks status every 30 seconds.

**Applied** means the host confirmed its timer revision. Check the dataset
monitoring separately for successful builds and active data. Atlas cannot
publish a candidate or change an approval rule through this interface.

An acknowledgement may include measurements for this host's datasets.
The worker sends Unix seconds for the active source version and collector
check. Send a null `updated_at` with `refresh_ok: false` on read failure.
Omit missing measurements. Never report a staged candidate as active.

```json
{
  "revision": "<applied revision>",
  "datasets": {
    "routing": {"updated_at": 1700000000, "checked_at": 1710000000, "refresh_ok": true}
  }
}
```

A 422 rejects the entire acknowledgement, including the timer confirmation.
Check dataset ownership, keys, types and clock skew (up to five minutes).
Older checks cannot overwrite a more recent observation.

## Dataset health

Deploy Atlas before workers start sending the optional positive Unix timestamp
`verified_at`. An older validator rejects unknown fields. This is the last
successful check of an upstream release against active data. A collector poll
only advances `checked_at`. Leave `updated_at` unchanged on identical content.
The API returns these as `last_verified_at`, `last_checked_at` and
`last_updated_at` in UTC. Existing workers can omit verification.

Admin and the API show `health` separately from timer sync. No observation gives
**Missing**. A heartbeat older than ten minutes gives **Collector overdue**.
A bad job or probe gives **Failed**. A source older than its policy limit gives
**Stale**. Otherwise the state is **Healthy**. A failed read preserves the last
known good version for diagnosis.

If a policy sets `max_verify_seconds`, a missing or expired source check gives **Verification overdue** when the latest refresh otherwise succeeded.

Send optional Unix seconds in `running_since` while a job is active or waiting
on its local import lock. A current heartbeat shows **Updating** for up to
72 hours. Omit the field immediately on exit. The first run may have no
verified version. The API always returns `running_since` in UTC or null.
