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

# Jika ada salinan group_chat_screen.dart yang lebih baru di SCRIPT_DIR/lib/screens, utamakan
if [ -f "$SCRIPT_DIR/lib/screens/group_chat_screen.dart" ]; then
  mkdir -p "$TMP_DIR/lib/screens"
  cp -f "$SCRIPT_DIR/lib/screens/group_chat_screen.dart" "$TMP_DIR/lib/screens/group_chat_screen.dart"
fi

echo "Menerapkan patch v24 ke: $TARGET_DIR"
mkdir -p "$TARGET_DIR/lib"
cp -R "$TMP_DIR/lib/." "$TARGET_DIR/lib/"

# Guard: pastikan tidak ada generic type terpotong setelah patch v24
if grep -rnE "StreamSubscription\?>|FutureBuilder\?>|StreamBuilder\?>|StreamBuilder<List>>|List> msgs" "$TARGET_DIR/lib/"; then
  echo "ERROR: Generic type terpotong terdeteksi di $TARGET_DIR/lib/ setelah patch v24."
  exit 1
fi

echo "Menjalankan flutter pub get & flutter analyze..."
(
  cd "$TARGET_DIR"
  flutter pub get
  if command -v flutter >/dev/null 2>&1; then
    flutter analyze
  fi
)

echo "Selesai! Patch v24 berhasil diterapkan dan terverifikasi ke $TARGET_DIR."