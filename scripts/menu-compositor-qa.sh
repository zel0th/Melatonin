#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "$(uname -m)" == arm64 ]] || exit 2
root="$PWD"; out="$root/dist/menu-compositor-qa"; mkdir -p "$out"
# Do not request TCC grants. Fail closed before building the two diagnostic variants.
if ! swift -e 'import CoreGraphics; import ApplicationServices; import Darwin; exit(CGPreflightScreenCaptureAccess() && AXIsProcessTrusted() ? 0 : 1)'; then
  printf '{"outcome":"inconclusive_existing_screen_capture_or_ax_trust_unavailable"}\n' > "$out/preflight.json"
  exit 0
fi
tmp="$(mktemp -d)"
pid=""
cleanup(){
  if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
swiftc "$root/scripts/MenuCompositorAX.swift" -o "$tmp/ax"
wait_file(){
  for _ in {1..180}; do
    [[ -s "$1" || -f "$1" ]] && return 0
    [[ -f "$2/report.json" ]] && return 1
    kill -0 "$pid" 2>/dev/null || return 1
    sleep .1
  done
  return 1
}
run_variant(){
  local variant="$1" sha="$2" path="$tmp/$1" dir="$out/$1"
  mkdir -p "$path" "$dir"
  git -C "$root" archive "$sha" | tar -xf - -C "$path"
  # Both variants use the exact same fixture, with no modification to
  # production Panel, MenuWindowAnchor, Model or disk code.
  cp "$root/scripts/MenuCompositorFixture.swift" "$path/Sources/Melatonin/ScreenshotCapture.swift"
  (cd "$path" && swift build -c release -Xswiftc -DMELATONIN_SCREENSHOTS --product Melatonin)
  local bin="$(cd "$path" && swift build -c release -Xswiftc -DMELATONIN_SCREENSHOTS --show-bin-path)/Melatonin"
  local app="$tmp/Melatonin-$variant.app" bundle="com.zel0th.Melatonin.CompositorQA.$variant"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$bin" "$app/Contents/MacOS/Melatonin"
  cp "$path/Info.plist" "$app/Contents/Info.plist"
  cp -R "$path"/Resources/*.lproj "$app/Contents/Resources/"
  plutil -replace CFBundleIdentifier -string "$bundle" "$app/Contents/Info.plist"
  plutil -remove CFBundleURLTypes "$app/Contents/Info.plist"
  codesign --force --sign - "$app"
  MELATONIN_COMPOSITOR_DIR="$dir" "$app/Contents/MacOS/Melatonin" -AppleLanguages '(en)' -AppleLocale en_US >"$dir/fixture.log" 2>&1 &
  pid="$!"
  if wait_file "$dir/ready" "$dir" &&
     "$tmp/ax" "$pid" "$bundle" open >>"$dir/ax.log" 2>&1 &&
     wait_file "$dir/initial-done" "$dir" &&
     "$tmp/ax" "$pid" "$bundle" menu.start.other >>"$dir/ax.log" 2>&1 &&
     wait_file "$dir/custom-expanded-done" "$dir" &&
     "$tmp/ax" "$pid" "$bundle" menu.disks >>"$dir/ax.log" 2>&1 &&
     wait_file "$dir/both-expanded-done" "$dir" &&
     "$tmp/ax" "$pid" "$bundle" menu.disks >>"$dir/ax.log" 2>&1 &&
     wait_file "$dir/disks-collapsed-done" "$dir" &&
     "$tmp/ax" "$pid" "$bundle" menu.start.other >>"$dir/ax.log" 2>&1 &&
     wait_file "$dir/first-collapse-done" "$dir" &&
     "$tmp/ax" "$pid" "$bundle" menu.start.other >>"$dir/ax.log" 2>&1 &&
     wait_file "$dir/quick-expanded-done" "$dir" &&
     "$tmp/ax" "$pid" "$bundle" menu.start.other >>"$dir/ax.log" 2>&1 &&
     wait_file "$dir/report.json" "$dir"; then
    cat "$dir/report.json"
  else
    if [[ ! -f "$dir/report.json" ]]; then
      if [[ -f "$dir/probe-attached" ]]; then
        printf '{"outcome":"inconclusive_actual_menu_ax_or_capture","probeAttached":true}\n' > "$dir/report.json"
      else
        printf '{"outcome":"inconclusive_actual_menu_ax_or_capture","probeAttached":false}\n' > "$dir/report.json"
      fi
    fi
    cat "$dir/report.json"
  fi
  if kill -0 "$pid" 2>/dev/null; then kill "$pid" || true; fi
  wait "$pid" 2>/dev/null || true
  pid=""
}
run_variant baseline 9bd6a741e9edfc539f4beedc5f096529f96bd638
run_variant candidate "$(git rev-parse HEAD)"
python3 - "$out" <<'PY'
import json,pathlib,sys
root=pathlib.Path(sys.argv[1])
a=json.loads((root/'baseline/report.json').read_text())
b=json.loads((root/'candidate/report.json').read_text())
observed=a.get('outcome')=='residual_pixels_detected'
fixed=observed and b.get('outcome')=='no_residual_pixels_in_verified_band'
verdict='reproduced_and_absent_in_candidate' if fixed else 'candidate_residual_observed' if b.get('outcome')=='residual_pixels_detected' else 'baseline_not_reproduced_or_inconclusive'
(root/'comparison.json').write_text(json.dumps({'baseline':a.get('outcome'),'candidate':b.get('outcome'),'verdict':verdict},indent=2))
print((root/'comparison.json').read_text())
PY
