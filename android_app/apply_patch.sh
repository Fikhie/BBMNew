#!/usr/bin/env bash
set -euo pipefail
TARGET_DIR="${1:-android_app}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "Menyalin file Dart & pubspec ke ${TARGET_DIR}..."
cp -f "${SCRIPT_DIR}/lib/services/firebase_chat_service.dart" "${TARGET_DIR}/lib/services/firebase_chat_service.dart"
python3 "${SCRIPT_DIR}/apply_patch.py" "${TARGET_DIR}"
echo "Selesai. Jalankan: cd ${TARGET_DIR} && flutter pub get && flutter analyze"
