# SitCheck Occupancy Service (Spring Boot)

Java/Spring Boot replacement for the old `backend/server.js` Node/Express
service. It does one job: relay live table-occupancy numbers (produced by
the YOLO detection script) to and from the `table_occupancy` table in your
existing Supabase project.

**Nothing else changes.** Auth, restaurants, bookings, and reviews still
talk to Supabase directly from the Flutter app, exactly as before. Only the
small occupancy relay is now Java instead of Node.

The HTTP API is byte-for-byte compatible with the old Node service (same
paths, same query params, same JSON shapes), so the Flutter app needs zero
code changes beyond pointing at wherever this service is running.

## What's improved over the Node version

- **Request validation** - `POST /api/occupancy/update` now rejects
  negative numbers or missing fields with a `400` instead of silently
  accepting anything.
- **The update endpoint actually persists data.** The old Node handler only
  wrote to an in-memory variable that nothing else ever read - every
  "update" vanished on restart and never showed up in `GET /api/occupancy`.
  This one writes straight to Supabase.
- **Real error handling.** Supabase outages, RLS rejections, and timeouts
  each map to a specific HTTP status and a consistent
  `{"success": false, "error": ..., "details": ...}` body, instead of one
  catch-all "Something went wrong!".
- **Connection/read timeouts** on every Supabase call (the old service had
  none - a stuck request could hang forever).
- **No secrets in code.** `SUPABASE_URL`/`SUPABASE_KEY` are read from the
  environment, validated at startup (the app refuses to start with a clear
  error if either is missing), and never hardcoded.
- **Test coverage** for the service layer (mocked Supabase responses) and
  the controllers (validation, success, and failure paths).

## Prerequisites

- Java 21 (`java -version`)
- Maven 3.9+
- Your Supabase project URL and **service role** key
- `supabase/01_setup.sql` already run against that project

## Configuration

Two settings are required: `SUPABASE_URL` and `SUPABASE_KEY`.

**`SUPABASE_KEY` must be the service_role key, not the anon key.**
Dashboard → Project Settings → API → Project API keys → `service_role`.

`supabase/01_setup.sql` gives `table_occupancy` no insert policy, so the
public anon key cannot write occupancy readings — that's deliberate, since
the anon key ships inside the installed Android app and can be extracted
from it. The service role key bypasses RLS, so this backend can write while
the public can't. Because it bypasses RLS it is a full-access credential:
keep it server-side only, never in the Flutter app or the Python detector,
and rotate it from that same dashboard page if it leaks.

Provide it either way:

```bash
# Option A - a gitignored file (easiest)
#   copy application-local.yml.example -> application-local.yml, edit, done.

# Option B - environment variables (these win if both are set)
# Windows PowerShell
$env:SUPABASE_URL = "https://your-project-ref.supabase.co"
$env:SUPABASE_KEY = "your-service-role-key"

# macOS/Linux
export SUPABASE_URL="https://your-project-ref.supabase.co"
export SUPABASE_KEY="your-service-role-key"
```

Optional overrides (all have sensible defaults - see `application.yml`):

| Variable                     | Default | Purpose                                   |
|-------------------------------|---------|--------------------------------------------|
| `PORT`                        | `3000`  | HTTP port (matches the old Node default)   |
| `SUPABASE_CONNECT_TIMEOUT_MS`| `5000`  | Connect timeout for Supabase calls         |
| `SUPABASE_READ_TIMEOUT_MS`   | `8000`  | Read timeout for Supabase calls            |
| `CORS_ALLOWED_ORIGINS`        | `*`     | Comma-separated origins (only matters for web clients) |

Never commit real values for these - keep them in your shell/session, a
local `.env` you don't commit, or your OS's environment variable settings.

## Running it

```bash
cd backend-springboot
mvn spring-boot:run
```

Or build a runnable jar:

```bash
mvn clean package
java -jar target/occupancy-service.jar
```

You should see `Started OccupancyServiceApplication` and the app listening
on port 3000 (or whatever `PORT` you set).

**Verify the build and tests on your own machine** (this project was
written and reviewed in a sandbox with no access to Maven Central, so it
could not be compiled there - please run this before relying on it):

```bash
mvn clean verify
```

## API (identical to the old Node service)

| Method | Path                     | Notes                                              |
|--------|--------------------------|-----------------------------------------------------|
| GET    | `/health`                | `{"status":"ok","timestamp":"..."}`                |
| GET    | `/api/occupancy`         | Optional `?restaurantId=...`                        |
| GET    | `/api/occupancy/history` | Optional `?limit=10` (clamped to 1-500)             |
| POST   | `/api/occupancy/reset`   | `?restaurantId=...` Ends the demo, restores tables  |
| POST   | `/api/occupancy/update`  | Body: `{occupied, vacant, total, restaurant_id}`    |

Spring Boot Actuator's `/actuator/health` is also available for ops use.

## Project layout

```
src/main/java/com/sitcheck/occupancy/
  config/      Supabase connection properties, RestClient bean, CORS
  controller/  REST endpoints
  dto/         Request/response shapes (mirrors the old JSON contract)
  exception/   Centralized error handling
  service/     Business logic + the Supabase HTTP calls
```

## The old Node backend

The old `backend/` (Node) folder has been removed. It is still in the Git
history if it is ever needed.
