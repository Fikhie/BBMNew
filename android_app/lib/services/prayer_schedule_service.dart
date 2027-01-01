Future>> downloadMonthSchedule({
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
    if (joinedLower.contains('shubuh') || joinedLower.contains('subuh') && joinedLower.contains('dzuhur')) {
      headers = cells.map((e) => e.toLowerCase()).toList();
      continue;
    }

    final dayNum = int.tryParse(RegExp(r'\b([1-9]|[12]\d|3[01])\b').firstMatch(cells.first)?.group(0) ?? '');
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