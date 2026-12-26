#!/usr/bin/env bash
# Boot the iPhone Duo simulator on CI, install the app already built by the
# iPhone 17 test step, launch Takt, and save a screenshot.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

OUT="${TAKT_DUO_ARTIFACT_DIR:-ci-artifacts/duo}"
APP="${TAKT_CI_APP:-$ROOT/build/ci/Build/Products/Debug-iphonesimulator/PresentationTimer.app}"
BUNDLE_ID="com.presentationtimer.PresentationTimer"
mkdir -p "$OUT"

echo "Available simulators"
xcrun simctl list devices available | tee "$OUT/simulators.txt"
echo "Available device types"
xcrun simctl list devicetypes | tee "$OUT/devicetypes.txt"

find_duo_udid() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
best = None
best_version = ()
for runtime, devices in data.get("devices", {}).items():
    runtime_name = runtime.lower()
    if "ios" not in runtime_name:
        continue
    version = tuple(int(part) for part in runtime.replace("com.apple.CoreSimulator.SimRuntime.iOS-", "").split("-") if part.isdigit())
    for device in devices:
        name = device.get("name", "")
        if "duo" in name.lower() and device.get("isAvailable", True):
            if best is None or version > best_version:
                best = device["udid"]
                best_version = version
if best:
    print(best)
'
}

create_duo_udid() {
  local type_id runtime_id
  type_id="$(xcrun simctl list devicetypes -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
exact = None
fallback = None
for device in data.get("devicetypes", []):
    name = device.get("name", "")
    identifier = device.get("identifier", "")
    blob = f"{name} {identifier}".lower()
    if "duo" not in blob:
        continue
    if name == "iPhone Duo":
        exact = identifier
        break
    if fallback is None:
        fallback = identifier
print(exact or fallback or "")
')"
  runtime_id="$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
best = None
best_version = ()
for runtime in data.get("runtimes", []):
    if not runtime.get("isAvailable", False):
        continue
    name = runtime.get("name", "")
    if "iOS" not in name:
        continue
    version = tuple(int(part) for part in runtime.get("version", "0").split(".") if part.isdigit())
    if best is None or version > best_version:
        best = runtime.get("identifier")
        best_version = version
print(best or "")
')"
  if [[ -z "$type_id" || -z "$runtime_id" ]]; then
    return 1
  fi
  echo "Creating iPhone Duo simulator from ${type_id} on ${runtime_id}" >&2
  xcrun simctl create "iPhone Duo" "$type_id" "$runtime_id"
}

duo_udid="$(find_duo_udid || true)"
if [[ -z "$duo_udid" ]]; then
  duo_udid="$(create_duo_udid || true)"
fi
if [[ -z "$duo_udid" ]]; then
  echo "iPhone Duo simulator is not available on this runner." >&2
  exit 1
fi

if [[ ! -d "$APP" ]]; then
  echo "The iPhone 17 test step did not produce ${APP}" >&2
  exit 1
fi

echo "Using iPhone Duo simulator ${duo_udid}"
echo "$duo_udid" > "$OUT/duo-udid.txt"
xcrun simctl boot "$duo_udid" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$duo_udid" -b

xcrun simctl install "$duo_udid" "$APP"
xcrun simctl launch "$duo_udid" "$BUNDLE_ID"
sleep 4
xcrun simctl io "$duo_udid" screenshot "$OUT/takt-duo-launch.png"
echo "Saved Duo simulator screenshot to ${OUT}/takt-duo-launch.png"
