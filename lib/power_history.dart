import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Stroomverbruik-metingen van het laatste uur, gedeeld door de hele app en
/// bewaard op de telefoon. Zo blijft de grafiek staan als je van tabblad
/// wisselt of de app afsluit.
class PowerHistory {
  PowerHistory._();
  static final instance = PowerHistory._();

  static const window = Duration(hours: 1);
  static const _key = 'power_history';

  final List<(DateTime, double)> _samples = [];
  String? _host;
  Future<void>? _loading;

  List<(DateTime, double)> get samples => List.unmodifiable(_samples);

  /// Laadt eenmalig de bewaarde metingen voor deze Toon.
  Future<void> load(String host) {
    if (_host == host && _loading != null) return _loading!;
    _host = host;
    _samples.clear();
    return _loading = _read(host);
  }

  Future<void> _read(String host) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return;
      final j = jsonDecode(raw);
      if (j is! Map || j['host'] != host || j['s'] is! List) return;
      final loaded = <(DateTime, double)>[];
      for (final e in j['s'] as List) {
        if (e is List && e.length == 2 && e[0] is num && e[1] is num) {
          loaded.add((
            DateTime.fromMillisecondsSinceEpoch((e[0] as num).toInt() * 1000),
            (e[1] as num).toDouble(),
          ));
        }
      }
      // Metingen die binnenkwamen tijdens het laden achteraan laten staan.
      _samples.insertAll(0, loaded);
      trimSamples(_samples, DateTime.now());
    } on FormatException {
      // Kapotte opslag: gewoon opnieuw beginnen.
    }
  }

  Future<void> add(DateTime time, double watts) async {
    if (_samples.isNotEmpty && !time.isAfter(_samples.last.$1)) return;
    _samples.add((time, watts));
    trimSamples(_samples, time);
    final host = _host;
    if (host == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        'host': host,
        's': [
          for (final (t, w) in _samples) [t.millisecondsSinceEpoch ~/ 1000, w.round()],
        ],
      }),
    );
  }
}

/// Gooit metingen ouder dan [PowerHistory.window] weg (ten opzichte van [now]).
void trimSamples(List<(DateTime, double)> samples, DateTime now) {
  final cutoff = now.subtract(PowerHistory.window);
  samples.removeWhere((s) => s.$1.isBefore(cutoff));
}

/// Splitst metingen in aaneengesloten stukken: tussen twee metingen die meer
/// dan [maxGap] uit elkaar liggen (app was dicht) komt een onderbreking.
List<List<(DateTime, double)>> splitAtGaps(List<(DateTime, double)> samples,
    {Duration maxGap = const Duration(seconds: 45)}) {
  final parts = <List<(DateTime, double)>>[];
  for (final s in samples) {
    if (parts.isEmpty || s.$1.difference(parts.last.last.$1) > maxGap) {
      parts.add([s]);
    } else {
      parts.last.add(s);
    }
  }
  return parts;
}

/// Vult gaten in de eigen metingen ([own], elke 10 s) met de 5-minutenpunten
/// van de Toon ([toon]). Een Toon-punt telt alleen mee als de app rond dat
/// moment (± [margin]) zelf niet mat. Alles binnen het laatste uur, gesorteerd.
List<(DateTime, double)> mergeWithToon(
  List<(DateTime, double)> own,
  List<(DateTime, double)> toon,
  DateTime now, {
  Duration margin = const Duration(minutes: 2),
}) {
  final cutoff = now.subtract(PowerHistory.window);
  final parts = splitAtGaps(own);
  bool covered(DateTime t) => parts.any((p) =>
      !t.isBefore(p.first.$1.subtract(margin)) && !t.isAfter(p.last.$1.add(margin)));

  final merged = [
    for (final s in own)
      if (!s.$1.isBefore(cutoff)) s,
    for (final s in toon)
      if (!s.$1.isBefore(cutoff) && !s.$1.isAfter(now) && !covered(s.$1)) s,
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return merged;
}
