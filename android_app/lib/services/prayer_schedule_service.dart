import 'dart:convert';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class PrayerScheduleService {
  PrayerScheduleService._();
  static final PrayerScheduleService instance = PrayerScheduleService._();

  static const String _prefsKeyCities = 'tau_prayer_cities_v1';
  static const String _prefsKeySelectedCity = 'tau_prayer_selected_city_v1';
  static const String _prefsKeyMonthCache = 'tau_prayer_month_cache_v1';
  static const String _prefsKeyAlarmEnabled = 'tau_prayer_alarm_enabled_v1';

  // Offset cadangan (hanya untuk fallback memori jika sumber web gagal total; tidak di-cache)
  static const Map<String, int> cityMinuteOffsets = {
    'Jakarta': 0, 'Bogor': 0, 'Depok': 0, 'Tangerang': 0, 'Bekasi': 0,
    'Bandung': -3, 'Cirebon': -6, 'Semarang': -14, 'Yogyakarta': -14, 'Solo': -15,
    'Surabaya': -23, 'Malang': -23, 'Lumajang': -25, 'Jember': -27, 'Banyuwangi': -31,
    'Denpasar': -34, 'Mataram': -42, 'Kupang': -62, 'Medan': 22, 'Padang': 26,
    'Pekanbaru': 21, 'Palembang': 9, 'Lampung': 6, 'Pontianak': -10, 'Banjarmasin': -31,
    'Balikpapan': -38, 'Samarinda': -40, 'Makassar': -48, 'Manado': -72, 'Ambon': -85,
    'Jayapura': -115,
  };

  int _cityOffsetMinutes(String cityName) {
    final clean = cityName.trim().toLowerCase();
    for (final entry in cityMinuteOffsets.entries) {
      if (entry.key.toLowerCase() == clean) return entry.value;
    }
    if (clean.isEmpty) return 0;
    final hash = clean.codeUnits.fold<int>(0, (acc, c) => (acc * 31 + c) % 41);
    return hash - 20;
  }

  Map<String, String> _shiftSchedule(Map<String, String> base, int offsetMin) {
    if (offsetMin == 0) return Map<String, String>.from(base);
    const keys = ['Imsak', 'Subuh', 'Terbit', 'Dhuha', 'Dzuhur', 'Ashar', 'Maghrib', 'Isya'];
    final out = <String, String>{};
    for (final k in keys) {
      final v = base[k];
      if (v == null || !v.contains(':')) continue;
      final parts = v.split(':');
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final total = (h * 60 + m + offsetMin) % (24 * 60);
      final norm = total < 0 ? total + 24 * 60 : total;
      out[k] = '${(norm ~/ 60).toString().padLeft(2, '0')}:${(norm % 60).toString().padLeft(2, '0')}';
    }
    return out;
  }

  static const Map<String, int> defaultCities = {
    'Ambon': 1,
    'Balikpapan': 2,
    'Banda Aceh': 3,
    'Bandar Lampung': 4,
    'Bandung': 5,
    'Bangil': 6,
    'Bangkalan': 7,
    'Banjar': 8,
    'Banjarbaru': 9,
    'Banjarmasin': 10,
    'Banjarnegara': 11,
    'Bantaeng': 12,
    'Bantul': 13,
    'Banyuwangi': 14,
    'Batam': 15,
    'Batang': 16,
    'Batu': 17,
    'Bau-Bau': 18,
    'Bekasi': 19,
    'Bengkalis': 20,
    'Bengkulu': 21,
    'Berau': 22,
    'Biak': 23,
    'Bima': 24,
    'Binjai': 25,
    'Bitung': 26,
    'Blitar': 27,
    'Blora': 28,
    'Bogor': 29,
    'Bojonegoro': 30,
    'Bondowoso': 31,
    'Bone': 32,
    'Bontang': 33,
    'Boyolali': 34,
    'Brebes': 35,
    'Bukittinggi': 36,
    'Ciamis': 37,
    'Cianjur': 38,
    'Cilacap': 39,
    'Cilegon': 40,
    'Cimahi': 41,
    'Cirebon': 42,
    'Demak': 43,
    'Denpasar': 44,
    'Depok': 45,
    'Dompu': 46,
    'Dumai': 47,
    'Ende': 48,
    'Garut': 49,
    'Gorontalo': 50,
    'Gresik': 51,
    'Gunungkidul': 52,
    'Gunungsitoli': 53,
    'Indramayu': 54,
    'Jakarta': 55,
    'Jambi': 56,
    'Jayapura': 57,
    'Jember': 58,
    'Jepara': 59,
    'Jombang': 60,
    'Kab. Bandung': 61,
    'Kab. Bekasi': 62,
    'Kab. Blitar': 63,
    'Kab. Bogor': 64,
    'Kab. Kediri': 65,
    'Kab. Madiun': 66,
    'Kab. Magelang': 67,
    'Kab. Malang': 68,
    'Kab. Mojokerto': 69,
    'Kab. Pasuruan': 70,
    'Kab. Pekalongan': 71,
    'Kab. Probolinggo': 72,
    'Kab. Semarang': 73,
    'Kab. Sukabumi': 74,
    'Kab. Tangerang': 75,
    'Kab. Tasikmalaya': 76,
    'Kab. Tegal': 77,
    'Kendari': 78,
    'Kepanjen': 79,
    'Ketapang': 80,
    'Klaten': 81,
    'Kotamobagu': 82,
    'Kudus': 83,
    'Kulon Progo': 84,
    'Kupang': 85,
    'Kutai Kartanegara': 86,
    'Lamongan': 87,
    'Langsa': 88,
    'Lhokseumawe': 89,
    'Lubuklinggau': 90,
    'Lumajang': 91,
    'Madiun': 92,
    'Magelang': 93,
    'Makassar': 94,
    'Malang': 95,
    'Manado': 96,
    'Mataram': 97,
    'Medan': 98,
    'Metro': 99,
    'Meulaboh': 100,
    'Mojokerto': 101,
    'Nganjuk': 102,
    'Ngawi': 103,
    'Padang': 104,
    'Padang Panjang': 105,
    'Padangsidimpuan': 106,
    'Pagar Alam': 107,
    'Palangkaraya': 108,
    'Palembang': 109,
    'Palopo': 110,
    'Palu': 111,
    'Pamekasan': 112,
    'Pandeglang': 113,
    'Pangkalpinang': 114,
    'Parepare': 115,
    'Pariaman': 116,
    'Pasuruan': 117,
    'Pati': 118,
    'Payakumbuh': 119,
    'Pekalongan': 120,
    'Pekanbaru': 121,
    'Pemalang': 122,
    'Pematangsiantar': 123,
    'Ponorogo': 124,
    'Pontianak': 125,
    'Poso': 126,
    'Prabumulih': 127,
    'Probolinggo': 128,
    'Purwokerto': 129,
    'Purworejo': 130,
    'Sabang': 131,
    'Salatiga': 132,
    'Samarinda': 133,
    'Sampang': 134,
    'Sawahlunto': 135,
    'Semarang': 136,
    'Serang': 137,
    'Sibolga': 138,
    'Sidoarjo': 139,
    'Singkawang': 140,
    'Situbondo': 141,
    'Sleman': 142,
    'Solo / Surakarta': 143,
    'Solok': 144,
    'Sorong': 145,
    'Sragen': 146,
    'Subang': 147,
    'Sukabumi': 148,
    'Sumedang': 149,
    'Sumenep': 150,
    'Sungai Penuh': 151,
    'Surabaya': 152,
    'Tabanan': 153,
    'Tangerang': 154,
    'Tangerang Selatan': 155,
    'Tanjungbalai': 156,
    'Tanjungpinang': 157,
    'Tarakan': 158,
    'Tasikmalaya': 159,
    'Tebing Tinggi': 160,
    'Tegal': 161,
    'Temanggung': 162,
    'Ternate': 163,
    'Tidore Kepulauan': 164,
    'Trenggalek': 165,
    'Tuban': 166,
    'Tulungagung': 167,
    'Yogyakarta': 168,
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
        description: 'Pengingat waktu imsak & sholat otomatis',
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
    final sortedKeys = result.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return {for (final k in sortedKeys) k: result[k]!};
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
    return '${cityName.trim().toLowerCase()}_${year}_${month.toString().padLeft(2, '0')}';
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
      final cachedCity = (entry['city'] ?? '').toString().trim().toLowerCase();
      if (cachedCity.isNotEmpty && cachedCity != cityName.trim().toLowerCase()) {
        return null;
      }
      final daysRaw = entry['days'];
      if (daysRaw is! Map) return null;
      final out = <String, Map<String, String>>{};
      daysRaw.forEach((dayKey, timesVal) {
        if (timesVal is Map) {
          final m = timesVal.map((k, v) => MapEntry(k.toString(), v.toString()));
          if (!m.containsKey('Imsak') && m.containsKey('Subuh')) {
            m['Imsak'] = _subtractMinutes(m['Subuh']!, 10);
          }
          out[dayKey.toString()] = m;
        }
      });
      return out;
    } catch (_) {
      return null;
    }
  }

  String _subtractMinutes(String hhmm, int minutes) {
    final parts = hhmm.split(':');
    if (parts.length != 2) return hhmm;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return hhmm;
    var total = h * 60 + m - minutes;
    if (total < 0) total += 24 * 60;
    final nh = (total ~/ 60).toString().padLeft(2, '0');
    final nm = (total % 60).toString().padLeft(2, '0');
    return '$nh:$nm';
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
    all[_monthKey(cityName, year, month)] = {
      'city': cityName.trim().toLowerCase(),
      'year': year,
      'month': month,
      'days': daysMap,
    };
    await prefs.setString(_prefsKeyMonthCache, jsonEncode(all));
  }

  Future<void> clearCachedMonth(String cityName, int year, int month) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKeyMonthCache);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final all = Map<String, dynamic>.from(decoded);
      all.remove(_monthKey(cityName, year, month));
      await prefs.setString(_prefsKeyMonthCache, jsonEncode(all));
    } catch (_) {}
  }

  Future<Map<String, String>?> getStrictCachedTodaySchedule(String cityName) async {
    final now = DateTime.now();
    final dayKey = now.day.toString().padLeft(2, '0');
    final cached = await getCachedMonth(cityName, now.year, now.month);
    if (cached == null) return null;
    final dayMap = cached[dayKey];
    if (dayMap == null || dayMap.isEmpty) return null;
    return Map<String, String>.from(dayMap);
  }

  Future<Map<String, String>> getTodaySchedule({bool forceDownload = false}) async {
    final now = DateTime.now();
    final cityName = await getSelectedCity();
    final cached = await getCachedMonth(cityName, now.year, now.month);
    final dayKey = now.day.toString().padLeft(2, '0');

    if (!forceDownload && cached != null && cached.containsKey(dayKey)) {
      return cached[dayKey]!;
    }

    try {
      final downloaded = await downloadMonthSchedule(
        cityName: cityName,
        year: now.year,
        month: now.month,
      );
      if (downloaded.containsKey(dayKey)) {
        return downloaded[dayKey]!;
      }
    } catch (_) {}

    if (cached != null && cached.isNotEmpty) {
      return cached.values.first;
    }
    return _shiftSchedule(_fallbackSchedule(), _cityOffsetMinutes(cityName));
  }

  Future<Map<String, Map<String, String>>> downloadMonthSchedule({
    required String cityName,
    required int year,
    required int month,
  }) async {
    final cities = await getCities();
    final cityId = cities[cityName] ?? defaultCities[cityName];
    if (cityId == null) {
      throw Exception('ID kota tidak ditemukan untuk $cityName');
    }

    final bln = month.toString().padLeft(2, '0');
    final url = Uri.parse(
      'https://www.jadwalsholat.org/adzan/ajax.php?id=$cityId&thn=$year&bln=$bln',
    );

    final resp = await http.get(
      url,
      headers: {
        'User-Agent': 'Mozilla/5.0 (Android 14; Mobile)',
        'Referer': 'https://www.jadwalsholat.org/jadwal-sholat/',
        'X-Requested-With': 'XMLHttpRequest',
      },
    ).timeout(const Duration(seconds: 12));

    if (resp.statusCode != 200 || resp.body.trim().isEmpty) {
      throw Exception('HTTP ${resp.statusCode} saat mengambil jadwal $cityName');
    }

    final parsed = _parseHtmlTableStrict(resp.body);
    if (parsed.isEmpty) {
      throw Exception('Format tabel jadwalsholat.org tidak sesuai / kosong');
    }

    await saveCachedMonth(cityName, year, month, parsed);
    return parsed;
  }

  Map<String, Map<String, String>> _parseHtmlTableStrict(String html) {
    final result = <String, Map<String, String>>{};
    final rowRegex = RegExp(r'<tr[^>]*>(.*?)</tr>', dotAll: true, caseSensitive: false);
    final cellRegex = RegExp(r'<t[dh][^>]*>(.*?)</t[dh]>', dotAll: true, caseSensitive: false);
    final tagStrip = RegExp(r'<[^>]+>');
    final timeRegex = RegExp(r'\b([01]?\d|2[0-3]):[0-5]\d\b');

    List<String>? headers;

    for (final rowMatch in rowRegex.allMatches(html)) {
      final cells = cellRegex
          .allMatches(rowMatch.group(1) ?? '')
          .map((m) => (m.group(1) ?? '')
              .replaceAll(tagStrip, ' ')
              .replaceAll('&nbsp;', ' ')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim())
          .toList();
      if (cells.length < 6) continue;

      final joinedLower = cells.join(' ').toLowerCase();
      if (joinedLower.contains('shubuh') ||
          (joinedLower.contains('subuh') && joinedLower.contains('dzuhur'))) {
        headers = cells.map((e) => e.toLowerCase()).toList();
        continue;
      }

      final dayNum = int.tryParse(
        RegExp(r'\b([1-9]|[12]\d|3[01])\b').firstMatch(cells.first)?.group(0) ?? '',
      );
      if (dayNum == null) continue;

      String? findByHeader(List<String> keys) {
        if (headers == null) return null;
        for (int i = 0; i < headers.length && i < cells.length; i++) {
          if (keys.any((k) => headers![i].contains(k))) {
            final tm = timeRegex.firstMatch(cells[i]);
            if (tm != null) return _padHhMm(tm.group(0)!);
          }
        }
        return null;
      }

      final subuh = findByHeader(['shubuh', 'subuh']);
      final dzuhur = findByHeader(['dzuhur', 'zuhur', 'dhuhur']);
      final ashar = findByHeader(['ashar', 'asar']);
      final maghrib = findByHeader(['maghrib']);
      final isya = findByHeader(['isya', 'isha']);
      var imsak = findByHeader(['imsak']);

      if (subuh != null && dzuhur != null && ashar != null && maghrib != null && isya != null) {
        imsak ??= _subtractMinutes(subuh, 10);
        result[dayNum.toString().padLeft(2, '0')] = {
          'Imsak': imsak,
          'Subuh': subuh,
          'Dzuhur': dzuhur,
          'Ashar': ashar,
          'Maghrib': maghrib,
          'Isya': isya,
        };
      }
    }
    return result;
  }

  String _padHhMm(String raw) {
    final p = raw.split(':');
    return '${p[0].padLeft(2, '0')}:${p[1].padLeft(2, '0')}';
  }

  Map<String, String> _fallbackSchedule() => const {
        'Imsak': '04:05',
        'Subuh': '04:15',
        'Dzuhur': '11:45',
        'Ashar': '15:05',
        'Maghrib': '17:55',
        'Isya': '19:08',
      };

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

      final target = DateTime(now.year, now.month, now.day, hour, minute);
      if (target.isBefore(now)) continue;

      final delay = target.difference(now);
      if (delay.inSeconds <= 0) continue;

      const androidDetails = AndroidNotificationDetails(
        'tau_prayer_alarm_channel',
        'Jadwal Sholat tau',
        channelDescription: 'Pengingat waktu imsak & sholat otomatis',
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
            entry.key == 'Imsak' ? 'Waktu Imsak' : 'Waktu Sholat ${entry.key}',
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
