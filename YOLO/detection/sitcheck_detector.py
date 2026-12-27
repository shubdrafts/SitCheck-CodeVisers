#!/usr/bin/env python3
"""
SitCheck live table-occupancy detector.

Replaces the old table_detector.py (video/demo) and realtime_detector.py
(RTSP/live) with a single script that handles both, and fixes the two
things that made those fragile:

  1. CLASS IDS WERE HARDCODED, AND THE TWO SCRIPTS DISAGREED.
     table_detector.py treated class 1 as "occupied"; realtime_detector.py
     treated class 0 as "occupied". Your label files disagree too -
     "New YOLO/classes.txt" lists   0=empty, 1=occupied
     "New YOLO/data.yaml"   lists   0=occupied, 1=unoccupied
     Guessing wrong silently inverts your entire occupancy readout.
     This script never guesses: it reads the class names baked into the
     .pt file (model.names) and maps them by NAME. Run with --probe to
     print exactly what your model reports.

  2. IT HELD DATABASE CREDENTIALS.
     The old scripts wrote to Supabase directly with an API key. This one
     posts to the SitCheck Spring Boot backend, which owns the database
     credentials. No keys live here any more.

Usage
-----
  # See what classes your model actually has (do this first, once):
  python sitcheck_detector.py --model ../my_model/train/weights/best.pt --probe

  # Demo: replay the test video on a loop
  python sitcheck_detector.py \
      --model  ../my_model/train/weights/best.pt \
      --source ../my_model/Test.mp4 --loop --show

  # Live: IP camera / phone camera
  python sitcheck_detector.py \
      --model  "../../New YOLO/runs/detect/sitcheck_model/weights/best.pt" \
      --source http://192.168.1.50:8080/video

  # Live: USB webcam (device index 0)
  python sitcheck_detector.py --model best.pt --source 0

Two modes
---------
  CLASS MODE (default) - a model trained for THIS venue, whose own classes
  say whether a table is occupied. Accurate where it was trained, but every
  new restaurant needs new footage, new labels and a new training run.

  ZONE MODE (--zones) - a stock COCO model (yolo11n.pt) detects PEOPLE,
  which needs no training at all, and owner-drawn polygons say where the
  tables are. Onboarding a venue becomes "draw N polygons" instead of
  "train a model", and because each polygon is one table you also get
  PER-TABLE status rather than only a headline count.

  # 1. draw the zones once per camera
  python zone_editor.py --source ../my_model/Test.mp4 --out zones.json

  # 2. run against them - no training involved
  python sitcheck_detector.py --model "../../New YOLO/yolo11n.pt"       --zones zones.json --source ../my_model/Test.mp4 --loop --show

  # 3. same thing against the real camera
  python sitcheck_detector.py --model "../../New YOLO/yolo11n.pt"       --zones zones_venue2.json --source "rtsp://user:pass@192.168.1.50:554/s1" --show

  Zone mode caveats worth knowing before demo day: someone STANDING beside
  a table counts as occupying it (--smooth and the seat-shaped polygon both
  help); a near-eye-level camera makes far tables overlap near ones in the
  image, so mount high; and an empty table covered in bags reads as free.
"""

from __future__ import annotations

import argparse
import json
import os
import statistics
import sys
import time
from collections import deque
from datetime import datetime

try:
    import cv2
except ImportError:
    sys.exit("Missing OpenCV. Run:  pip install -r requirements.txt")

try:
    import numpy as np
except ImportError:
    sys.exit("Missing numpy (ships with opencv-python). Run:  pip install -r requirements.txt")

try:
    import requests
except ImportError:
    sys.exit("Missing requests. Run:  pip install -r requirements.txt")

try:
    from ultralytics import YOLO
except ImportError:
    sys.exit("Missing ultralytics. Run:  pip install -r requirements.txt")

try:
    from dotenv import load_dotenv
    load_dotenv()
except ImportError:
    pass  # .env support is optional


# --------------------------------------------------------------------------
# Class-name mapping
# --------------------------------------------------------------------------
# Matched on the FULL normalised name, never a substring - "unoccupied"
# contains "occupied", so substring matching would invert the result.
# _normalise() strips underscores/hyphens/spaces first, so "occupied_table"
# arrives here as "occupiedtable". Both bare and "...table" spellings are
# listed because different training runs label them differently - the
# Hotel Samruddhi model uses empty_table / occupied_table.
OCCUPIED_NAMES = {
    "occupied", "full", "taken", "busy", "seated", "inuse",
    "occupiedtable", "tableoccupied", "fulltable", "busytable", "seatedtable",
}
VACANT_NAMES = {
    "unoccupied", "empty", "vacant", "free", "available", "open",
    "emptytable", "tableempty", "vacanttable", "unoccupiedtable",
    "freetable", "availabletable", "opentable",
}


def _normalise(name: str) -> str:
    return name.strip().lower().replace("_", "").replace("-", "").replace(" ", "")


def resolve_classes(model, occupied_override=None, vacant_override=None):
    """
    Work out which class index means 'occupied' and which means 'vacant',
    using the names stored inside the model file.

    Returns (occupied_ids: set[int], vacant_ids: set[int], names: dict).
    """
    names = model.names
    if isinstance(names, list):
        names = {i: n for i, n in enumerate(names)}

    occupied_ids, vacant_ids, unknown = set(), set(), []

    for idx, raw in names.items():
        norm = _normalise(str(raw))
        if norm in OCCUPIED_NAMES:
            occupied_ids.add(int(idx))
        elif norm in VACANT_NAMES:
            vacant_ids.add(int(idx))
        else:
            unknown.append((idx, raw))

    def apply_override(override, target, other):
        """Override may be a class index or a class name."""
        if override is None:
            return
        target.clear()
        for token in str(override).split(","):
            token = token.strip()
            if not token:
                continue
            if token.isdigit():
                idx = int(token)
            else:
                matches = [i for i, n in names.items()
                           if _normalise(str(n)) == _normalise(token)]
                if not matches:
                    sys.exit(f"--override: no class named '{token}' in {names}")
                idx = int(matches[0])
            target.add(idx)
            other.discard(idx)

    apply_override(occupied_override, occupied_ids, vacant_ids)
    apply_override(vacant_override, vacant_ids, occupied_ids)

    if not occupied_ids:
        print("\n!! Could not tell which class means 'occupied'.", file=sys.stderr)
        print(f"   Model classes: {names}", file=sys.stderr)
        if unknown:
            print(f"   Unrecognised names: {unknown}", file=sys.stderr)
        print("   Re-run with an explicit mapping, e.g.:", file=sys.stderr)
        print("     --occupied-class 1 --vacant-class 0", file=sys.stderr)
        print("     --occupied-class occupied --vacant-class empty\n", file=sys.stderr)
        sys.exit(2)

    return occupied_ids, vacant_ids, names


# --------------------------------------------------------------------------
# Zone mode
# --------------------------------------------------------------------------
# The alternative to training a custom occupied/empty model per venue.
#
# A stock COCO model already knows what a PERSON is, everywhere, with no
# training. What it cannot know is where this restaurant's tables are - so
# zone_editor.py records that once per camera as polygons, and a table
# counts as occupied when a person's anchor point falls inside its polygon.
#
# Onboarding a new restaurant becomes "draw N polygons" instead of
# "record footage, label it, train, validate". It also yields PER-TABLE
# status, which a whole-frame count never can - that is what lets the
# camera drive the app's table grid rather than just a headline number.
PERSON_NAMES = {"person", "people", "human"}


class TableZone:
    """One table's polygon, in pixel coordinates for the current frame size."""

    def __init__(self, table_id, label, seats, polygon_norm):
        self.id = table_id
        self.label = label
        self.seats = seats
        self.polygon_norm = polygon_norm
        self._scaled_for = None
        self._polygon_px = None

    def polygon_px(self, width, height):
        """Polygons are stored normalised, so they survive a resolution change."""
        if self._scaled_for != (width, height):
            points = [(x * width, y * height) for x, y in self.polygon_norm]
            self._polygon_px = np.array(points, dtype=np.float32)
            self._scaled_for = (width, height)
        return self._polygon_px

    def contains(self, point, width, height):
        return cv2.pointPolygonTest(self.polygon_px(width, height), point, False) >= 0


def load_zones(path):
    """Read a zones.json produced by zone_editor.py."""
    try:
        with open(path, "r", encoding="utf-8") as handle:
            document = json.load(handle)
    except OSError as exc:
        sys.exit("Could not read zone file %s: %s" % (path, exc))
    except ValueError as exc:
        sys.exit("Zone file %s is not valid JSON: %s" % (path, exc))

    zones = []
    for index, table in enumerate(document.get("tables", [])):
        polygon = table.get("polygon") or []
        if len(polygon) < 3:
            print("  skipping table %s: needs at least 3 points" % table.get("id", index),
                  file=sys.stderr)
            continue
        zones.append(TableZone(
            table.get("id", "t%d" % (index + 1)),
            table.get("label", "T%d" % (index + 1)),
            int(table.get("seats", 4)),
            [(float(x), float(y)) for x, y in polygon],
        ))

    if not zones:
        sys.exit("No usable tables in %s - draw some with zone_editor.py first." % path)
    return zones


def resolve_person_classes(model, override=None):
    """Find which class id(s) mean 'person' in whatever model was loaded."""
    names = model.names
    if isinstance(names, list):
        names = {i: n for i, n in enumerate(names)}

    if override is not None:
        ids = set()
        for token in str(override).split(","):
            token = token.strip()
            if not token:
                continue
            if token.isdigit():
                ids.add(int(token))
            else:
                matches = [i for i, n in names.items()
                           if _normalise(str(n)) == _normalise(token)]
                if not matches:
                    sys.exit("--person-class: no class named '%s' in %s" % (token, names))
                ids.add(int(matches[0]))
        return ids, names

    ids = {int(i) for i, n in names.items() if _normalise(str(n)) in PERSON_NAMES}
    if not ids:
        sys.exit(
            "This model has no 'person' class (%s).\n"
            "Zone mode needs a model that detects people - the stock "
            "yolo11n.pt / yolov8n.pt weights do.\n"
            "Or name the class explicitly with --person-class." % names
        )
    return ids, names


def anchor_point(box_xyxy, mode):
    """
    Where on a person's bounding box we test against the polygons.

    'bottom' (default) is the feet - the point actually standing on the
    floor plane, which is what a floor-plan polygon describes. 'center'
    behaves better for a near-overhead camera where feet are hidden under
    the table.
    """
    x1, y1, x2, y2 = box_xyxy
    if mode == "center":
        return ((x1 + x2) / 2.0, (y1 + y2) / 2.0)
    return ((x1 + x2) / 2.0, float(y2))


def draw_zones(frame, zones, occupied_flags):
    """Overlay each table's polygon, green when free and red when occupied."""
    height, width = frame.shape[:2]
    overlay = frame.copy()
    for zone, is_occupied in zip(zones, occupied_flags):
        polygon = zone.polygon_px(width, height).astype("int32").reshape((-1, 1, 2))
        colour = (0, 0, 255) if is_occupied else (0, 200, 0)
        cv2.fillPoly(overlay, [polygon], colour)
        cv2.polylines(frame, [polygon], True, colour, 2)
        cx = int(zone.polygon_px(width, height)[:, 0].mean())
        cy = int(zone.polygon_px(width, height)[:, 1].mean())
        cv2.putText(frame, zone.label, (cx - 14, cy + 6),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.7, (255, 255, 255), 2, cv2.LINE_AA)
    cv2.addWeighted(overlay, 0.25, frame, 0.75, 0, frame)
    return frame


# --------------------------------------------------------------------------
# Backend publishing
# --------------------------------------------------------------------------
class Publisher:
    """POSTs readings to the Spring Boot backend, with backoff and de-duping."""

    def __init__(self, base_url: str, restaurant_id: str, dry_run: bool = False,
                 dedupe: bool = False, override_bookings: bool = False):
        self.url = base_url.rstrip("/") + "/api/occupancy/update"
        self.restaurant_id = restaurant_id
        self.dry_run = dry_run
        self.override_bookings = override_bookings
        # Off by default: every line printed below is also POSTed, so what
        # the console shows and what the app shows stay in lockstep. Skipping
        # unchanged readings saved database rows but made the app look frozen
        # whenever the count held steady for a while.
        self.dedupe = dedupe
        self.session = requests.Session()
        self._last_payload = None
        self._fail_streak = 0
        self._warned_down = False

    def publish(self, occupied: int, vacant: int, total: int) -> None:
        payload = {
            "restaurant_id": self.restaurant_id,
            "occupied": occupied,
            "vacant": vacant,
            "total": total,
            "override_bookings": self.override_bookings,
        }

        signature = (occupied, vacant, total)
        if self.dedupe and signature == self._last_payload:
            return

        if self.dry_run:
            print(f"    [dry-run] would POST {payload}")
            self._last_payload = signature
            return

        try:
            resp = self.session.post(self.url, json=payload, timeout=4)
            if resp.status_code >= 400:
                print(f"    backend rejected reading ({resp.status_code}): "
                      f"{resp.text[:200]}")
                return
            self._last_payload = signature
            if self._fail_streak:
                print("    backend reachable again.")
            self._fail_streak = 0
            self._warned_down = False
        except requests.RequestException as exc:
            self._fail_streak += 1
            if not self._warned_down:
                print(f"    backend unreachable at {self.url} ({exc.__class__.__name__}). "
                      f"Is the Spring Boot service running? Continuing to retry quietly.")
                self._warned_down = True
            # Ease off after repeated failures so we don't hammer a dead port.
            time.sleep(min(self._fail_streak, 5))


# --------------------------------------------------------------------------
# Video source
# --------------------------------------------------------------------------
def open_source(source: str):
    """Accepts a webcam index ('0'), a file path, or a stream URL."""
    if str(source).isdigit():
        cap = cv2.VideoCapture(int(source))
    else:
        cap = cv2.VideoCapture(source)
    # Keep latency low on live streams by not letting frames pile up.
    try:
        cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)
    except Exception:
        pass
    return cap


def is_stream(source: str) -> bool:
    s = str(source)
    return s.isdigit() or s.startswith(("rtsp://", "http://", "https://"))


# --------------------------------------------------------------------------
# Main loop
# --------------------------------------------------------------------------
def run(args) -> None:
    if not os.path.exists(args.model):
        sys.exit(f"Model not found: {args.model}")

    print(f"Loading model: {args.model}")
    model = YOLO(args.model)

    zones = None
    occupied_ids = vacant_ids = person_ids = None

    if args.zones:
        # Zone mode: count PEOPLE inside owner-drawn table polygons. No
        # custom training is involved - see the "Zone mode" section above.
        zones = load_zones(args.zones)
        person_ids, names = resolve_person_classes(model, args.person_class)
        # Deliberately not dumping every class: a stock COCO model has 80 of
        # them and only the person class matters here.
        print(f"  model classes      : {len(names)} "
              f"({'COCO pretrained' if len(names) >= 80 else 'custom'})")
        print(f"  -> person class(es): {sorted(person_ids)} "
              f"({[names[i] for i in sorted(person_ids)]})")
        print(f"  -> tables in zones : {len(zones)} "
              f"({', '.join(z.label for z in zones)})")
        print(f"  -> anchor point    : {args.anchor}")
        if args.probe:
            print("--probe given, exiting without running detection.")
            return
    else:
        occupied_ids, vacant_ids, names = resolve_classes(
            model, args.occupied_class, args.vacant_class
        )

        print(f"  model classes     : {names}")
        print(f"  -> counted OCCUPIED: {sorted(occupied_ids)} "
              f"({[names[i] for i in sorted(occupied_ids)]})")
        print(f"  -> counted VACANT  : {sorted(vacant_ids)} "
              f"({[names[i] for i in sorted(vacant_ids)]})")

        if args.probe:
            print("\n--probe given, exiting without running detection.")
            print("If the OCCUPIED/VACANT split above looks wrong, re-run with "
                  "--occupied-class / --vacant-class.")
            return

    publisher = Publisher(args.backend_url, args.restaurant_id,
                          dry_run=args.dry_run, dedupe=args.dedupe,
                          override_bookings=args.override_bookings)

    live = is_stream(args.source)
    print(f"Opening source: {args.source} ({'live stream' if live else 'file'})")
    cap = open_source(args.source)
    if not cap.isOpened():
        sys.exit(f"Could not open source: {args.source}")

    # Smooth over the last N readings so a single bad frame doesn't make
    # the app flicker between states.
    window = deque(maxlen=max(1, args.smooth))
    # Zone mode also smooths PER TABLE, so someone walking past a table for
    # a single sample does not flip it to occupied.
    zone_window = deque(maxlen=max(1, args.smooth))
    zone_flags = [False] * len(zones) if zones else []
    last_infer = 0.0
    reconnects = 0

    print(f"Publishing to {publisher.url} as restaurant_id='{args.restaurant_id}'")
    print(f"Sampling every {args.interval}s, confidence >= {args.conf}, "
          f"smoothing over {window.maxlen} reading(s). Ctrl+C to stop.\n")

    try:
        while True:
            ok, frame = cap.read()

            if not ok:
                if not live and args.loop:
                    cap.set(cv2.CAP_PROP_POS_FRAMES, 0)   # rewind demo video
                    continue
                if not live:
                    print("End of video.")
                    break
                # Live stream dropped - reconnect with backoff.
                reconnects += 1
                wait = min(2 ** min(reconnects, 5), 30)
                print(f"Lost stream, reconnecting in {wait}s (attempt {reconnects})...")
                cap.release()
                time.sleep(wait)
                cap = open_source(args.source)
                continue

            reconnects = 0

            now = time.time()
            if now - last_infer < args.interval:
                # Drop frames between samples; on a live feed this also
                # keeps us near real-time instead of falling behind.
                continue
            last_infer = now

            results = model(frame, conf=args.conf, verbose=False)

            if zones:
                # --- zone mode -------------------------------------------
                height, width = frame.shape[:2]
                people = []
                for result in results:
                    for box in result.boxes:
                        if int(box.cls[0]) in person_ids:
                            people.append(anchor_point(
                                [float(v) for v in box.xyxy[0]], args.anchor))

                hits = [any(zone.contains(point, width, height) for point in people)
                        for zone in zones]
                zone_window.append(hits)

                # Majority vote per table across the smoothing window.
                votes = len(zone_window)
                zone_flags = [
                    sum(sample[i] for sample in zone_window) * 2 > votes
                    for i in range(len(zones))
                ]

                s_tot = len(zones)
                s_occ = sum(1 for flag in zone_flags if flag)
                s_vac = s_tot - s_occ

                stamp = datetime.now().strftime("%H:%M:%S")
                free = [z.label for z, flag in zip(zones, zone_flags) if not flag]
                print(f"[{stamp}] occupied={s_occ}  vacant={s_vac}  total={s_tot}"
                      f"   free: {', '.join(free) if free else '-'}")
                publisher.publish(s_occ, s_vac, s_tot)

                if args.show:
                    annotated = results[0].plot()
                    annotated = draw_zones(annotated, zones, zone_flags)
                    cv2.putText(annotated, f"occupied {s_occ} / {s_tot}",
                                (12, 34), cv2.FONT_HERSHEY_SIMPLEX, 1.0,
                                (0, 0, 255), 2, cv2.LINE_AA)
                    cv2.imshow("SitCheck", annotated)
                    if cv2.waitKey(1) & 0xFF == ord("q"):
                        break
                continue

            occupied = vacant = 0
            for result in results:
                for box in result.boxes:
                    cls = int(box.cls[0])
                    if cls in occupied_ids:
                        occupied += 1
                    elif cls in vacant_ids:
                        vacant += 1

            # Decide the totals.
            if args.total_tables:
                # Fixed layout: trust the configured count, derive vacancy.
                total = args.total_tables
                occupied = min(occupied, total)
                vacant = total - occupied
            else:
                # Auto: the model sees every table, occupied or not.
                total = occupied + vacant
                if total == 0:
                    # Nothing detected at all - likely a blocked or dark
                    # frame. Skip rather than publishing a bogus all-zero.
                    if args.show:
                        cv2.imshow("SitCheck", results[0].plot())
                        cv2.waitKey(1)
                    continue

            window.append((occupied, vacant, total))
            s_occ = int(statistics.median(w[0] for w in window))
            s_vac = int(statistics.median(w[1] for w in window))
            s_tot = int(statistics.median(w[2] for w in window))
            # Keep the published triple internally consistent after smoothing.
            s_tot = max(s_tot, s_occ + s_vac)
            s_vac = s_tot - s_occ

            stamp = datetime.now().strftime("%H:%M:%S")
            print(f"[{stamp}] occupied={s_occ}  vacant={s_vac}  total={s_tot}")
            publisher.publish(s_occ, s_vac, s_tot)

            if args.show:
                annotated = results[0].plot()
                cv2.putText(annotated,
                            f"occupied {s_occ} / {s_tot}",
                            (12, 34), cv2.FONT_HERSHEY_SIMPLEX, 1.0,
                            (0, 0, 255), 2, cv2.LINE_AA)
                cv2.imshow("SitCheck", annotated)
                if cv2.waitKey(1) & 0xFF == ord("q"):
                    break

    except KeyboardInterrupt:
        print("\nStopped.")
    finally:
        cap.release()
        if args.show:
            cv2.destroyAllWindows()


def parse_args():
    p = argparse.ArgumentParser(
        description="SitCheck YOLO table-occupancy detector",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    p.add_argument("--model", required=True,
                   help="Path to the trained .pt weights")
    p.add_argument("--source", default=os.getenv("SITCHECK_SOURCE", "0"),
                   help="Video file path, stream URL (rtsp://, http://), "
                        "or webcam index like 0")
    p.add_argument("--backend-url",
                   default=os.getenv("SITCHECK_BACKEND_URL", "http://localhost:3000"),
                   help="Base URL of the Spring Boot occupancy service")
    p.add_argument("--restaurant-id",
                   default=os.getenv("SITCHECK_RESTAURANT_ID", "demo-restaurant-123"),
                   help="Feed identifier stored on each reading")
    p.add_argument("--total-tables", type=int,
                   default=int(os.getenv("SITCHECK_TOTAL_TABLES", "3")),
                   help="Known number of tables in view. Pass 0 to derive "
                        "the total from what the model detects each frame")
    p.add_argument("--conf", type=float, default=0.5,
                   help="Confidence threshold")
    p.add_argument("--interval", type=float, default=2.0,
                   help="Seconds between processed frames")
    p.add_argument("--smooth", type=int, default=3,
                   help="Median-smooth over this many readings")
    p.add_argument("--loop", action="store_true",
                   help="Restart the video when it ends (demo mode)")
    p.add_argument("--show", action="store_true",
                   help="Open a preview window with detections drawn")
    p.add_argument("--probe", action="store_true",
                   help="Print the model's class mapping and exit")
    p.add_argument("--dry-run", action="store_true",
                   help="Print readings without POSTing them")
    p.add_argument("--override-bookings", action="store_true",
                   help="Demo video only: show the video's values even on "
                        "booked tables while it runs. Do not use with a real "
                        "camera, where a booked table must stay reserved")
    p.add_argument("--dedupe", action="store_true",
                   help="Skip POSTing a reading identical to the previous "
                        "one. Off by default so the app tracks the console "
                        "line for line")
    # Kept so older commands and scripts keep working; sending every reading
    # is now the default, so this is a no-op.
    p.add_argument("--always-send", action="store_true",
                   help=argparse.SUPPRESS)
    p.add_argument("--occupied-class", default=None,
                   help="Force which class id(s)/name(s) mean occupied, "
                        "comma separated")
    p.add_argument("--vacant-class", default=None,
                   help="Force which class id(s)/name(s) mean vacant, "
                        "comma separated")

    # --- zone mode --------------------------------------------------------
    p.add_argument("--zones", default=os.getenv("SITCHECK_ZONES") or None,
                   help="Path to a zones.json from zone_editor.py. Switches "
                        "to zone mode: count PEOPLE inside per-table polygons "
                        "using a stock COCO model, instead of relying on a "
                        "custom occupied/empty model trained for this venue")
    p.add_argument("--person-class", default=None,
                   help="Zone mode: class id/name that means a person "
                        "(auto-detected from the model when omitted)")
    p.add_argument("--anchor", choices=("bottom", "center"), default="bottom",
                   help="Zone mode: which point of a person's box is tested "
                        "against the polygons. 'bottom' = feet on the floor "
                        "plane; 'center' suits a near-overhead camera")
    return p.parse_args()


if __name__ == "__main__":
    run(parse_args())
