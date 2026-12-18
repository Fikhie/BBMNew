#!/usr/bin/env python3
import pathlib, sys

root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "android_app")
svc_path = root / "lib/services/firebase_chat_service.dart"
if not svc_path.exists():
    print(f"ERROR: {svc_path} not found", file=sys.stderr)
    sys.exit(1)

text = svc_path.read_text(encoding="utf-8")

# 1. Update sendGroupMessage signature if not already updated
if "String? senderName," not in text:
    old_block = """Future<void> sendGroupMessage({"""
    idx = text.find(old_block)
    if idx != -1:
        end_sig = text.find(") async {", idx)
        if end_sig != -1:
            sig = text[idx:end_sig]
            if "String? senderName," not in sig:
                new_sig = sig.replace(
                    "required String text,",
                    "required String text,\n    String? senderName,\n    String? senderPin,",
                    1,
                )
                text = text[:idx] + new_sig + text[end_sig:]

# 2. Ensure resolvedName & resolvedPin are used inside sendGroupMessage
text = text.replace(
    "'senderName': senderName,",
    "'senderName': (senderName ?? '').trim().isNotEmpty ? senderName!.trim() : (me?['name'] ?? _auth.currentUser?.displayName ?? 'Anggota').toString(),",
)
text = text.replace(
    "'senderPin': senderPin,",
    "'senderPin': (senderPin ?? '').trim().isNotEmpty ? _normalizePin(senderPin!) : _normalizePin((me?['pin'] ?? '').toString()),",
)

svc_path.write_text(text, encoding="utf-8")
print("Patched:", svc_path)
