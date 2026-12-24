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

Allowed clocks are UTC and Europe/Berlin. Use 24-hour HH:MM and the clock
shown on each row. For daily jobs use an empty day string, for weekly and
first-weekday jobs use Mon through Sun. Monthly jobs use strings 1 through
24, leaving room for four verification days in February. An edit changes only
the frequency, day and time. The policy controls the allowed frequencies.

Atlas stores overrides and worker confirmations in the existing settings table.
Keep job IDs stable. Before restoring an older database or changing hosts,
pause polling so a past schedule cannot overwrite a newer local schedule.
Coordinate policy changes with the workers. Invalid catalogs fail closed.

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
   Expect 204. A 409 means the plan changed. Fetch the new revision next poll.
   Reconfirm unchanged schedules regularly. A missing confirmation for over
   ten minutes shows **Sync overdue**. The page checks status every 30 seconds.

**Applied** means the host confirmed its timer revision. Check the dataset
monitoring separately for successful builds and active data. Atlas cannot
publish a candidate or change an approval rule through this interface.
