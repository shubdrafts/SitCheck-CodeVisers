# SitCheck — Live Occupancy Setup

Everything needed to get a fresh Supabase project running the live
YOLO → backend → phone occupancy pipeline, in order.

```
Camera / Test.mp4
      │
      ▼
sitcheck_detector.py        counts occupied vs vacant tables
      │  POST /api/occupancy/update
      ▼
Spring Boot (port 3000)     validates, holds the DB credential
      │  INSERT
      ▼
Supabase table_occupancy
      │  GET /api/occupancy?restaurantId=…
      ▼
Flutter app (Demo Mode)     polls every second
```

The detector never touches the database, and the phone never talks to the
detector. Everything meets in the middle at the Spring Boot service.

---

## Step 1 — Create the database

Supabase Dashboard → **SQL Editor** → New query → paste the whole of
`supabase/01_setup.sql` → **Run**.

It's idempotent, so re-running it is safe. At the end it prints a table
listing; all five rows should show `rowsecurity = true`.

Then run `supabase/04_private_profiles.sql` and
`supabase/05_protect_bookings.sql` the same way. They keep user details
private and stop outsiders changing bookings.

This creates: `profiles`, `restaurants`, `bookings`, `reviews`,
`table_occupancy`, the sign-up trigger that auto-creates a profile, the
`public_bookings` view, the `avatars` / `restaurants` storage buckets, and
all RLS policies.

> **Heads-up:** the RLS in this script is stricter than what your old
> project had. The previous policies let any signed-in user insert a
> restaurant, review, or booking owned by *someone else* — those are fixed.
> One visible consequence is in Step 2.

## Step 2 — Create an owner account, then seed a restaurant

1. Run the app (Step 5) and **sign up as a Restaurant Owner**.
2. Open `supabase/02_seed_demo_restaurant.sql`, put that account's email in
   the `owner_email` line near the top, and run it in the SQL Editor.

This step is needed because the app's built-in fallback tries to auto-seed
three mock restaurants with fabricated owner IDs. Under the corrected RLS
that insert is now rejected (correctly — it only ever worked because the
old policy allowed writing rows owned by anyone). Without this seed the app
falls back to showing in-memory mock data that never persists.

## Step 3 — Point the backend at the new project

Copy `backend-springboot/application-local.yml.example` to
`backend-springboot/application-local.yml` and fill in:

```yaml
supabase:
  url: https://your-project-ref.supabase.co
  key: your-service-role-key
```

**Use the `service_role` key here**, from Project Settings → API. Not the
anon key. `01_setup.sql` gives `table_occupancy` no insert policy on
purpose, so the anon key can't write occupancy — the anon key ships inside
the installed APK and can be pulled out of it, and previously anyone with
it could inject fake occupancy for any venue. The service role key bypasses
RLS, which is exactly what a trusted server should hold and what nothing
else should.

Keep that key server-side. Never in `supabase_config.dart`, never in the
Python detector, never committed.

Then start it:

```bash
cd backend-springboot
mvn spring-boot:run
```

Check it's alive: <http://localhost:3000/health> → `{"status":"ok",...}`

## Step 4 — Point the Flutter app at the new project

Edit `lib/src/config/supabase_config.dart`:

```dart
class SupabaseConfig {
  static const url = 'https://your-project-ref.supabase.co';
  static const anonKey = 'your-anon-key';   // anon key here, correctly
}
```

The app uses the **anon** key — that's the right key for a client, and the
RLS policies from Step 1 are what keep it safe.

## Step 5 — Run the app on your phone

No emulator needed:

```bash
# phone plugged in, USB debugging on
flutter devices                 # confirm it's listed
adb reverse tcp:3000 tcp:3000   # phone's localhost:3000 -> your PC
flutter pub get
flutter run -d <device-id>
```

`adb reverse` must be re-run after each replug or reboot. It's what makes
`http://localhost:3000` in `demo_screen.dart` reach your PC.

---

## Step 6 — Run the detector

```bash
cd YOLO/detection
pip install -r requirements.txt
```

### 6a. Check your model's class mapping FIRST

**Do not skip this.** Your two label files contradict each other:

| File | Says |
|---|---|
| `New YOLO/classes.txt` | `0 = empty`, `1 = occupied` |
| `New YOLO/data.yaml` | `0 = occupied`, `1 = unoccupied` |

Your two old scripts inherited that confusion and disagreed too —
`table_detector.py` counted class `1` as occupied while
`realtime_detector.py` counted class `0`. Whichever was wrong was silently
reporting **inverted** occupancy: a full restaurant showing as empty.

The new script doesn't guess. It reads the class names baked into the `.pt`
file, which is the only trustworthy source. Print them:

```bash
# demo model
python sitcheck_detector.py --model ../my_model/train/weights/best.pt --probe

# live model
python sitcheck_detector.py --model "../../New YOLO/runs/detect/sitcheck_model/weights/best.pt" --probe
```

It prints which class ids it will count as occupied vs vacant. If your
model's class names are non-obvious it exits with an error rather than
guessing, and you can force the mapping:

```bash
--occupied-class 1 --vacant-class 0
```

### 6b. Demo run (pre-recorded video)

```bash
python sitcheck_detector.py \
  --model  ../my_model/train/weights/best.pt \
  --source ../my_model/Test.mp4 \
  --loop --show
```

`--loop` restarts the video so the demo runs indefinitely; `--show` opens a
preview window with boxes drawn so you can confirm detections look right.
Open Demo Mode in the app and the numbers should move.

### 6c. Live run (real camera)

```bash
# IP camera / phone streaming app
python sitcheck_detector.py \
  --model  "../../New YOLO/runs/detect/sitcheck_model/weights/best.pt" \
  --source http://192.168.1.50:8080/video \
  --total-tables 6

# USB webcam
python sitcheck_detector.py --model best.pt --source 0 --total-tables 6
```

Set `--total-tables` to how many tables that camera actually covers. Pass
`--total-tables 0` instead to let the model derive the total from what it
detects each frame — better when tables move around, worse when part of the
room is out of frame.

### Useful flags

| Flag | Does |
|---|---|
| `--probe` | Print class mapping and exit |
| `--show` | Preview window with detections |
| `--loop` | Restart video when it ends |
| `--dry-run` | Print readings without sending them |
| `--interval 2.0` | Seconds between processed frames |
| `--smooth 3` | Median-smooth N readings to stop flicker |
| `--conf 0.5` | Detection confidence threshold |
| `--restaurant-id` | Feed id, one per camera |
| `--occupied-class` / `--vacant-class` | Force the mapping |

The detector only sends a reading when the numbers actually change, so a
quiet room produces almost no traffic. Pass `--always-send` to override.

---

## Going from demo to genuinely live

Three things separate the current demo from a real deployment:

**One feed per camera.** `--restaurant-id` defaults to
`demo-restaurant-123`, which is what the app's Demo screen reads. For real
venues give each camera its own id (a restaurant's UUID works fine) and
point the app at that id.

**Tune to your room.** `--total-tables` and `--conf` are the two that
matter. Start with `--show` and watch for a few minutes: if occupancy
flickers, raise `--smooth`; if tables get missed, lower `--conf`; if
shadows get detected as people, raise it.

**The main restaurant screens don't read this feed yet.** They derive
occupancy from the `tables` JSON on the `restaurants` row, which is driven
by bookings and the owner's manual toggles. Only Demo Mode reads
`table_occupancy`. Bridging the two — having the backend also write the
derived `occupancy_status` back onto the restaurant row — is the natural
next step, and worth doing once the detection numbers look trustworthy.

## Prune old readings

At a 2-second interval a single camera writes ~43k rows/day. Nothing reads
anything older than a day or two. `01_setup.sql` installs a cleanup
function; run it occasionally:

```sql
select public.prune_table_occupancy(7);   -- keep the last 7 days
```

Or enable `pg_cron` (Database → Extensions) and schedule it — there's a
ready-made snippet in the comments of `01_setup.sql`.

---

## If something doesn't work

| Symptom | Likely cause |
|---|---|
| Occupancy is exactly inverted | Class mapping. Re-run `--probe`, force with `--occupied-class` |
| Backend logs "Supabase rejected the occupancy write" | Using the anon key instead of service_role |
| App shows "Connection Error" on Demo | `adb reverse` not run, or backend not started |
| Detector prints "backend unreachable" | Spring Boot not running, or wrong `--backend-url` |
| Sign-up works but login can't find a profile | `01_setup.sql` wasn't run in full — the trigger is missing |
| Owner dashboard shows no restaurant | Step 2 seed not run, or email didn't match |
| Numbers jump around constantly | Raise `--smooth`, raise `--interval` |
| Detector exits complaining about class names | Your model's names aren't recognised — pass the mapping explicitly |
