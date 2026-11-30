#!/usr/bin/env bash
# Runs UI tests on the simulator and exports named screenshots.
# usage: scripts/ui-test.sh <output-dir> [-only-testing:... ...]
set -uo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
OUT="$1"; shift
RES="$(mktemp -d)/run.xcresult"
xcodegen generate --spec project.yml >/dev/null
xcodebuild -project InIt.xcodeproj -scheme InIt-Development -destination "platform=iOS Simulator,name=${SIMULATOR:-iPhone 17}" \
  -derivedDataPath build/DerivedData -resultBundlePath "$RES" "${@:--only-testing:InItUITests}" test 2>&1 \
  | grep -E "error:|Test Case.*(passed|failed)|\*\* TEST|BUILD FAILED"
rm -rf "$OUT/raw"; mkdir -p "$OUT/raw"
xcrun xcresulttool export attachments --path "$RES" --output-path "$OUT/raw" >/dev/null 2>&1
python3 - "$OUT" <<'PY'
import json, shutil, pathlib, sys
out = pathlib.Path(sys.argv[1])
for t in json.load(open(out / "raw/manifest.json")):
    for a in t.get("attachments", []):
        n = a.get("suggestedHumanReadableName") or ""; f = a.get("exportedFileName")
        if n[:2].isdigit() and f and f.endswith(".png"):
            shutil.copy(out / "raw" / f, out / (n.split("_")[0] + ".png"))
shutil.rmtree(out / "raw", ignore_errors=True)
print("screenshots:", " ".join(sorted(p.name for p in out.glob("*.png"))))
PY
