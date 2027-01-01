#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-$ROOT_DIR/.verify-screenshots}"

mkdir -p "$OUT_DIR"
rm -f "$OUT_DIR"/01-overview.png "$OUT_DIR"/02-detail.png

echo "[1/3] Running behavioral test suite..."
cd "$ROOT_DIR"
swift build -c release --product SkillScopeTests >/dev/null
.build/release/SkillScopeTests

echo "[2/3] Packaging release SkillScope.app..."
bash "$ROOT_DIR/Scripts/build-app.sh" >/dev/null

echo "[3/3] Rendering live SwiftUI window previews into $OUT_DIR..."
"$ROOT_DIR/dist/SkillScope.app/Contents/MacOS/SkillScope" --render-preview "$OUT_DIR"

ls -lh "$OUT_DIR"/01-overview.png "$OUT_DIR"/02-detail.png
