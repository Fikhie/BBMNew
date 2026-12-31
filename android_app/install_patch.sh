#!/usr/bin/env bash
set -euo pipefail

TARGET_DIR="${1:-android_app}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ ! -d "$TARGET_DIR" ]; then
  echo "Folder target '$TARGET_DIR' tidak ditemukan."
  exit 1
fi

chmod +x "$SCRIPT_DIR/apply_all.sh"
"$SCRIPT_DIR/apply_all.sh" "$TARGET_DIR"
echo "Selesai menerapkan paket lengkap tau patch v30 ke: $TARGET_DIR"
