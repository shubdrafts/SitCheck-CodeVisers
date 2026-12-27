#!/usr/bin/env python3
"""
Stamp keys.properties into every file the build actually reads.

    python tool/apply_keys.py            # apply
    python tool/apply_keys.py --check    # report only, change nothing

WHY THIS EXISTS
---------------
The same handful of keys are consumed by four different toolchains, and
none of them can read a Dart constant:

    Dart      lib/src/config/supabase_config.dart      Supabase url + anon
    Dart      lib/src/config/razorpay_config.dart      Razorpay key id
    Android   .../res/values/google_maps_api.xml       Maps key (native)
    iOS       ios/Runner/Info.plist                    Maps key (native)
    Web       web/index.html                           Maps JS API key
    Java      backend-springboot/application-local.yml Supabase service role

So keys.properties is the single source of truth and this script pushes
it outwards. Re-running is safe: it rewrites values in place and reports
what changed. Nothing here is generated from scratch, so the files stay
readable and diffable.
"""

from __future__ import annotations

import argparse
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KEYS_FILE = os.path.join(ROOT, "keys.properties")

PLACEHOLDER_MARKERS = ("PASTE_YOUR", "YOUR_API_KEY", "YOUR_GOOGLE_MAPS_API_KEY")


# ---------------------------------------------------------------------
# keys.properties
# ---------------------------------------------------------------------
def load_keys(path):
    if not os.path.exists(path):
        sys.exit(
            "keys.properties not found at %s\n"
            "Copy keys.properties.example to keys.properties and fill it in." % path
        )

    values = {}
    with open(path, "r", encoding="utf-8") as handle:
        for raw in handle:
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            name, _, value = line.partition("=")
            values[name.strip()] = value.strip()
    return values


def validate(keys):
    """Catch the mistakes that produce a silently broken build."""
    problems = []
    warnings = []

    required = [
        "SUPABASE_URL",
        "SUPABASE_ANON_KEY",
        "GOOGLE_MAPS_API_KEY",
        "RAZORPAY_KEY_ID",
    ]
    for name in required:
        if not keys.get(name):
            problems.append("%s is missing or empty" % name)

    url = keys.get("SUPABASE_URL", "")
    if url and not url.startswith("https://"):
        problems.append("SUPABASE_URL should start with https://")

    anon = keys.get("SUPABASE_ANON_KEY", "")
    if anon and not anon.startswith(("eyJ", "sb_publishable_")):
        warnings.append(
            "SUPABASE_ANON_KEY does not look like an anon key "
            "(expected eyJ... or sb_publishable_...)"
        )
    if anon and '"role":"service_role"' in _decode_jwt_payload(anon):
        problems.append(
            "SUPABASE_ANON_KEY is a SERVICE ROLE key. That bypasses RLS and "
            "must never ship inside the app."
        )

    service = keys.get("SUPABASE_SERVICE_ROLE_KEY", "")
    if service and not _is_placeholder(service):
        if '"role":"anon"' in _decode_jwt_payload(service):
            problems.append(
                "SUPABASE_SERVICE_ROLE_KEY is an ANON key. The backend cannot "
                "write occupancy with it - table_occupancy has no insert policy."
            )

    razorpay = keys.get("RAZORPAY_KEY_ID", "")
    if razorpay and not razorpay.startswith("rzp_"):
        problems.append(
            "RAZORPAY_KEY_ID must start with rzp_test_ (or rzp_live_). "
            "This is the KEY ID, not the key secret."
        )
    if razorpay.startswith("rzp_live_"):
        warnings.append("RAZORPAY_KEY_ID is a LIVE key - real money. Use rzp_test_ for demos.")

    maps = keys.get("GOOGLE_MAPS_API_KEY", "")
    if maps and not _is_placeholder(maps) and not maps.startswith("AIza"):
        warnings.append("GOOGLE_MAPS_API_KEY usually starts with AIza")

    return problems, warnings


def _decode_jwt_payload(token):
    """Best-effort peek at a JWT's middle segment. Returns '' on anything odd."""
    import base64
    import json

    parts = token.split(".")
    if len(parts) != 3:
        return ""
    try:
        padded = parts[1] + "=" * (-len(parts[1]) % 4)
        return json.dumps(json.loads(base64.urlsafe_b64decode(padded).decode("utf-8")))
    except Exception:
        return ""


def _is_placeholder(value):
    return any(marker in value for marker in PLACEHOLDER_MARKERS)


# ---------------------------------------------------------------------
# Targets
# ---------------------------------------------------------------------
def android_maps_key(keys):
    """Key for the Android Maps SDK, falling back to the shared one."""
    return keys.get("GOOGLE_MAPS_ANDROID_KEY") or keys["GOOGLE_MAPS_API_KEY"]


def server_maps_key(keys):
    """
    Key the backend uses for the Routes API.

    Kept separate because a Google key takes only ONE application
    restriction type: an Android-restricted key cannot make server-side
    Routes calls, and an unrestricted key that ships in the APK is a
    liability. Falls back to the shared key when unset.
    """
    return keys.get("GOOGLE_MAPS_SERVER_KEY") or keys["GOOGLE_MAPS_API_KEY"]


def substitutions(keys):
    """(relative path, regex, replacement-builder, human label) per target."""
    # iOS and web still use the shared key; neither is part of the demo path.
    maps_key = keys["GOOGLE_MAPS_API_KEY"]

    return [
        (
            "lib/src/config/supabase_config.dart",
            r"(static const url = ')[^']*(')",
            r"\g<1>%s\g<2>" % keys["SUPABASE_URL"],
            "Supabase URL",
        ),
        (
            "lib/src/config/supabase_config.dart",
            r"(static const anonKey = ')[^']*(')",
            r"\g<1>%s\g<2>" % keys["SUPABASE_ANON_KEY"],
            "Supabase anon key",
        ),
        (
            "lib/src/config/razorpay_config.dart",
            r"(defaultValue: ')[^']*(',\s*\n\s*\);)",
            r"\g<1>%s\g<2>" % keys["RAZORPAY_KEY_ID"],
            "Razorpay key id",
        ),
        (
            "android/app/src/main/res/values/google_maps_api.xml",
            r'(<string name="google_maps_api_key">)[^<]*(</string>)',
            r"\g<1>%s\g<2>" % android_maps_key(keys),
            "Maps key (Android)",
        ),
        (
            "ios/Runner/Info.plist",
            r"(<key>GMSApiKey</key>\s*\n\s*<string>)[^<]*(</string>)",
            r"\g<1>%s\g<2>" % maps_key,
            "Maps key (iOS)",
        ),
        (
            "web/index.html",
            r"(maps\.googleapis\.com/maps/api/js\?key=)[^\"'&]*",
            r"\g<1>%s" % maps_key,
            "Maps key (web)",
        ),
    ]


def ensure_backend_config(keys, check_only):
    """
    backend-springboot/application-local.yml is gitignored and may not exist
    yet, so create it from the example before stamping the service role key.
    """
    path = os.path.join(ROOT, "backend-springboot", "application-local.yml")
    service_key = keys.get("SUPABASE_SERVICE_ROLE_KEY", "")

    if not os.path.exists(path):
        if check_only:
            print("  [check] would CREATE backend-springboot/application-local.yml")
            return False
        with open(path, "w", encoding="utf-8", newline="") as handle:
            handle.write(
                "# Generated by tool/apply_keys.py - edit keys.properties, not this file.\n"
                "# Gitignored: this holds the SERVICE ROLE key, which bypasses RLS.\n"
                "supabase:\n"
                "  url: %s\n"
                "  key: %s\n"
                "\n"
                "# Used by /api/directions, which proxies Google's Routes API so the\n"
                "# app can draw a route on its own map instead of opening Google Maps.\n"
                "google:\n"
                "  maps:\n"
                "    api-key: %s\n"
                % (keys["SUPABASE_URL"], service_key, server_maps_key(keys))
            )
        print("  created backend-springboot/application-local.yml")
        return True

    with open(path, "r", encoding="utf-8") as handle:
        original = handle.read()

    updated = re.sub(r"(^\s*url:\s*).*$", r"\g<1>%s" % keys["SUPABASE_URL"],
                     original, count=1, flags=re.M)
    updated = re.sub(r"(^\s*key:\s*).*$", r"\g<1>%s" % service_key,
                     updated, count=1, flags=re.M)

    # Maps key for the directions proxy. Appended when the block is absent, so
    # a file written before that feature existed still picks it up.
    if re.search(r"^\s*api-key:", updated, flags=re.M):
        updated = re.sub(r"(^\s*api-key:\s*).*$",
                         r"\g<1>%s" % server_maps_key(keys),
                         updated, count=1, flags=re.M)
    else:
        updated = updated.rstrip("\n") + (
            "\n\n# Used by /api/directions (Google Routes API proxy).\n"
            "google:\n  maps:\n    api-key: %s\n" % server_maps_key(keys)
        )

    if updated == original:
        return False
    if check_only:
        print("  [check] would UPDATE backend-springboot/application-local.yml")
        return False
    with open(path, "w", encoding="utf-8", newline="") as handle:
        handle.write(updated)
    print("  updated backend-springboot/application-local.yml (Supabase service role)")
    return True


def apply(keys, check_only):
    changed = 0
    for rel_path, pattern, replacement, label in substitutions(keys):
        path = os.path.join(ROOT, rel_path)
        if not os.path.exists(path):
            print("  SKIP %s (not found)" % rel_path)
            continue

        with open(path, "r", encoding="utf-8") as handle:
            original = handle.read()

        updated, count = re.subn(pattern, replacement, original, count=1)
        if count == 0:
            print("  WARN %s - could not find the %s slot. Did the file change shape?"
                  % (rel_path, label))
            continue
        if updated == original:
            continue

        if check_only:
            print("  [check] would UPDATE %-46s %s" % (rel_path, label))
        else:
            with open(path, "w", encoding="utf-8", newline="") as handle:
                handle.write(updated)
            print("  updated %-46s %s" % (rel_path, label))
        changed += 1

    if ensure_backend_config(keys, check_only):
        changed += 1
    return changed


def main():
    parser = argparse.ArgumentParser(description="Apply keys.properties across the project")
    parser.add_argument("--check", action="store_true",
                        help="report what would change without writing")
    parser.add_argument("--restore", action="store_true",
                        help="stamp the PLACEHOLDERS from keys.properties.example "
                             "back into the tracked files, so real keys never "
                             "reach git. Run this before committing, then run "
                             "the tool again to put your keys back")
    args = parser.parse_args()

    source = os.path.join(ROOT, "keys.properties.example") if args.restore else KEYS_FILE
    if args.restore and not os.path.exists(source):
        sys.exit("keys.properties.example not found - nothing to restore from.")

    keys = load_keys(source)
    # Placeholders are not valid keys, so validation is skipped when restoring.
    problems, warnings = ([], []) if args.restore else validate(keys)

    for warning in warnings:
        print("  warning: %s" % warning)
    if problems:
        print("\nRefusing to apply - fix keys.properties first:")
        for problem in problems:
            print("  - %s" % problem)
        return 1

    if args.restore:
        print("Restoring PLACEHOLDERS from keys.properties.example")
    else:
        print("Applying keys.properties%s" % (" (check only)" if args.check else ""))

    changed = apply(keys, args.check)

    if args.restore:
        print("\nPlaceholders are in place - safe to commit.")
        print("Run  python tool/apply_keys.py  afterwards to put your keys back.")
        return 0

    placeholders = [name for name, value in keys.items() if _is_placeholder(value)]
    if placeholders:
        print("\n  still placeholder: %s" % ", ".join(sorted(placeholders)))

    if changed == 0:
        print("\nEverything already matches keys.properties.")
    elif args.check:
        print("\n%d file(s) would change. Re-run without --check to apply." % changed)
    else:
        print("\n%d file(s) updated." % changed)
        print("Android/iOS/web keys are read at BUILD time - do a full restart, "
              "not a hot reload.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
