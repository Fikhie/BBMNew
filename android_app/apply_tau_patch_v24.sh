#!/usr/bin/env bash
set -euo pipefail

TARGET_DIR="${1:-android_app}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH_ZIP="${SCRIPT_DIR}/tau_patch_v30_chat_group_v24.zip"

if [ ! -d "$TARGET_DIR" ]; then
  echo "Error: folder target '$TARGET_DIR' tidak ditemukan."
  echo "Contoh: ./apply_tau_patch_v24.sh android_app"
  exit 1
fi

TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

if [ -f "$PATCH_ZIP" ]; then
  unzip -q "$PATCH_ZIP" -d "$TMP_DIR"
else
  # Fallback jika skrip dijalankan dari folder hasil ekstrak langsung
  cp -R "$SCRIPT_DIR/lib" "$TMP_DIR/" 2>/dev/null || true
fi

echo "Menerapkan patch v24 ke: $TARGET_DIR"
mkdir -p "$TARGET_DIR/lib"
cp -R "$TMP_DIR/lib/." "$TARGET_DIR/lib/"

echo "Menjalankan flutter pub get..."
(
  cd "$TARGET_DIR"
  flutter pub get
)

echo "Selesai! Patch v24 berhasil diterapkan ke $TARGET_DIR."
