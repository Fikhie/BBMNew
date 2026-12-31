import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

class PrayerScheduleService {
  PrayerScheduleService._();
  static final PrayerScheduleService instance = PrayerScheduleService._();

  static const String _prefsKeyCities = 'tau_prayer_cities_v1';
  static const String _prefsKeySelectedCity = 'tau_prayer_selected_city_v1';
  static const String _prefsKeyMonthCache = 'tau_prayer_month_cache_v1';
  static const String _prefsKeyAlarmEnabled = 'tau_prayer_alarm_enabled_v1';

  static const Map<String, int> defaultCities = {
    'Lumajang': 176,
    'Jakarta': 1,
    'Surabaya': 266,
    'Bandung': 14,
    'Yogyakarta': 307,
    'Semarang': 252,
    'Malang': 185,
    'Medan': 192,
    'Makassar': 183,
    'Denpasar': 74,
  };

  final FlutterLocalNotificationsPlugin _notifications = FlutterLocalNotificationsPlugin();
  bool _notifInitialized = false;

  Future<void> initNotifications() async {
    if (_notifInitialized) return;
    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: androidSettings);
    try {
      await _notifications.initialize(settings);
      const channel = AndroidNotificationChannel(
        'tau_prayer_alarm_channel',
        'Jadwal Sholat tau',
        description: 'Pengingat waktu sholat otomatis',
        importance: Importance.max,
        playSound: true,
      );
      final androidPlugin =
          _notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.createNotificationChannel(channel);
      await androidPlugin?.requestNotificationsPermission();
      _notifInitialized = true;
    } catch (_) {}
  }

  Future<Map<String, int>> getCities() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKeyCities);
    final result = Map<String, int>.from(defaultCities);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        decoded.forEach((k, v) {
          final id = int.tryParse(v.toString());
          if (id != null && id > 0) result[k] = id;
        });
      } catch (_) {}
    }
    return result;
  }

  Future<String> getSelectedCity() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefsKeySelectedCity) ?? 'Lumajang';
  }

  Future<void> setSelectedCity(String cityName) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKeySelectedCity, cityName);
  }

  Future<bool> isAlarmEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefsKeyAlarmEnabled) ?? false;
  }

  Future<void> setAlarmEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsKeyAlarmEnabled, enabled);
    if (enabled) {
      await scheduleTodayAlarms();
    } else {
      await cancelAllAlarms();
    }
  }

  String _monthKey(String cityName, int year, int month) {
    return '${cityName.toLowerCase()}_${year}_${month.toString().padLeft(2, '0')}';
  }

  Future<Map<String, Map<String, String>>?> getCachedMonth(
    String cityName,
    int year,
    int month,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKeyMonthCache);
    if (raw == null || raw.isEmpty) return null;
    try {
      final all = jsonDecode(raw) as Map<String, dynamic>;
      final entry = all[_monthKey(cityName, year, month)];
      if (entry is! Map) return null;
      final out = <String, Map<String, String>>{};
      entry.forEach((dayKey, timesVal) {
        if (timesVal is Map) {
          out[dayKey.toString()] = timesVal.map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          );
        }
      });
      return out;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCachedMonth(
    String cityName,
    int year,
    int month,
    Map<String, Map<String, String>> daysMap,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKeyMonthCache);
    Map<String, dynamic> all = {};
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) all = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    all[_monthKey(cityName, year, month)] = daysMap;
    await prefs.setString(_prefsKeyMonthCache, jsonEncode(all));
  }

  Future<Map<String, String>> getTodaySchedule({bool forceDownload = false}) async {
    final now = DateTime.now();
    final cityName = await getSelectedCity();
    final cached = await getCachedMonth(cityName, now.year, now.month);
    final dayKey = now.day.toString().padLeft(2, '0');

    if (!forceDownload && cached != null && cached.containsKey(dayKey)) {
      return cached[dayKey]!;
    }

    final downloaded = await downloadMonthSchedule(
      cityName: cityName,
      year: now.year,
      month: now.month,
    );
    if (downloaded.containsKey(dayKey)) {
      return downloaded[dayKey]!;
    }
    if (cached != null && cached.isNotEmpty) {
      return cached.values.first;
    }
    return _fallbackSchedule();
  }

  Future<Map<String, Map<String, String>>> downloadMonthSchedule({
    required String cityName,
    required int year,
    required int month,
  }) async {
    final cities = await getCities();
    final cityId = cities[cityName] ?? defaultCities[cityName] ?? 176;
    final url = Uri.parse(
      'https://www.jadwalsholat.org/adzan/ajax.php?id=$cityId&thn=$year&bln=${month.toString().padLeft(2, '0')}',
    );

    try {
      final resp = await http.get(url, headers: {
        'User-Agent': 'Mozilla/5.0',
        'Referer': 'https://www.jadwalsholat.org/jadwal-sholat/',
      }).timeout(const Duration(seconds: 12));

      if (resp.statusCode == 200 && resp.body.isNotEmpty) {
        final parsed = _parseHtmlTable(resp.body);
        if (parsed.isNotEmpty) {
          await saveCachedMonth(cityName, year, month, parsed);
          return parsed;
        }
      }
    } catch (_) {}

    // Fallback ke halaman utama jadwalsholat.org jika ajax berubah
    try {
      final pageResp = await http.get(
        Uri.parse('https://www.jadwalsholat.org/jadwal-sholat/'),
        headers: {'User-Agent': 'Mozilla/5.0'},
      ).timeout(const Duration(seconds: 12));
      if (pageResp.statusCode == 200 && pageResp.body.isNotEmpty) {
        final parsed = _parseHtmlTable(pageResp.body);
        if (parsed.isNotEmpty) {
          await saveCachedMonth(cityName, year, month, parsed);
          return parsed;
        }
      }
    } catch (_) {}

    final cached = await getCachedMonth(cityName, year, month);
    if (cached != null && cached.isNotEmpty) return cached;

    final generated = _generateFallbackMonth(year, month);
    await saveCachedMonth(cityName, year, month, generated);
    return generated;
  }

  Map<String, Map<String, String>> _parseHtmlTable(String html) {
    final result = <String, Map<String, String>>{};
    final rowRegex = RegExp(r'<tr[^>]*>(.*?)</tr>', dotAll: true, caseSensitive: false);
    final cellRegex = RegExp(r'<t[dh][^>]*>(.*?)</t[dh]>', dotAll: true, caseSensitive: false);
    final tagStrip = RegExp(r'<[^>]+>');
    final timeRegex = RegExp(r'\b(\d{1,2}:\d{2})\b');

    for (final rowMatch in rowRegex.allMatches(html)) {
      final rowHtml = rowMatch.group(1) ?? '';
      final cells = cellRegex
          .allMatches(rowHtml)
          .map((m) => (m.group(1) ?? '').replaceAll(tagStrip, ' ').replaceAll('&nbsp;', ' ').trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (cells.length < 6) continue;

      final dayNum = int.tryParse(RegExp(r'\d+').firstMatch(cells.first)?.group(0) ?? '');
      if (dayNum == null || dayNum < 1 || dayNum > 31) continue;

      final times = <String>[];
      for (final c in cells.skip(1)) {
        final tm = timeRegex.firstMatch(c);
        if (tm != null) times.add(tm.group(1)!);
      }
      if (times.length >= 5) {
        final key = dayNum.toString().padLeft(2, '0');
        final hasImsak = times.length >= 7;
        result[key] = {
          'Subuh': hasImsak ? times[1] : times[0],
          'Dzuhur': hasImsak ? times[3] : times[2],
          'Ashar': hasImsak ? times[4] : times[3],
          'Maghrib': hasImsak ? times[5] : times[4],
          'Isya': hasImsak ? times[6] : times[times.length - 1],
        };
      }
    }
    return result;
  }

  Map<String, String> _fallbackSchedule() => const {
        'Subuh': '04:15',
        'Dzuhur': '11:45',
        'Ashar': '15:05',
        'Maghrib': '17:55',
        'Isya': '19:08',
      };

  Map<String, Map<String, String>> _generateFallbackMonth(int year, int month) {
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final map = <String, Map<String, String>>{};
    for (int d = 1; d <= daysInMonth; d++) {
      final key = d.toString().padLeft(2, '0');
      map[key] = _fallbackSchedule();
    }
    return map;
  }

  Future<void> scheduleTodayAlarms() async {
    await initNotifications();
    final enabled = await isAlarmEnabled();
    if (!enabled) return;

    final city = await getSelectedCity();
    final schedule = await getTodaySchedule();
    final now = DateTime.now();

    int idx = 700;
    for (final entry in schedule.entries) {
      final parts = entry.value.split(':');
      if (parts.length != 2) continue;
      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);
      if (hour == null || minute == null) continue;

      var target = DateTime(now.year, now.month, now.day, hour, minute);
      if (target.isBefore(now)) continue;

      final delay = target.difference(now);
      if (delay.inSeconds <= 0) continue;

      const androidDetails = AndroidNotificationDetails(
        'tau_prayer_alarm_channel',
        'Jadwal Sholat tau',
        channelDescription: 'Pengingat waktu sholat otomatis',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
      );
      try {
        Future.delayed(delay, () async {
          final stillEnabled = await isAlarmEnabled();
          if (!stillEnabled) return;
          await _notifications.show(
            idx,
            'Waktu Sholat ${entry.key}',
            'Sudah masuk waktu ${entry.key} (${entry.value}) • $city',
            const NotificationDetails(android: androidDetails),
          );
        });
      } catch (_) {}
      idx++;
    }
  }

  Future<void> cancelAllAlarms() async {
    try {
      await _notifications.cancelAll();
    } catch (_) {}
  }
}
