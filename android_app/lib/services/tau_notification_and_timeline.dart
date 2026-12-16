import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:vibration/vibration.dart';

class TauNotificationService {
  TauNotificationService._();
  static final TauNotificationService instance = TauNotificationService._();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  static const String _messageChannelId = 'tau_messages_channel';
  static const String _messageChannelName = 'Pesan tau';
  static const String _messageChannelDesc = 'Notifikasi pesan masuk aplikasi tau';

  static const String _callChannelId = 'tau_calls_channel';
  static const String _callChannelName = 'Panggilan tau';
  static const String _callChannelDesc = 'Notifikasi panggilan masuk dan tidak terjawab tau';

  Future<void> init({
    void Function(String? payload)? onSelectNotification,
  }) async {
    if (_initialized) return;

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const initSettings = InitializationSettings(android: androidInit);

    await _plugin.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        if (onSelectNotification != null) {
          onSelectNotification(response.payload);
        }
      },
    );

    final androidPlugin =
        _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

    if (androidPlugin != null) {
      await androidPlugin.requestNotificationsPermission();

      const msgChannel = AndroidNotificationChannel(
        _messageChannelId,
        _messageChannelName,
        description: _messageChannelDesc,
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
      );

      const callChannel = AndroidNotificationChannel(
        _callChannelId,
        _callChannelName,
        description: _callChannelDesc,
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
      );

      await androidPlugin.createNotificationChannel(msgChannel);
      await androidPlugin.createNotificationChannel(callChannel);
    }

    try {
      final notifStatus = await Permission.notification.status;
      if (!notifStatus.isGranted) {
        await Permission.notification.request();
      }
    } catch (_) {}

    _initialized = true;
  }

  Future<void> _triggerGentleAlert() async {
    try {
      final hasVibrator = await Vibration.hasVibrator();
      if (hasVibrator == true) {
        await Vibration.vibrate(duration: 180);
      }
    } catch (_) {}
  }

  Future<void> showMessageNotification({
    required String senderName,
    required String messageText,
    String? chatId,
    String? senderPin,
    int? notificationId,
  }) async {
    await init();
    await _triggerGentleAlert();

    final id = notificationId ?? (DateTime.now().millisecondsSinceEpoch % 100000);
    final payload = 'chat|chatId=${chatId ?? ''}|pin=${senderPin ?? ''}';

    final androidDetails = AndroidNotificationDetails(
      _messageChannelId,
      _messageChannelName,
      channelDescription: _messageChannelDesc,
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.message,
      ticker: 'Pesan baru dari $senderName',
      styleInformation: BigTextStyleInformation(
        messageText,
        contentTitle: senderName,
        summaryText: 'Pesan tau',
      ),
    );

    await _plugin.show(
      id,
      senderName,
      messageText,
      NotificationDetails(android: androidDetails),
      payload: payload,
    );
  }

  Future<void> showCallNotification({
    required String callerName,
    String? callerPin,
    String? chatId,
    bool isMissed = false,
    String? detailLabel,
    int? notificationId,
  }) async {
    await init();
    await _triggerGentleAlert();

    final id = notificationId ?? ((DateTime.now().millisecondsSinceEpoch % 100000) + 100000);
    final payload = 'call|chatId=${chatId ?? ''}|pin=${callerPin ?? ''}';

    final title = isMissed ? 'Panggilan tak terjawab • $callerName' : 'Panggilan masuk • $callerName';
    final body = detailLabel ??
        (callerPin != null && callerPin.isNotEmpty
            ? 'PIN: $callerPin • Ketuk untuk membuka chat'
            : 'Ketuk untuk membuka chat');

    final androidDetails = AndroidNotificationDetails(
      _callChannelId,
      _callChannelName,
      channelDescription: _callChannelDesc,
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.call,
      ticker: title,
      visibility: NotificationVisibility.public,
      styleInformation: BigTextStyleInformation(
        body,
        contentTitle: title,
        summaryText: 'Panggilan tau',
      ),
    );

    await _plugin.show(
      id,
      title,
      body,
      NotificationDetails(android: androidDetails),
      payload: payload,
    );
  }
}

enum ChatTimelineEntryType {
  textMessage,
  imageMessage,
  videoMessage,
  audioMessage,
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
    this.callStatus,
    this.callDuration,
  });

  factory ChatTimelineEntry.fromMessageMap(
    Map<dynamic, dynamic> raw, {
    required String currentUserPin,
  }) {
    final map = Map<String, dynamic>.from(raw);
    final ts = _parseTimestampMs(
      map['timestampMs'] ?? map['timestamp'] ?? map['createdAt'] ?? map['time'],
    );
    final senderPin = (map['senderPin'] ?? map['pin'] ?? map['from'] ?? '').toString().trim().toUpperCase();
    final normMe = currentUserPin.trim().toUpperCase();
    final isMine = map['isMine'] == true || (normMe.isNotEmpty && senderPin == normMe);

    final kind = (map['type'] ?? map['kind'] ?? 'text').toString().toLowerCase();
    if (kind == 'call' || kind == 'call_history' || map['callStatus'] != null) {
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

    ChatTimelineEntryType msgType = ChatTimelineEntryType.textMessage;
    if (kind == 'image' || kind == 'photo' || kind == 'foto') {
      msgType = ChatTimelineEntryType.imageMessage;
    } else if (kind == 'video') {
      msgType = ChatTimelineEntryType.videoMessage;
    } else if (kind == 'audio' || kind == 'voice') {
      msgType = ChatTimelineEntryType.audioMessage;
    }

    return ChatTimelineEntry(
      id: (map['id'] ?? 'msg_$ts').toString(),
      type: msgType,
      senderName: (map['senderName'] ?? map['name'] ?? (isMine ? 'Anda' : 'Kontak')).toString(),
      senderPin: senderPin,
      isMine: isMine,
      timestampMs: ts,
      text: (map['text'] ?? map['message'] ?? map['content'] ?? '').toString(),
      mediaUrlOrBase64: (map['mediaBase64'] ?? map['mediaUrl'] ?? map['imageBase64'] ?? map['url'])?.toString(),
    );
  }

  static int _parseTimestampMs(dynamic raw) {
    if (raw is int) return raw > 9999999999 ? raw : raw * 1000;
    if (raw is double) {
      final v = raw.toInt();
      return v > 9999999999 ? v : v * 1000;
    }
    if (raw is String) {
      final asInt = int.tryParse(raw.trim());
      if (asInt != null) return asInt > 9999999999 ? asInt : asInt * 1000;
      final parsedDate = DateTime.tryParse(raw.trim());
      if (parsedDate != null) return parsedDate.millisecondsSinceEpoch;
    }
    return DateTime.now().millisecondsSinceEpoch;
  }
}

class ChatChronologicalTimeline extends StatelessWidget {
  final List<ChatTimelineEntry> entries;
  final void Function(ChatTimelineEntry entry)? onTapCallEntry;
  final Widget Function(ChatTimelineEntry entry)? messageBuilder;

  const ChatChronologicalTimeline({
    super.key,
    required this.entries,
    this.onTapCallEntry,
    this.messageBuilder,
  });

  List<ChatTimelineEntry> _sortedChronologically() {
    final copy = List<ChatTimelineEntry>.from(entries);
    copy.sort((a, b) {
      final cmp = a.timestampMs.compareTo(b.timestampMs);
      if (cmp != 0) return cmp;
      return a.id.compareTo(b.id);
    });
    return copy;
  }

  String _formatClock(int timestampMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs).toLocal();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String _formatDateHeader(int timestampMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs).toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(target).inDays;

    if (diffDays == 0) return 'Hari ini';
    if (diffDays == 1) return 'Kemarin';
    final dd = dt.day.toString().padLeft(2, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    return '$dd/$mo/${dt.year}';
  }

  String _formatDuration(Duration? d) {
    if (d == null || d.inSeconds <= 0) return '';
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      final hrs = d.inHours.toString().padLeft(2, '0');
      return '$hrs:$mins:$secs';
    }
    return '$mins:$secs';
  }

  Widget _buildDateChip(String label) {
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.grey.withOpacity(0.18),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  Widget _buildCallHistoryTile(BuildContext context, ChatTimelineEntry entry) {
    final clock = _formatClock(entry.timestampMs);
    final durText = _formatDuration(entry.callDuration);

    IconData icon;
    Color iconColor;
    String statusLabel;

    switch (entry.callStatus ?? CallHistoryStatus.incomingAnswered) {
      case CallHistoryStatus.outgoing:
        icon = Icons.call_made_rounded;
        iconColor = const Color(0xFF0098DA);
        statusLabel = durText.isNotEmpty ? 'Panggilan keluar • $durText' : 'Panggilan keluar';
        break;
      case CallHistoryStatus.incomingAnswered:
        icon = Icons.call_received_rounded;
        iconColor = Colors.green;
        statusLabel = durText.isNotEmpty ? 'Panggilan masuk • $durText' : 'Panggilan masuk';
        break;
      case CallHistoryStatus.missed:
        icon = Icons.call_missed_rounded;
        iconColor = Colors.redAccent;
        statusLabel = 'Panggilan tak terjawab';
        break;
      case CallHistoryStatus.declined:
        icon = Icons.call_end_rounded;
        iconColor = Colors.redAccent;
        statusLabel = 'Panggilan ditolak';
        break;
    }

    return Center(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTapCallEntry != null ? () => onTapCallEntry!(entry) : null,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 16),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: iconColor.withOpacity(0.10),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: iconColor.withOpacity(0.32)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: iconColor),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  entry.text != null && entry.text!.trim().isNotEmpty
                      ? '${entry.text!.trim()} • $clock'
                      : '$statusLabel • $clock',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: iconColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDefaultMessageBubble(ChatTimelineEntry entry) {
    final clock = _formatClock(entry.timestampMs);
    final align = entry.isMine ? Alignment.centerRight : Alignment.centerLeft;
    final bubbleColor = entry.isMine ? const Color(0xFF0098DA) : Colors.grey.withOpacity(0.18);
    final textColor = entry.isMine ? Colors.white : null;

    String prefix = '';
    if (entry.type == ChatTimelineEntryType.imageMessage) prefix = '[Foto] ';
    if (entry.type == ChatTimelineEntryType.videoMessage) prefix = '[Video] ';
    if (entry.type == ChatTimelineEntryType.audioMessage) prefix = '[Pesan Suara] ';

    final content = ((entry.text ?? '').trim().isNotEmpty)
        ? '$prefix${entry.text!.trim()}'
        : prefix.trim();

    return Align(
      alignment: align,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: const BoxConstraints(maxWidth: 300),
        decoration: BoxDecoration(
          color: bubbleColor,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment:
              entry.isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (!entry.isMine && entry.senderName.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  entry.senderName,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ),
            Text(
              content.isEmpty ? ' ' : content,
              style: TextStyle(fontSize: 14, color: textColor),
            ),
            const SizedBox(height: 3),
            Text(
              clock,
              style: TextStyle(
                fontSize: 10,
                color: entry.isMine ? Colors.white70 : Colors.grey,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sorted = _sortedChronologically();
    if (sorted.isEmpty) {
      return const Center(
        child: Text('Belum ada pesan atau historis panggilan.'),
      );
    }

    String? lastDateKey;

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: sorted.length,
      itemBuilder: (context, index) {
        final item = sorted[index];
        final dt = DateTime.fromMillisecondsSinceEpoch(item.timestampMs).toLocal();
        final dateKey = '${dt.year}-${dt.month}-${dt.day}';
        final showDateHeader = dateKey != lastDateKey;
        lastDateKey = dateKey;

        final bodyWidget = item.type == ChatTimelineEntryType.callHistory
            ? _buildCallHistoryTile(context, item)
            : (messageBuilder != null ? messageBuilder!(item) : _buildDefaultMessageBubble(item));

        if (!showDateHeader) return bodyWidget;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildDateChip(_formatDateHeader(item.timestampMs)),
            bodyWidget,
          ],
        );
      },
    );
  }
}
