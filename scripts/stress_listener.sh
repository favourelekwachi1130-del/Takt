#!/usr/bin/env bash
# Run the listener stress suite on a Mac with Xcode.
# Prints word error, speaker stability, and sound-event hits.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DESTINATION="${TAKT_STRESS_DESTINATION:-platform=iOS Simulator,name=iPhone 17}"

echo "Running Takt listener stress tests on ${DESTINATION}"
# Full loop synthesizes speech, re-reads the CAF, scores each engine, and
# diarizes when models load. Production ranking uses those measured scores.
export TEST_RUNNER_TAKT_STRESS_FULL=1
xcodebuild \
  -project PresentationTimer.xcodeproj \
  -scheme PresentationTimer \
  -destination "$DESTINATION" \
  -only-testing:PresentationTimerTests/TaktListenerStressTests \
  -only-testing:PresentationTimerTests/TaktVoiceAnalyzerTests \
  test
