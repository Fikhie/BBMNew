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

  Future<void> triggerPingVibration() async {
    try {
      final hasVibrator = await Vibration.hasVibrator();
      if (hasVibrator == true) {
        await Vibration.vibrate(pattern: [0, 260, 120, 260, 120, 420]);
      }
    } catch (_) {}
  }

  Future<void> showMessageNotification({
    required String senderName,
    required String messageText,
    String? chatId,
    String? senderPin,
    int? notificationId,
    bool isPing = false,
  }) async {
    await init();
    if (isPing) {
      await triggerPingVibration();
    } else {
      await _triggerGentleAlert();
    }

    final id = notificationId ?? (DateTime.now().millisecondsSinceEpoch % 100000);
    final payload = 'chat|chatId=${chatId ?? ''}|pin=${senderPin ?? ''}';

    final androidDetails = AndroidNotificationDetails(
      _messageChannelId,
      _messageChannelName,
      channelDescription: _messageChannelDesc,
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.message,
      ticker: isPing ? 'PING dari $senderName!' : 'Pesan baru dari $senderName',
      styleInformation: BigTextStyleInformation(
        messageText,
        contentTitle: senderName,
        summaryText: isPing ? 'PING tau' : 'Pesan tau',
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
