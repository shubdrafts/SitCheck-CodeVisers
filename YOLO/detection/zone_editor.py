#!/usr/bin/env python3
"""
SitCheck zone editor - draw one polygon per table, once per camera.

    This is the setup step that REPLACES training a model per restaurant.
    A stock COCO-pretrained YOLO (yolo11n.pt) already detects 'person' with
    no training at all; what it cannot know is where YOUR tables are. You
    tell it that here, once, by drawing a polygon around each table. The
    result is a zones.json that sitcheck_detector.py reads with --zones.

    Coordinates are saved NORMALISED (0.0-1.0), so the same file keeps
    working if the stream resolution changes.

Controls
--------
    left click      add a point to the polygon you are drawing
    n / right click close the current polygon and start the next table
    u               undo the last point (or reopen the last finished table)
    d               delete the last finished table
    r               grab a fresh frame from the source
    s               save and quit
    q / Esc         quit without saving

Examples
--------
    Testing against the demo video:
        python zone_editor.py --source ../my_model/Test.mp4 --out zones.json

    Against the real camera:
        python zone_editor.py --source "rtsp://user:pass@192.168.1.50:554/s1" --out zones_venue2.json
"""

from __future__ import annotations

import argparse
import json
import os
import sys

try:
    import cv2
except ImportError:
    sys.exit("Missing OpenCV. Run:  pip install -r requirements.txt")

try:
    import numpy as np
except ImportError:
    sys.exit("Missing numpy (ships with opencv-python). Run:  pip install -r requirements.txt")


WINDOW = "SitCheck zone editor"

COLOUR_DONE = (0, 200, 0)
COLOUR_ACTIVE = (0, 165, 255)
COLOUR_TEXT = (255, 255, 255)


def open_source(source: str):
    """Same source handling as the detector: webcam index, file, or stream."""
    cap = cv2.VideoCapture(int(source)) if str(source).isdigit() else cv2.VideoCapture(source)
    try:
        cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)
    except Exception:
        pass
    return cap


def grab_frame(cap, warmup: int = 5):
    """
    Pull a frame worth drawing on.

    Live streams often hand back a stale or half-decoded first frame, so we
    read a few and keep the last good one.
    """
    frame = None
    for _ in range(max(1, warmup)):
        ok, candidate = cap.read()
        if ok and candidate is not None:
            frame = candidate
    return frame


def _as_int_array(polygon):
    return np.array(polygon, dtype="int32").reshape((-1, 1, 2))


def _centroid(polygon):
    xs = [p[0] for p in polygon]
    ys = [p[1] for p in polygon]
    return int(sum(xs) / len(xs)), int(sum(ys) / len(ys))


class Editor:
    def __init__(self, frame, existing=None):
        self.frame = frame
        self.height, self.width = frame.shape[:2]
        self.tables = list(existing or [])   # finished tables: list of [(x, y), ...] in pixels
        self.current = []                    # the polygon being drawn

    # -- mouse ----------------------------------------------------------
    def on_mouse(self, event, x, y, flags, _param):
        if event == cv2.EVENT_LBUTTONDOWN:
            self.current.append((x, y))
        elif event == cv2.EVENT_RBUTTONDOWN:
            self.finish_polygon()

    # -- editing --------------------------------------------------------
    def finish_polygon(self):
        if len(self.current) < 3:
            if self.current:
                print("  need at least 3 points for a table - keep clicking.")
            return
        self.tables.append(self.current)
        print("  table T%d saved (%d points)" % (len(self.tables), len(self.current)))
        self.current = []

    def undo_point(self):
        if self.current:
            self.current.pop()
        elif self.tables:
            # Reopen the last finished table so its points can be adjusted.
            self.current = self.tables.pop()
            print("  reopened table T%d" % (len(self.tables) + 1))

    def delete_last(self):
        if self.current:
            self.current = []
            print("  cleared the in-progress table")
        elif self.tables:
            self.tables.pop()
            print("  deleted table T%d" % (len(self.tables) + 1))

    # -- drawing --------------------------------------------------------
    def render(self):
        canvas = self.frame.copy()
        overlay = canvas.copy()

        for index, polygon in enumerate(self.tables):
            points = _as_int_array(polygon)
            cv2.fillPoly(overlay, [points], COLOUR_DONE)
            cv2.polylines(canvas, [points], True, COLOUR_DONE, 2)
            cx, cy = _centroid(polygon)
            cv2.putText(canvas, "T%d" % (index + 1), (cx - 12, cy + 6),
                        cv2.FONT_HERSHEY_SIMPLEX, 0.8, COLOUR_TEXT, 2, cv2.LINE_AA)

        cv2.addWeighted(overlay, 0.25, canvas, 0.75, 0, canvas)

        if self.current:
            points = _as_int_array(self.current)
            cv2.polylines(canvas, [points], False, COLOUR_ACTIVE, 2)
            for point in self.current:
                cv2.circle(canvas, point, 4, COLOUR_ACTIVE, -1)

        banner = ("tables: %d   L-click add | n close | u undo | d delete | "
                  "r reframe | s save | q quit" % len(self.tables))
        cv2.rectangle(canvas, (0, 0), (self.width, 30), (0, 0, 0), -1)
        cv2.putText(canvas, banner, (10, 21), cv2.FONT_HERSHEY_SIMPLEX,
                    0.52, COLOUR_TEXT, 1, cv2.LINE_AA)
        return canvas

    # -- output ---------------------------------------------------------
    def to_document(self, source, seats):
        tables = []
        for index, polygon in enumerate(self.tables):
            tables.append({
                "id": "t%d" % (index + 1),
                "label": "T%d" % (index + 1),
                "seats": seats,
                # Normalised so a resolution change does not invalidate this.
                "polygon": [[round(x / self.width, 6), round(y / self.height, 6)]
                            for x, y in polygon],
            })
        return {
            "version": 1,
            "source": source,
            "frame_size": [self.width, self.height],
            "tables": tables,
        }


def load_existing(path, width, height):
    """Reopen a saved zones.json so zones can be tweaked instead of redrawn."""
    if not path or not os.path.exists(path):
        return None
    try:
        with open(path, "r", encoding="utf-8") as handle:
            document = json.load(handle)
    except (OSError, ValueError) as exc:
        print("  could not read %s (%s) - starting empty." % (path, exc))
        return None

    tables = []
    for table in document.get("tables", []):
        polygon = [(int(x * width), int(y * height)) for x, y in table.get("polygon", [])]
        if len(polygon) >= 3:
            tables.append(polygon)
    if tables:
        print("  loaded %d existing table(s) from %s" % (len(tables), path))
    return tables


def parse_args():
    p = argparse.ArgumentParser(
        description="Draw table zones for the SitCheck detector",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    p.add_argument("--source", default=os.getenv("SITCHECK_SOURCE", "0"),
                   help="Video file, stream URL (rtsp://, http://), or webcam index")
    p.add_argument("--out", default="zones.json",
                   help="Where to write the zone file (re-opened for editing if it exists)")
    p.add_argument("--seats", type=int, default=4,
                   help="Seats recorded for every table (edit the JSON for per-table values)")
    p.add_argument("--model-hint", default="../../New YOLO/yolo11n.pt",
                   help="Only used to print the follow-up detector command")
    return p.parse_args()


def main():
    args = parse_args()

    cap = open_source(args.source)
    if not cap.isOpened():
        sys.exit("Could not open source: %s" % args.source)

    frame = grab_frame(cap)
    if frame is None:
        cap.release()
        sys.exit("Could not read a frame from: %s" % args.source)

    height, width = frame.shape[:2]
    print("Source opened at %dx%d. Draw one polygon per table." % (width, height))

    editor = Editor(frame, load_existing(args.out, width, height))

    cv2.namedWindow(WINDOW, cv2.WINDOW_NORMAL)
    cv2.resizeWindow(WINDOW, min(width, 1280), min(height, 720))
    cv2.setMouseCallback(WINDOW, editor.on_mouse)

    saved = False
    while True:
        cv2.imshow(WINDOW, editor.render())
        key = cv2.waitKey(20) & 0xFF

        if key in (ord("q"), 27):            # q / Esc
            break
        if key == ord("n"):
            editor.finish_polygon()
        elif key == ord("u"):
            editor.undo_point()
        elif key == ord("d"):
            editor.delete_last()
        elif key == ord("r"):
            fresh = grab_frame(cap)
            if fresh is not None:
                editor.frame = fresh
                print("  grabbed a fresh frame")
            else:
                print("  could not grab a new frame (end of file?)")
        elif key == ord("s"):
            editor.finish_polygon()          # do not silently drop a half-drawn table
            if not editor.tables:
                print("  nothing to save - draw at least one table first.")
                continue
            document = editor.to_document(args.source, args.seats)
            with open(args.out, "w", encoding="utf-8") as handle:
                json.dump(document, handle, indent=2)
            print("\nSaved %d table(s) to %s" % (len(editor.tables), args.out))
            print("Next:")
            print('  python sitcheck_detector.py --model "%s" --source "%s" --zones %s --show'
                  % (args.model_hint, args.source, args.out))
            saved = True
            break

    cap.release()
    cv2.destroyAllWindows()
    if not saved:
        print("Exited without saving.")


if __name__ == "__main__":
    main()
