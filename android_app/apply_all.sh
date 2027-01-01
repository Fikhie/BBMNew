#!/usr/bin/env bash
set -euo pipefail
TARGET_DIR="${1:-android_app}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "${TARGET_DIR}/lib/services" "${TARGET_DIR}/lib/screens" "${TARGET_DIR}/lib/widgets"
for f in \
  "lib/services/firebase_chat_service.dart" \
  "lib/services/local_store_service.dart" \
  "lib/services/prayer_schedule_service.dart" \
  "lib/services/tau_notification_service.dart" \
  "lib/services/tau_notification_and_timeline.dart" \
  "lib/screens/home_screen.dart" \
  "lib/screens/tau_status_screen.dart" \
  "lib/screens/group_chat_screen.dart" \
  "lib/screens/chat_detail_screen.dart" \
  "lib/screens/chat_screen.dart" \
  "lib/screens/call_screen.dart" \
  "lib/widgets/chat_list_tab.dart" \
  "lib/widgets/tau_bubble_avatar.dart" \
  "lib/widgets/chat_timeline_widget.dart" \
  "lib/widgets/media_preview_widget.dart" \
  "pubspec.yaml"
do
  if [ -f "${SCRIPT_DIR}/${f}" ]; then
    cp -f "${SCRIPT_DIR}/${f}" "${TARGET_DIR}/${f}"
  fi
done

# Fail fast if any required compatibility method is missing
python3 - <<'PY' "${TARGET_DIR}/lib/services/firebase_chat_service.dart"
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
needed = [
    "sendGroupMessage(",
    "streamGroupMessages(",
    "deleteContact(",
    "deleteStatus(",
    "createStatus(",
    "streamStatuses(",
    "addStatusComment(",
    "toggleStatusLike(",
    "deleteMessages(",
    "deleteChat(",
    "markMessageRead(",
]
missing = [m for m in needed if m not in t]
if missing:
    raise SystemExit(f"ERROR: Missing methods in firebase_chat_service.dart: {missing}")
print("Verified all compatibility methods in", p)
PY

# Guard: pastikan tidak ada generic type terpotong pada hasil akhir
if grep -rnE "StreamSubscription\?>|FutureBuilder\?>|StreamBuilder\?>|StreamBuilder<List>>|List> msgs" "${TARGET_DIR}/lib/"; then
  echo "ERROR: Generic type terpotong terdeteksi di ${TARGET_DIR}/lib/ setelah apply_all.sh."
  exit 1
fi

if command -v flutter >/dev/null 2>&1; then
  echo "Menjalankan flutter pub get & flutter analyze pada ${TARGET_DIR}..."
  (
    cd "${TARGET_DIR}"
    flutter pub get
    flutter analyze
  )
fi