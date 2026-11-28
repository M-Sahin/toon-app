import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Terugval voor "verbruik vandaag" als de Toon zelf geen dagtotalen geeft:
/// de app onthoudt de eerste meterstand die ze op een dag ziet en rekent
/// vanaf daar. Het resultaat is dus verbruik *sinds* dat moment, niet per se
/// sinds middernacht; [TodayEstimate.since] zegt vanaf wanneer.

class DayBaseline {
  const DayBaseline({required this.day, required this.since, this.gasM3, this.elecKwh});

  /// Datum als yyyy-mm-dd (lokale tijd).
  final String day;
  final DateTime since;
  final double? gasM3;
  final double? elecKwh;

  Map<String, dynamic> toJson() => {
        'day': day,
        'since': since.toIso8601String(),
        if (gasM3 != null) 'gas': gasM3,
        if (elecKwh != null) 'elec': elecKwh,
      };

  static DayBaseline? fromJson(dynamic j) {
    if (j is! Map) return null;
    final day = j['day'], since = DateTime.tryParse('${j['since']}');
    if (day is! String || since == null) return null;
    return DayBaseline(
      day: day,
      since: since,
      gasM3: (j['gas'] as num?)?.toDouble(),
      elecKwh: (j['elec'] as num?)?.toDouble(),
    );
  }
}

class TodayEstimate {
  const TodayEstimate({required this.since, this.gasM3, this.elecKwh});
  final DateTime since;
  final double? gasM3;
  final double? elecKwh;
}

String dayKey(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

/// Pure rekenlogica (los te testen): werkt de basis bij en geeft het verbruik
/// sinds die basis terug.
(DayBaseline, TodayEstimate) estimateToday(
  DayBaseline? stored, {
  required DateTime now,
  double? gasM3,
  double? elecKwh,
}) {
  final today = dayKey(now);
  var b = stored;

  // Nieuwe dag, of een meterstand lager dan de basis (meter vervangen of
  // teruggezet): opnieuw beginnen vanaf nu.
  final reset = b == null ||
      b.day != today ||
      (gasM3 != null && b.gasM3 != null && gasM3 < b.gasM3!) ||
      (elecKwh != null && b.elecKwh != null && elecKwh < b.elecKwh!);
  if (reset) {
    b = DayBaseline(day: today, since: now, gasM3: gasM3, elecKwh: elecKwh);
  } else if ((b.gasM3 == null && gasM3 != null) || (b.elecKwh == null && elecKwh != null)) {
    // Een meter die eerder ontbrak: vanaf nu meetellen.
    b = DayBaseline(
      day: b.day,
      since: b.since,
      gasM3: b.gasM3 ?? gasM3,
      elecKwh: b.elecKwh ?? elecKwh,
    );
  }

  double? diff(double? current, double? base) =>
      current == null || base == null ? null : current - base;

  return (
    b,
    TodayEstimate(
      since: b.since,
      gasM3: diff(gasM3, b.gasM3),
      elecKwh: diff(elecKwh, b.elecKwh),
    ),
  );
}

/// Bewaart de basis in shared_preferences, zodat ze een herstart overleeft.
class DayBaselineStore {
  static const _key = 'day_baseline';

  Future<TodayEstimate> update({required DateTime now, double? gasM3, double? elecKwh}) async {
    final prefs = await SharedPreferences.getInstance();
    DayBaseline? stored;
    try {
      final raw = prefs.getString(_key);
      if (raw != null) stored = DayBaseline.fromJson(jsonDecode(raw));
    } on FormatException {
      stored = null;
    }
    final (base, estimate) = estimateToday(stored, now: now, gasM3: gasM3, elecKwh: elecKwh);
    if (!identical(base, stored)) {
      await prefs.setString(_key, jsonEncode(base.toJson()));
    }
    return estimate;
  }
}
