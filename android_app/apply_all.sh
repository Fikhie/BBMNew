#!/usr/bin/env bash
set -euo pipefail
TARGET_DIR="${1:-android_app}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "${TARGET_DIR}/lib/services" "${TARGET_DIR}/lib/screens" "${TARGET_DIR}/lib/widgets"
for f in \
  "lib/services/firebase_chat_service.dart" \
  "lib/services/local_store_service.dart" \
  "lib/services/tau_notification_service.dart" \
  "lib/services/tau_notification_and_timeline.dart" \
  "lib/screens/home_screen.dart" \
  "lib/screens/chat_detail_screen.dart" \
  "lib/screens/chat_screen.dart" \
  "lib/screens/call_screen.dart" \
  "lib/widgets/chat_list_tab.dart" \
  "lib/widgets/chat_timeline_widget.dart" \
  "lib/widgets/media_preview_widget.dart" \
  "pubspec.yaml"
do
  if [ -f "${SCRIPT_DIR}/${f}" ]; then
    cp -f "${SCRIPT_DIR}/${f}" "${TARGET_DIR}/${f}"
  fi
done
echo "Applied tau_ready_patch_v7 successfully to ${TARGET_DIR}."
