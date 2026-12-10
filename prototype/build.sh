#!/bin/sh
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROTO="$ROOT/prototype"
APP_DIR="$PROTO/.build/Maie.app"

mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Helpers" "$PROTO/.build/module-cache"

python3 "$PROTO/SetupHookChecks.py"
python3 "$PROTO/SkillChecks.py"
python3 "$PROTO/generate-guidance.py" --output "$ROOT/Sources/MaieCore/Generated/DiscussionSkills.generated.swift"

cd "$ROOT"
swift run MaieChecks
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
cp "$BIN_DIR/Maie" "$APP_DIR/Contents/MacOS/Maie"
cp "$BIN_DIR/maie-hook" "$APP_DIR/Contents/Helpers/maie-hook"
cp "$BIN_DIR/maie-hook" "$PROTO/.build/maie-hook"
chmod 755 "$APP_DIR/Contents/MacOS/Maie" "$APP_DIR/Contents/Helpers/maie-hook" "$PROTO/.build/maie-hook"
cp "$PROTO/Info.plist" "$APP_DIR/Contents/Info.plist"
/usr/bin/plutil -lint "$APP_DIR/Contents/Info.plist"

python3 "$PROTO/BridgeChecks.py"
printf 'Built: %s\n' "$APP_DIR"
