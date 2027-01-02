import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../main.dart';
import '../services/firebase_chat_service.dart';
import '../services/local_store_service.dart';
import '../services/local_sync_service.dart';
import '../services/prayer_schedule_service.dart';
import '../widgets/tau_bubble_avatar.dart';
import 'chat_screen.dart';

class TauStatusScreen extends StatefulWidget {
  final String currentUserName;
  final String currentUserPin;
  final String currentUserPhotoBase64;

  const TauStatusScreen({
    super.key,
    required this.currentUserName,
    required this.currentUserPin,
    this.currentUserPhotoBase64 = '',
  });

  @override
  State<TauStatusScreen> createState() => _TauStatusScreenState();
}

class _TauStatusScreenState extends State<TauStatusScreen> {
  static const String _offlineStatusCacheKey = 'tau_status_offline_cache_v1';
  static const String _likedStatusIdsKey = 'tau_status_liked_ids_v1';
  static const String _statusCommentsKey = 'tau_status_comments_v1';
  static const Duration _statusTtl = Duration(hours: 24);

  final FirebaseChatService _chatService = FirebaseChatService();
  final LocalStoreService _localStore = LocalStoreService.instance;
  final LocalSyncService _localSync = LocalSyncService.instance;
  final PrayerScheduleService _prayerService = PrayerScheduleService.instance;
  final TextEditingController _composerCtrl = TextEditingController();

  bool _isPosting = false;
  String? _pickedMediaName;
  String? _pickedMediaType;
  String? _pickedMediaBase64;

  String _prayerCity = 'Lumajang';
  Map<String, String> _todayPrayer = const {};
  bool _prayerLocationMatchesDb = false;
  bool _prayerAlarmEnabled = false;
  bool _loadingPrayer = false;

  List<Map<String, dynamic>> _cachedStatuses = const [];
  Set<String> _likedIds = <String>{};
  Map<String, List<Map<String, dynamic>>> _commentsByStatus = {};

  final Map<String, Map<String, dynamic>> _contactByUid = {};
  final Map<String, Map<String, dynamic>> _contactByPin = {};
  StreamSubscription<void>? _localSub;

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrapOfflineAndPrayer());
    _localSub = _localStore.changes.listen((_) {
      unawaited(_loadContactLookup());
    });
  }

  @override
  void dispose() {
    _localSub?.cancel();
    _composerCtrl.dispose();
    super.dispose();
  }

  Future<void> _bootstrapOfflineAndPrayer() async {
    await _loadContactLookup();
    await _loadLocalStatusMeta();
    unawaited(_localSync.flushOutbox());
    await _syncPrayerSchedule(forceDownload: false);
  }

  Future<void> _loadLocalStatusMeta() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getString(_offlineStatusCacheKey);
    final likedList = prefs.getStringList(_likedStatusIdsKey) ?? const <String>[];
    final rawComments = prefs.getString(_statusCommentsKey);

    List<Map<String, dynamic>> parsedStatuses = const [];
    if (rawList != null && rawList.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawList) as List<dynamic>;
        parsedStatuses = decoded
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((m) => !_isExpired(m))
            .toList();
      } catch (_) {}
    }

    Map<String, List<Map<String, dynamic>>> parsedComments = {};
    if (rawComments != null && rawComments.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawComments) as Map<String, dynamic>;
        decoded.forEach((k, v) {
          if (v is List) {
            parsedComments[k.toString()] = v
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList();
          }
        });
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _cachedStatuses = parsedStatuses;
      _likedIds = likedList.toSet();
      _commentsByStatus = parsedComments;
    });
  }

  Future<void> _saveStatusesOffline(List<Map<String, dynamic>> statuses) async {
    final active = statuses.where((m) => !_isExpired(m)).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_offlineStatusCacheKey, jsonEncode(active));
    await _localSync.saveStatusesLocal(active);
  }

  Future<void> _saveLikedIds() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_likedStatusIdsKey, _likedIds.toList());
  }

  Future<void> _saveComments() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_statusCommentsKey, jsonEncode(_commentsByStatus));
  }

  int _parseTimestampMs(dynamic rawTs) {
    if (rawTs is int) return rawTs > 9999999999 ? rawTs : rawTs * 1000;
    if (rawTs is double) {
      final v = rawTs.toInt();
      return v > 9999999999 ? v : v * 1000;
    }
    if (rawTs is String) {
      final parsed = int.tryParse(rawTs.trim());
      if (parsed != null) return parsed > 9999999999 ? parsed : parsed * 1000;
      final dt = DateTime.tryParse(rawTs.trim());
      if (dt != null) return dt.millisecondsSinceEpoch;
    }
    return DateTime.now().millisecondsSinceEpoch;
  }

  bool _isExpired(Map<String, dynamic> status) {
    final rawTs = status['timestamp'] ?? status['createdAt'] ?? status['timestampMs'];
    if (rawTs == null) return false;
    final ms = _parseTimestampMs(rawTs);
    return DateTime.now().millisecondsSinceEpoch - ms > _statusTtl.inMilliseconds;
  }

  Future<void> _syncPrayerSchedule({bool forceDownload = false}) async {
    if (!mounted) return;
    setState(() => _loadingPrayer = true);
    try {
      final city = await _prayerService.getSelectedCity();
      final alarm = await _prayerService.isAlarmEnabled();
      Map<String, String>? matched = await _prayerService.getStrictCachedTodaySchedule(city);
      if (matched == null && forceDownload) {
        final now = DateTime.now();
        final dayKey = now.day.toString().padLeft(2, '0');
        final downloaded = await _prayerService.downloadMonthSchedule(
          cityName: city,
          year: now.year,
          month: now.month,
        );
        if (downloaded.containsKey(dayKey)) {
          matched = Map<String, String>.from(downloaded[dayKey]!);
        }
      }
      final hasMatch = matched != null && matched.isNotEmpty;
      if (alarm && hasMatch) {
        unawaited(_prayerService.scheduleTodayAlarms());
      }
      if (!mounted) return;
      setState(() {
        _prayerCity = city;
        _prayerAlarmEnabled = alarm;
        _prayerLocationMatchesDb = hasMatch;
        _todayPrayer = hasMatch ? matched! : const {};
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _prayerLocationMatchesDb = false;
        _todayPrayer = const {};
      });
    } finally {
      if (mounted) setState(() => _loadingPrayer = false);
    }
  }

  String _formatIndoDate(DateTime dt) {
    const months = [
      'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni',
      'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember',
    ];
    final mName = (dt.month >= 1 && dt.month <= 12) ? months[dt.month - 1] : '${dt.month}';
    return '${dt.day} $mName ${dt.year}';
  }

  Future<void> _openPrayerMenuSheet() async {
    final allCities = await _prayerService.getCities();
    String selectedCity = _prayerCity;
    bool alarmOn = _prayerAlarmEnabled;
    String cityQuery = '';
    final searchCtrl = TextEditingController();

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) {
          final filteredCities = allCities.keys
              .where((c) => cityQuery.isEmpty || c.toLowerCase().contains(cityQuery))
              .toList();

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 14,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 18,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Pengaturan Jadwal Sholat',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                      Text(
                        selectedCity,
                        style: const TextStyle(fontSize: 12, color: Color(0xFF00A2E8), fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: searchCtrl,
                    decoration: InputDecoration(
                      hintText: 'Cari kota / kabupaten...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 19),
                      suffixIcon: cityQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, size: 18),
                              onPressed: () {
                                searchCtrl.clear();
                                setSheetState(() => cityQuery = '');
                              },
                            )
                          : null,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (v) => setSheetState(() => cityQuery = v.trim().toLowerCase()),
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 190),
                    child: filteredCities.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Center(child: Text('Lokasi tidak ditemukan.')),
                          )
                        : ListView.builder(
                            shrinkWrap: true,
                            itemCount: filteredCities.length,
                            itemBuilder: (_, idx) {
                              final city = filteredCities[idx];
                              final active = city == selectedCity;
                              return ListTile(
                                dense: true,
                                title: Text(
                                  city,
                                  style: TextStyle(
                                    fontWeight: active ? FontWeight.bold : FontWeight.normal,
                                    color: active ? const Color(0xFF00A2E8) : null,
                                  ),
                                ),
                                trailing: active
                                    ? const Icon(Icons.check_circle_rounded, color: Color(0xFF00A2E8), size: 18)
                                    : null,
                                onTap: () => setSheetState(() => selectedCity = city),
                              );
                            },
                          ),
                  ),
                  const Divider(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Aktifkan Alarm Waktu Sholat'),
                    subtitle: const Text('Notifikasi otomatis saat masuk imsak & waktu sholat'),
                    value: alarmOn,
                    onChanged: (val) => setSheetState(() => alarmOn = val),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () async {
                        final now = DateTime.now();
                        final cityChanged = selectedCity != _prayerCity;
                        await _prayerService.setSelectedCity(selectedCity);
                        await _prayerService.setAlarmEnabled(alarmOn);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (!mounted) return;
                        setState(() {
                          _prayerCity = selectedCity;
                          _prayerAlarmEnabled = alarmOn;
                          _todayPrayer = {};
                          _loadingPrayer = true;
                        });
                        try {
                          final monthMap = await _prayerService.downloadMonthSchedule(
                            cityName: selectedCity,
                            year: now.year,
                            month: now.month,
                          );
                          final dayKey = now.day.toString().padLeft(2, '0');
                          if (monthMap.containsKey(dayKey) && mounted) {
                            setState(() => _todayPrayer = Map<String, String>.from(monthMap[dayKey]!));
                          }
                          await _syncPrayerSchedule(forceDownload: true);
                          if (mounted && cityChanged) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(content: Text('Jadwal 1 bulan $selectedCity disinkronkan offline.')),
                            );
                          }
                        } finally {
                          if (mounted) setState(() => _loadingPrayer = false);
                        }
                      },
                      child: const Text('Simpan'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    searchCtrl.dispose();
  }

  Future<void> _loadContactLookup() async {
    try {
      final contacts = await _localStore.getContacts();
      if (!mounted) return;
      final byUid = <String, Map<String, dynamic>>{};
      final byPin = <String, Map<String, dynamic>>{};
      for (final c in contacts) {
        final map = Map<String, dynamic>.from(c);
        final uid = (map['uid'] ?? '').toString().trim();
        final pin = (map['pin'] ?? '').toString().trim().toUpperCase();
        if (uid.isNotEmpty) byUid[uid] = map;
        if (pin.isNotEmpty) byPin[pin] = map;
      }
      setState(() {
        _contactByUid
          ..clear()
          ..addAll(byUid);
        _contactByPin
          ..clear()
          ..addAll(byPin);
      });
    } catch (_) {}
  }

  Uint8List? _tryDecodeBase64(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final cleaned = trimmed.contains(',') ? trimmed.split(',').last.trim() : trimmed;
      return base64Decode(cleaned);
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickMedia() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'mp4', 'mov', 'pdf', 'doc', 'docx', 'zip'],
        withData: true,
      );
      if (res == null || res.files.isEmpty) return;
      final pf = res.files.first;
      final bytes = pf.bytes;
      if (bytes == null || bytes.isEmpty) return;
      if (bytes.length > 2500000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ukuran file terlalu besar (maks. ~2.5 MB).')),
        );
        return;
      }
      final ext = (pf.extension ?? '').toLowerCase();
      String kind = 'file';
      if (['jpg', 'jpeg', 'png', 'webp'].contains(ext)) {
        kind = 'image';
      } else if (['mp4', 'mov'].contains(ext)) {
        kind = 'video';
      }
      setState(() {
        _pickedMediaName = pf.name;
        _pickedMediaType = kind;
        _pickedMediaBase64 = base64Encode(bytes);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memilih file: $e')),
      );
    }
  }

  Future<void> _publishStatus() async {
    final content = _composerCtrl.text.trim();
    if (content.isEmpty && (_pickedMediaBase64 == null || _pickedMediaBase64!.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tulis status terlebih dahulu.')),
      );
      return;
    }

    setState(() => _isPosting = true);
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
      final textToSend = content.isNotEmpty ? content : (_pickedMediaName ?? 'Lampiran');
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final localStatus = <String, dynamic>{
        'id': 'local_status_$nowMs',
        'uid': uid,
        'authorUid': uid,
        'authorName': widget.currentUserName,
        'authorPin': widget.currentUserPin,
        'authorPhotoBase64': widget.currentUserPhotoBase64,
        'content': textToSend,
        'text': textToSend,
        'mood': '',
        'mediaType': _pickedMediaType ?? '',
        'mediaName': _pickedMediaName ?? '',
        'mediaBase64': _pickedMediaBase64 ?? '',
        'timestamp': nowMs,
      };

      try {
        await _chatService.postStatus(
          authorName: widget.currentUserName,
          authorPin: widget.currentUserPin,
          content: textToSend,
          mood: '',
        );
        if (uid.isNotEmpty && _pickedMediaBase64 != null && _pickedMediaBase64!.isNotEmpty) {
          try {
            final snap = await FirebaseDatabase.instance.ref('statuses').limitToLast(1).get();
            if (snap.exists && snap.value is Map) {
              final map = Map<dynamic, dynamic>.from(snap.value as Map);
              final lastKey = map.keys.last.toString();
              await FirebaseDatabase.instance.ref('statuses/$lastKey').update({
                'mediaType': _pickedMediaType ?? 'file',
                'mediaName': _pickedMediaName ?? 'lampiran',
                'mediaBase64': _pickedMediaBase64,
                'authorUid': uid,
                'authorPhotoBase64': widget.currentUserPhotoBase64,
              });
            }
          } catch (_) {}
        }
      } catch (_) {
        await _localSync.enqueueOutbox('status_create', localStatus);
        final nextCache = [localStatus, ..._cachedStatuses];
        await _saveStatusesOffline(nextCache);
        if (mounted) setState(() => _cachedStatuses = nextCache);
      }

      if (!mounted) return;
      _composerCtrl.clear();
      setState(() {
        _pickedMediaName = null;
        _pickedMediaType = null;
        _pickedMediaBase64 = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Status diproses (sinkron otomatis saat online).')),
      );
    } finally {
      if (mounted) setState(() => _isPosting = false);
    }
  }

  String _formatDateTime(dynamic rawTs) {
    final ms = _parseTimestampMs(rawTs);
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year.toString();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$d/$m/$y • $hh:$mm';
  }

  Map<String, dynamic> _resolveAuthor(Map<String, dynamic> status) {
    final uid = (status['authorUid'] ?? status['uid'] ?? '').toString().trim();
    final pin = (status['authorPin'] ?? status['pin'] ?? '').toString().trim().toUpperCase();
    final myUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final myPin = widget.currentUserPin.trim().toUpperCase();

    Map<String, dynamic>? matched;
    if (uid.isNotEmpty && _contactByUid.containsKey(uid)) {
      matched = _contactByUid[uid];
    } else if (pin.isNotEmpty && _contactByPin.containsKey(pin)) {
      matched = _contactByPin[pin];
    }

    final isMine = (myUid.isNotEmpty && uid == myUid) || (myPin.isNotEmpty && pin == myPin);

    final resolvedName = (matched?['name'] ??
            (isMine ? widget.currentUserName : null) ??
            status['authorName'] ??
            'Pengguna tau')
        .toString()
        .trim();

    final resolvedPhoto = (matched?['photoBase64'] ??
            (isMine ? widget.currentUserPhotoBase64 : null) ??
            status['authorPhotoBase64'] ??
            '')
        .toString()
        .trim();

    return {
      'uid': uid,
      'pin': pin,
      'name': resolvedName.isEmpty ? 'Pengguna tau' : resolvedName,
      'photoBase64': resolvedPhoto,
      'isMine': isMine,
    };
  }

  Future<void> _toggleLike(String statusId) async {
    if (statusId.isEmpty) return;
    setState(() {
      if (_likedIds.contains(statusId)) {
        _likedIds.remove(statusId);
      } else {
        _likedIds.add(statusId);
      }
    });
    await _saveLikedIds();
    try {
      final actorId = (FirebaseAuth.instance.currentUser?.uid ?? '').trim().isNotEmpty
          ? FirebaseAuth.instance.currentUser!.uid.trim()
          : widget.currentUserPin.trim().toUpperCase();
      await (_chatService as dynamic).toggleStatusLike(statusId, actorId);
    } catch (_) {}
  }

  Future<void> _openCommentsDialog(String statusId, String authorName) async {
    final ctrl = TextEditingController();
    final current = List<Map<String, dynamic>>.from(_commentsByStatus[statusId] ?? const []);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 14,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 14,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Komentar • $authorName', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 10),
                if (current.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('Belum ada komentar.', style: TextStyle(color: Colors.white54)),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: current.length,
                      itemBuilder: (_, i) {
                        final item = current[i];
                        return ListTile(
                          dense: true,
                          title: Text((item['author'] ?? 'Anda').toString(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                          subtitle: Text((item['text'] ?? '').toString()),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: ctrl,
                        decoration: const InputDecoration(
                          hintText: 'Tulis komentar...',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.send_rounded, color: Color(0xFF00A2E8)),
                      onPressed: () async {
                        final text = ctrl.text.trim();
                        if (text.isEmpty) return;
                        ctrl.clear();
                        final entry = {
                          'author': widget.currentUserName,
                          'text': text,
                          'ts': DateTime.now().millisecondsSinceEpoch,
                        };
                        current.add(entry);
                        _commentsByStatus[statusId] = current;
                        await _saveComments();
                        try {
                          final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
                          await (_chatService as dynamic).addStatusComment(statusId, <String, dynamic>{
                            'authorUid': uid,
                            'authorPin': widget.currentUserPin.trim().toUpperCase(),
                            'authorName': widget.currentUserName,
                            'text': text,
                            'timestamp': entry['ts'],
                          });
                        } catch (_) {}
                        if (mounted) setState(() {});
                        setModalState(() {});
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    ctrl.dispose();
  }

  void _replyPrivately(Map<String, dynamic> author) {
    final uid = (author['uid'] ?? '').toString().trim();
    final name = (author['name'] ?? 'Pengguna tau').toString().trim();
    final pin = (author['pin'] ?? '').toString().trim();
    final photo = (author['photoBase64'] ?? '').toString().trim();
    if (uid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('UID kontak tidak tersedia untuk balas chat.')),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          peerUid: uid,
          peerName: name,
          peerPin: pin,
          peerPhotoBase64: photo,
        ),
      ),
    );
  }

  Future<void> _deleteStatus(String statusId) async {
    if (statusId.isEmpty) return;
    try {
      await _chatService.deleteStatus(statusId);
      _cachedStatuses.removeWhere((s) => (s['id'] ?? '').toString() == statusId);
      await _saveStatusesOffline(_cachedStatuses);
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Status dihapus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus status: $e')),
      );
    }
  }

  Widget _buildPrayerCard(bool isDark) {
    final cardBg = isDark ? const Color(0xFF141C26) : Colors.white;
    final borderCol = isDark ? Colors.white24 : Colors.black12;
    final order = const ['Imsak', 'Subuh', 'Dzuhur', 'Ashar', 'Maghrib', 'Isya'];
    final dateLabel = _formatIndoDate(DateTime.now());

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderCol),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.mosque_rounded, color: Color(0xFF00A2E8), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Jadwal Sholat • $_prayerCity${_prayerAlarmEnabled ? ' • Alarm ON' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      dateLabel,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
              if (_loadingPrayer)
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              else
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: const Icon(Icons.more_vert_rounded, size: 20),
                  onPressed: _openPrayerMenuSheet,
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (!_prayerLocationMatchesDb || _todayPrayer.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text(
                'Jadwal lokasi belum sesuai dengan database lokal.',
                style: TextStyle(fontSize: 11.5, color: Colors.amberAccent, fontStyle: FontStyle.italic),
              ),
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: order.map((name) {
                final time = _todayPrayer[name] ?? '--:--';
                return Expanded(
                  child: Column(
                    children: [
                      Text(name, style: const TextStyle(fontSize: 10.5, color: Colors.white60)),
                      const SizedBox(height: 2),
                      Text(
                        time,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF00A2E8),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _buildComposerCard(bool isDark) {
    final cardBg = isDark ? const Color(0xFF141C26) : Colors.white;
    final fieldBg = isDark ? const Color(0xFF0E151E) : const Color(0xFFF3F6F9);
    final borderCol = isDark ? Colors.white24 : Colors.black12;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderCol),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            decoration: BoxDecoration(
              color: fieldBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: isDark ? Colors.white54 : Colors.black26),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: TextField(
              controller: _composerCtrl,
              maxLines: 3,
              minLines: 2,
              style: TextStyle(color: isDark ? Colors.white : const Color(0xFF111827)),
              decoration: const InputDecoration(
                border: InputBorder.none,
                hintText: 'Apa yang sedang Anda pikirkan?\n(Status aktif 24 jam)',
                hintStyle: TextStyle(color: Colors.white54, fontSize: 14),
              ),
            ),
          ),
          if (_pickedMediaName != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.attach_file_rounded, size: 16, color: Color(0xFF0098DA)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _pickedMediaName!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Color(0xFF0098DA)),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 16),
                  onPressed: () => setState(() {
                    _pickedMediaName = null;
                    _pickedMediaType = null;
                    _pickedMediaBase64 = null;
                  }),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isPosting ? null : _pickMedia,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: isDark ? Colors.white54 : Colors.black26),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                  ),
                  icon: const Icon(Icons.perm_media_rounded, color: Color(0xFF0098DA)),
                  label: const Text('Foto/Video/File', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _isPosting ? null : _publishStatus,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00A2E8),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                  ),
                  icon: _isPosting
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.send_rounded),
                  label: const Text('Posting', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard(Map<String, dynamic> status, bool isDark) {
    final id = (status['id'] ?? '').toString();
    final content = (status['content'] ?? status['text'] ?? '').toString();
    final tsText = _formatDateTime(status['timestamp'] ?? status['createdAt'] ?? status['timestampMs']);
    final author = _resolveAuthor(status);
    final authorName = author['name'] as String;
    final isMine = author['isMine'] as bool;
    final photoRaw = author['photoBase64'] as String;

    final mediaType = (status['mediaType'] ?? '').toString().toLowerCase();
    final mediaBase64 = (status['mediaBase64'] ?? '').toString();
    final mediaBytes = mediaType == 'image' ? _tryDecodeBase64(mediaBase64) : null;

    final isLiked = _likedIds.contains(id);
    final baseLikes = (status['likesCount'] is int)
        ? status['likesCount'] as int
        : int.tryParse((status['likesCount'] ?? '0').toString()) ?? 0;
    final likeCount = baseLikes + (isLiked ? 1 : 0);
    final commentCount = (_commentsByStatus[id] ?? const []).length;

    final cardBg = isDark ? const Color(0xFF141C26) : Colors.white;
    final borderCol = isDark ? Colors.white12 : Colors.black12;
    final dividerCol = isDark ? Colors.white12 : Colors.black12;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderCol),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TauBubbleAvatar(
            name: authorName,
            photoBase64: photoRaw,
            size: 56,
            bubbleColor: const Color(0xFF10B981),
          ),
          const SizedBox(width: 12),
          Container(width: 1, height: 108, color: dividerCol),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        authorName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF00A2E8),
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    Text(
                      tsText,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white54 : Colors.black54,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  content,
                  style: TextStyle(
                    color: isDark ? Colors.white : const Color(0xFF111827),
                    fontSize: 15,
                  ),
                ),
                if (mediaBytes != null) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(mediaBytes, height: 160, fit: BoxFit.cover),
                  ),
                ],
                const SizedBox(height: 10),
                Divider(height: 1, color: dividerCol),
                const SizedBox(height: 6),
                Row(
                  children: [
                    InkWell(
                      onTap: () => _toggleLike(id),
                      child: Row(
                        children: [
                          Icon(
                            isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                            size: 16,
                            color: isLiked ? Colors.redAccent : Colors.white70,
                          ),
                          const SizedBox(width: 4),
                          Text('Suka ($likeCount)', style: const TextStyle(fontSize: 12)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    InkWell(
                      onTap: () => _openCommentsDialog(id, authorName),
                      child: Row(
                        children: [
                          const Icon(Icons.chat_bubble_outline_rounded, size: 16, color: Color(0xFF00A2E8)),
                          const SizedBox(width: 4),
                          Text('Komentar ($commentCount)', style: const TextStyle(fontSize: 12)),
                        ],
                      ),
                    ),
                    const Spacer(),
                    PopupMenuButton<String>(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      icon: Icon(
                        Icons.more_vert_rounded,
                        size: 20,
                        color: isDark ? Colors.white70 : Colors.black54,
                      ),
                      onSelected: (value) async {
                        if (value == 'reply') {
                          _replyPrivately(author);
                        } else if (value == 'delete') {
                          await _deleteStatus(id);
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem<String>(
                          value: 'reply',
                          child: Row(
                            children: [
                              Icon(Icons.reply_rounded, size: 18, color: Color(0xFF00A2E8)),
                              SizedBox(width: 8),
                              Text('Balas Pribadi'),
                            ],
                          ),
                        ),
                        if (isMine)
                          const PopupMenuItem<String>(
                            value: 'delete',
                            child: Row(
                              children: [
                                Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                                SizedBox(width: 8),
                                Text('Hapus', style: TextStyle(color: Colors.redAccent)),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = appThemeService.isDarkMode;

    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _chatService.streamStatuses(),
      builder: (context, snapshot) {
        final liveStatuses = (snapshot.data ?? const <Map<String, dynamic>>[])
            .where((s) => !_isExpired(s))
            .toList();
        if (snapshot.hasData) {
          unawaited(_saveStatusesOffline(liveStatuses));
        }
        final statuses = liveStatuses.isNotEmpty || snapshot.connectionState == ConnectionState.active
            ? liveStatuses
            : _cachedStatuses;

        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 16),
          itemCount: statuses.length + 2,
          itemBuilder: (context, index) {
            if (index == 0) return _buildPrayerCard(isDark);
            if (index == 1) return _buildComposerCard(isDark);
            return _buildStatusCard(statuses[index - 2], isDark);
          },
        );
      },
    );
  }
}
