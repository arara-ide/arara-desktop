#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
bundle="$PWD/dist/Arara Desktop.app"
scratch=$(mktemp -d)
pid=
cleanup() {
    if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi
    rm -r "$scratch"
}
trap cleanup EXIT

cat > "$scratch/window.swift" <<'SWIFT'
import AppKit
let argument = CommandLine.arguments[1]
if argument == "consumer" {
    let identifiers = ["com.arara.code", "br.app.code.arara.vibes"]
    exit(identifiers.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil } ? 0 : 1)
}
let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
for window in windows where window[kCGWindowOwnerPID as String] as? Int == Int(argument) && window[kCGWindowLayer as String] as? Int == NSWindow.Level.floating.rawValue {
    if let bounds = window[kCGWindowBounds as String] as? [String: Double], bounds["Width"] == 400, (180...380).contains(bounds["Height"] ?? 0) {
        print(window[kCGWindowNumber as String]!)
        exit(0)
    }
}
exit(1)
SWIFT

xcrun swiftc "$scratch/window.swift" -o "$scratch/window"
"$scratch/window" consumer || { echo "FAIL: Arara Code or Arara Vibes must be registered with macOS"; exit 1; }

for language in pt-BR en es; do
    "$bundle/Contents/MacOS/arara-desktop" --permissions -AppleLanguages "($language)" >"$scratch/launcher.log" 2>&1 &
    pid=$!
    window=
    for attempt in {1..20}; do
        if window=$("$scratch/window" "$pid"); then break; fi
        sleep 0.25
    done
    if [[ -z "$window" ]] || [[ -s "$scratch/launcher.log" ]]; then
        echo "FAIL: permission window layout ($language)"
        cat "$scratch/launcher.log"
        exit 1
    fi
    if [[ -n "${1:-}" ]]; then screencapture -x -o -l "$window" "$1/$language.png"; fi
    kill "$pid"
    wait "$pid" 2>/dev/null || true
    pid=
    echo "PASS packaged permission window ($language)"
done
