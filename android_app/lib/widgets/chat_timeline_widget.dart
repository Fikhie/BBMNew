import 'package:material_ui/material_ui.dart';

enum ChatTimelineEntryType {
  textMessage,
  imageMessage,
  videoMessage,
  audioMessage,
  locationMessage,
  contactMessage,
  callHistory,
}

enum CallHistoryStatus {
  outgoing,
  incomingAnswered,
  missed,
  declined,
}

class ChatTimelineEntry {
  final String id;
  final ChatTimelineEntryType type;
  final String senderName;
  final String senderPin;
  final bool isMine;
  final int timestampMs;
  final String? text;
  final String? mediaUrlOrBase64;
  final bool isEdited;
  final bool isDeletedForEveryone;
  final bool isRead;
  final bool isPing;
  final CallHistoryStatus? callStatus;
  final Duration? callDuration;

  const ChatTimelineEntry({
    required this.id,
    required this.type,
    required this.senderName,
    required this.senderPin,
    required this.isMine,
    required this.timestampMs,
    this.text,
    this.mediaUrlOrBase64,
    this.isEdited = false,
    this.isDeletedForEveryone = false,
    this.isRead = false,
    this.isPing = false,
    this.callStatus,
    this.callDuration,
  });

  factory ChatTimelineEntry.fromMap(
    Map<dynamic, dynamic> raw, {
    required String currentUid,
    String currentUserPin = '',
  }) {
    final map = Map<String, dynamic>.from(raw);
    final ts = parseTimestampMs(
      map['timestampMs'] ?? map['timestamp'] ?? map['createdAt'] ?? map['time'],
    );
    final senderUid = (map['senderUid'] ?? '').toString().trim();
    final senderPin = (map['senderPin'] ?? map['pin'] ?? '').toString().trim().toUpperCase();
    final isMine = (currentUid.isNotEmpty && senderUid == currentUid) ||
        (currentUserPin.isNotEmpty && senderPin == currentUserPin.toUpperCase()) ||
        map['isMine'] == true;

    final kind = (map['entryKind'] ?? map['type'] ?? 'text').toString().toLowerCase();
    if (kind == 'call_log' || kind == 'call' || kind == 'call_history' || map['callStatus'] != null) {
      final rawCallStatus = (map['callStatus'] ?? map['status'] ?? '').toString().toLowerCase();
      CallHistoryStatus statusEnum = CallHistoryStatus.incomingAnswered;
      if (rawCallStatus.contains('out') || rawCallStatus.contains('keluar')) {
        statusEnum = CallHistoryStatus.outgoing;
      } else if (rawCallStatus.contains('miss') || rawCallStatus.contains('tak_terjawab') || rawCallStatus.contains('terlewat')) {
        statusEnum = CallHistoryStatus.missed;
      } else if (rawCallStatus.contains('declin') || rawCallStatus.contains('tolak')) {
        statusEnum = CallHistoryStatus.declined;
      }
      int sec = 0;
      final durRaw = map['durationSeconds'] ?? map['durationSec'] ?? map['duration'];
      if (durRaw is int) sec = durRaw;
      if (durRaw is String) sec = int.tryParse(durRaw) ?? 0;

      return ChatTimelineEntry(
        id: (map['id'] ?? 'call_$ts').toString(),
        type: ChatTimelineEntryType.callHistory,
        senderName: (map['senderName'] ?? map['callerName'] ?? (isMine ? 'Anda' : 'Kontak')).toString(),
        senderPin: senderPin,
        isMine: isMine,
        timestampMs: ts,
        text: (map['text'] ?? map['note'])?.toString(),
        callStatus: statusEnum,
        callDuration: Duration(seconds: sec < 0 ? 0 : sec),
      );
    }

    ChatTimelineEntryType entryType = ChatTimelineEntryType.textMessage;
    if (kind == 'image' || kind == 'photo' || kind == 'foto') entryType = ChatTimelineEntryType.imageMessage;
    if (kind == 'video') entryType = ChatTimelineEntryType.videoMessage;
    if (kind == 'audio' || kind == 'voice') entryType = ChatTimelineEntryType.audioMessage;
    if (kind == 'location') entryType = ChatTimelineEntryType.locationMessage;
    if (kind == 'contact') entryType = ChatTimelineEntryType.contactMessage;

    final statusStr = (map['status'] ?? '').toString().toUpperCase();
    final readFlag = map['isRead'] == true || map['read'] == true || statusStr == 'R' || statusStr == 'READ';

    return ChatTimelineEntry(
      id: (map['id'] ?? 'msg_$ts').toString(),
      type: entryType,
      senderName: (map['senderName'] ?? (isMine ? 'Anda' : 'Kontak')).toString(),
      senderPin: senderPin,
      isMine: isMine,
      timestampMs: ts,
      text: (map['text'] ?? map['message'] ?? '').toString(),
      mediaUrlOrBase64: (map['mediaBase64'] ?? map['mediaUrl'] ?? '').toString(),
      isEdited: map['isEdited'] == true,
      isDeletedForEveryone: map['isDeletedForEveryone'] == true || kind == 'deleted',
      isRead: readFlag,
      isPing: map['isPing'] == true || kind == 'ping',
    );
  }

  static int parseTimestampMs(dynamic raw) {
    if (raw is int) return raw > 9999999999 ? raw : raw * 1000;
    if (raw is double) {
      final v = raw.toInt();
      return v > 9999999999 ? v : v * 1000;
    }
    if (raw is String) {
      final asInt = int.tryParse(raw.trim());
      if (asInt != null) return asInt > 9999999999 ? asInt : asInt * 1000;
      final dt = DateTime.tryParse(raw.trim());
      if (dt != null) return dt.millisecondsSinceEpoch;
    }
    return DateTime.now().millisecondsSinceEpoch;
  }
}

class ChatChronologicalTimeline extends StatefulWidget {
  final List<ChatTimelineEntry> entries;
  final Set<String> selectedIds;
  final void Function(ChatTimelineEntry entry)? onLongPressEntry;
  final void Function(ChatTimelineEntry entry)? onTapEntry;
  final void Function(ChatTimelineEntry entry)? onTapCallEntry;

  const ChatChronologicalTimeline({
    super.key,
    required this.entries,
    this.selectedIds = const <String>{},
    this.onLongPressEntry,
    this.onTapEntry,
    this.onTapCallEntry,
  });

  @override
  State<ChatChronologicalTimeline> createState() => _ChatChronologicalTimelineState();
}

class _ChatChronologicalTimelineState extends State<ChatChronologicalTimeline> {
  final ScrollController _scrollCtrl = ScrollController();
  int _lastCount = 0;

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom({bool jump = false}) {
    void run() {
      if (!mounted || !_scrollCtrl.hasClients) return;
      final maxExtent = _scrollCtrl.position.maxScrollExtent;
      if (jump) {
        _scrollCtrl.jumpTo(maxExtent);
      } else {
        _scrollCtrl.animateTo(maxExtent, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      run();
      Future.delayed(const Duration(milliseconds: 80), run);
    });
  }

  String _formatClock(int timestampMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs).toLocal();
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final sorted = List<ChatTimelineEntry>.from(widget.entries)
      ..sort((a, b) {
        final cmp = a.timestampMs.compareTo(b.timestampMs);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });

    if (sorted.isEmpty) {
      _lastCount = 0;
      return const Center(child: Text('Belum ada pesan atau riwayat panggilan.', style: TextStyle(color: Colors.white54)));
    }

    if (sorted.length != _lastCount) {
      final isFirst = _lastCount == 0;
      _lastCount = sorted.length;
      _scrollToBottom(jump: isFirst);
    }

    return ListView.builder(
      controller: _scrollCtrl,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      itemCount: sorted.length,
      itemBuilder: (context, index) {
        final item = sorted[index];
        final clock = _formatClock(item.timestampMs);

        if (item.type == ChatTimelineEntryType.callHistory) {
          final isMissed = item.callStatus == CallHistoryStatus.missed || item.callStatus == CallHistoryStatus.declined;
          final color = isMissed ? Colors.redAccent : Colors.tealAccent;
          return Center(
            child: InkWell(
              onTap: widget.onTapCallEntry != null ? () => widget.onTapCallEntry!(item) : null,
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 5),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: color.withValues(alpha: 0.35)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(isMissed ? Icons.call_missed : Icons.call, size: 15, color: color),
                    const SizedBox(width: 6),
                    Text(
                      '${item.text ?? 'Riwayat panggilan'} • $clock',
                      style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final selected = widget.selectedIds.contains(item.id);
        final canSelect = !item.isDeletedForEveryone;
        final statusLabel = item.isRead ? 'R' : 'D';

        return GestureDetector(
          onLongPress: canSelect && widget.onLongPressEntry != null ? () => widget.onLongPressEntry!(item) : null,
          onTap: widget.onTapEntry != null ? () => widget.onTapEntry!(item) : null,
          child: Align(
            alignment: item.isMine ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 4),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              constraints: const BoxConstraints(maxWidth: 310),
              decoration: BoxDecoration(
                color: selected
                    ? Colors.teal
                    : (item.isMine ? const Color(0xFF1E4F61) : const Color(0xFF1B2430)),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: item.isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  Text(
                    item.isDeletedForEveryone ? 'pesan ini di hapus' : (item.text ?? ''),
                    style: TextStyle(
                      color: item.isDeletedForEveryone ? Colors.white60 : Colors.white,
                      fontStyle: item.isDeletedForEveryone ? FontStyle.italic : FontStyle.normal,
                      fontWeight: item.isPing ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (item.isEdited && !item.isDeletedForEveryone)
                        const Padding(
                          padding: EdgeInsets.only(right: 6),
                          child: Text('di edit', style: TextStyle(color: Colors.white60, fontSize: 10, fontStyle: FontStyle.italic)),
                        ),
                      Text(clock, style: const TextStyle(color: Colors.white54, fontSize: 10)),
                      if (item.isMine && !item.isDeletedForEveryone) ...[
                        const SizedBox(width: 5),
                        Text(
                          statusLabel,
                          style: TextStyle(
                            color: item.isRead ? Colors.tealAccent : Colors.white70,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
