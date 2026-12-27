# SitCheck

**Know Before You Go** — live restaurant table occupancy from a camera feed, with
booking, for diners and restaurant owners.

A YOLO model watches a camera (or a video file), counts occupied vs. empty
tables, and pushes the numbers through a Spring Boot service into Supabase.
The Flutter app shows them live: the diner feed, the map markers, the owner
dashboard and the availability donut all follow the camera.

```
Camera / demo video
      │
      ▼
sitcheck_detector.py        counts occupied vs vacant tables
      │  POST /api/occupancy/update
      ▼
Spring Boot (port 3000)     validates, holds the DB credentials,
      │                     mirrors the reading onto the restaurant row
      ▼
Supabase (Postgres + RLS)
      │
      ▼
Flutter app                 diner feed, map, owner dashboard, bookings
```

## Stack

| Layer | Tech |
|---|---|
| App | Flutter 3.35 / Dart 3.9, `provider` |
| Auth, DB, storage, realtime | Supabase (Postgres + Row Level Security) |
| Occupancy & directions API | Spring Boot 3.3 / Java 21 |
| Detection | Ultralytics YOLO + OpenCV (Python 3.11) |
| Maps | `flutter_map` + OpenStreetMap tiles (no API key). Routing via the backend: Google Routes when configured, keyless OSRM otherwise |
| Payments | Razorpay (test mode) |

---

## What you need

- Flutter 3.35+ · Java 21 · Maven 3.9+ · Python 3.11+
- A Supabase project (free tier is fine)
- A Google Maps key is **optional** — the map uses OpenStreetMap and routing
  falls back to the keyless OSRM router
- A Razorpay **test** key id (optional — booking works without it)

> **Not in this repo:** trained model weights (`*.pt`) and demo footage
> (`*.mp4`) are gitignored because of their size. See
> [Detector assets](#detector-assets) below.

---

## Team members: quick setup

You share the team's existing database, so **do not run any SQL file**.

1. Clone the repo and install everything (step 1 below), then run
   `git config core.hooksPath .githooks` to block accidental key commits.
2. Get `keys.properties` privately from the project owner, put it in the project
   folder, then run `python tool\apply_keys.py`.
3. To run the demo video too, get `best.pt` and `Demo.mp4` and place them as
   shown in [Detector assets](#detector-assets).
4. Double-click `start_services.bat`. It builds the backend the first time, then
   starts the backend and the video.

Only one person should run the video at a time: everyone writes to the same
live tables.

`SUPABASE_SERVICE_ROLE_KEY` gives full access to the database. Never post it in
a group chat, a commit, or a screenshot. You only need it to run the backend.

---

## First-time setup

**1. Clone and install dependencies**

```bash
git clone https://github.com/shubdrafts/SitCheck-CodeVisers.git
cd SitCheck-CodeVisers
flutter pub get
```

```bash
python -m venv .venv
```

```bash
.venv\Scripts\pip.exe install -r YOLO\detection\requirements.txt
```

**2. Create the database** (new Supabase project only; team members skip this)

In the Supabase dashboard → SQL Editor, run in order:

1. `supabase/01_setup.sql` — tables, RLS policies, storage buckets, realtime
2. Launch the app and **sign up as a Restaurant Owner**
3. `supabase/02_seed_demo_restaurant.sql` — put your owner email on line 25 first

4. `supabase/04_private_profiles.sql` — keeps emails and phone numbers private
5. `supabase/05_protect_bookings.sql` — stops outsiders changing bookings

If image uploads are ever refused with a row-level-security error, run
`supabase/03_fix_storage_policies.sql`.

**3. Add your keys — one file, one command**

```bash
copy keys.properties.example keys.properties
```

Fill in `keys.properties`, then:

```bash
python tool\apply_keys.py
```

That stamps your keys into all six places the build reads them from (Dart
config ×2, Android XML, iOS plist, web HTML, Spring Boot YAML). **Never edit
those files by hand.** `keys.properties` is gitignored.

No Google Cloud setup is required. Map tiles come from OpenStreetMap and
routing falls back to OSRM, both keyless. If you *do* set
`GOOGLE_MAPS_SERVER_KEY` (Routes API enabled), the backend prefers Google and
silently falls back to OSRM when it fails.

**4. Build the backend**

```bash
cd backend-springboot && mvn clean package && cd ..
```

### Detector assets

Model weights and video are not tracked. Put them here:

```
YOLO/samruddhi_model/best.pt     trained weights
YOLO/media/Demo.mp4              demo footage
```

Check the class mapping once — the detector matches class names, never
indices, so an inverted readout is impossible:

```bash
.venv\Scripts\python.exe YOLO\detection\sitcheck_detector.py --model YOLO\samruddhi_model\best.pt --probe
```

If the files are missing, `run_detector.bat` falls back to the older model and
`Test.mp4`, so the demo still runs.

---

## Running it

Shortcut: `start_services.bat` does steps 1 and 2. By hand, use four terminals,
in this order.

**1. Backend** — must `cd` first; it reads `./application-local.yml`

```bash
cd backend-springboot && java -jar target\occupancy-service.jar
```

**2. Detector**

```bash
run_detector.bat
```

**3. Physical Android device** — re-run `adb reverse` after every replug

```bash
adb reverse tcp:3000 tcp:3000
```

```bash
flutter run -d <device-id>
```

**4. Chrome** (optional; no `adb reverse` needed)

```bash
flutter run -d chrome
```

### Demo sequence

Start the backend, start the detector, and watch the numbers move in the app.
While the video plays, its values override everything, including bookings. Click
the video window and press **q** to stop: every table goes back to how it was
just before the video started. If the window was closed instead, run
`reset_demo.bat` while the backend is still running.

For a real camera, remove `--override-bookings` from `run_detector.bat` so that
booked tables stay `reserved`.

---

## Before you commit

Your real keys get stamped into tracked files. Scrub them first:

```bash
python tool\apply_keys.py --restore
```

```bash
git add -A && git commit -m "your message" && git push
```

```bash
python tool\apply_keys.py
```

As a backstop, a `pre-commit` hook blocks commits that contain a real secret key
or a private key file. Turn it on once per laptop:

```bash
git config core.hooksPath .githooks
```

---

## Notes and limitations

- **Payments are a demo.** No server-side order creation and no signature
  verification, so a returned payment id proves the checkout sheet reported
  success, not that money was captured. Test mode only. Razorpay is
  Android/iOS only — on Chrome a booking completes unpaid.
- **The app talks to Supabase directly** for auth, restaurants, bookings and
  reviews. Authorization is enforced by Row Level Security in the database,
  not in the client. The Spring Boot service exists so the `service_role`
  key never ships inside the app.
- **Two detector modes.** A model trained for one venue (`--model`), or zone
  mode (`--zones`) which uses a stock COCO model plus polygons drawn once per
  camera with `zone_editor.py` — no training required, and it gives per-table
  status rather than only a count.
