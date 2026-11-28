import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'toon_client.dart';

// "Verbruik vandaag" (gas en stroomafname van het net).
//
// 1. Voorkeur: de meterstand om 00:00 uit de uur-historie van de Toon
//    (hcb_rrd, rra=5yrhours), één keer per dag opgehaald. Vandaag =
//    huidige meterstand − stand om 00:00.
// 2. Terugval: de app onthoudt de eerste meterstand die ze op een dag ziet
//    en rekent vanaf daar ("sinds HH:mm").

// ---------------------------------------------------------------------------
// 1. Meterstand om middernacht uit de Toon-historie
// ---------------------------------------------------------------------------

/// Meterstand op [midnight] uit uurlijkse historiepunten: het laatste punt op
/// of vóór middernacht; is dat er niet, dan het eerste punt binnen 90 minuten
/// erna. Anders null.
double? valueAtMidnight(List<RrdPoint> points, DateTime midnight) {
  RrdPoint? before;
  RrdPoint? after;
  for (final p in points) {
    if (!p.time.isAfter(midnight)) {
      if (before == null || p.time.isAfter(before.time)) before = p;
    } else if (p.time.difference(midnight) <= const Duration(minutes: 90)) {
      if (after == null || p.time.isBefore(after.time)) after = p;
    }
  }
  return (before ?? after)?.value;
}

/// Verschil tussen nu en middernacht, alleen als het aannemelijk is
/// (niet negatief, niet boven [max] per dag). Vangt een andere eenheid of
/// een vervangen meter af.
double? plausibleDiff(double? now, double? atMidnight, {required double max}) {
  if (now == null || atMidnight == null) return null;
  final d = now - atMidnight;
  return d >= 0 && d <= max ? d : null;
}

/// Meterstanden om 00:00 voor één dag (al omgerekend naar m³ / kWh).
class MidnightReadings {
  const MidnightReadings({required this.midnight, this.gasM3, this.elecNormalKwh, this.elecLowKwh});
  final DateTime midnight;
  final double? gasM3;
  final double? elecNormalKwh;
  final double? elecLowKwh;

  static Future<MidnightReadings> fetch(ToonClient client, DateTime midnight, DateTime now) async {
    // Iets vóór middernacht beginnen, zodat het punt van 00:00 (of het laatste
    // ervóór) er zeker bij zit.
    final from = midnight.subtract(const Duration(hours: 2));
    Future<double?> read(String logger) async {
      try {
        final v = valueAtMidnight(await client.getRrd(logger, '5yrhours', from: from, to: now), midnight);
        return v == null ? null : v / 1000.0; // dm³ → m³, Wh → kWh
      } catch (_) {
        return null;
      }
    }

    final gas = read('gas_quantity');
    final nt = read('elec_quantity_nt');
    final lt = read('elec_quantity_lt');
    return MidnightReadings(
      midnight: midnight,
      gasM3: await gas,
      elecNormalKwh: await nt,
      elecLowKwh: await lt,
    );
  }
}

// ---------------------------------------------------------------------------
// 2. Terugval: eigen basis "sinds HH:mm"
// ---------------------------------------------------------------------------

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

// ---------------------------------------------------------------------------
// Samen: wat het scherm toont
// ---------------------------------------------------------------------------

/// Verbruik vandaag; [since] is middernacht als het uit de Toon-historie komt,
/// anders het moment waarop de app begon te meten.
class TodayValue {
  const TodayValue(this.value, this.since, {required this.fromMidnight});
  final double? value;
  final DateTime? since;
  final bool fromMidnight;
}

class TodayUsage {
  const TodayUsage({required this.gas, required this.elec});
  final TodayValue gas;
  final TodayValue elec;
}

/// Combineert beide bronnen. Eén per scherm; haalt de historie hooguit één
/// keer per dag op (bij mislukken opnieuw na 5 minuten).
class TodayUsageService {
  TodayUsageService({DayBaselineStore? store}) : _store = store ?? DayBaselineStore();

  final DayBaselineStore _store;
  MidnightReadings? _midnight;
  DateTime? _lastAttempt;

  Future<TodayUsage> update(ToonClient client, EnergySnapshot s) async {
    final now = s.time;
    final midnight = DateTime(now.year, now.month, now.day);

    final haveToday = _midnight?.midnight == midnight;
    final complete = haveToday &&
        _midnight!.gasM3 != null &&
        _midnight!.elecNormalKwh != null &&
        _midnight!.elecLowKwh != null;
    final mayRetry = _lastAttempt == null ||
        _lastAttempt!.isBefore(midnight) ||
        now.difference(_lastAttempt!) > const Duration(minutes: 5);
    if (!complete && mayRetry) {
      _lastAttempt = now;
      _midnight = await MidnightReadings.fetch(client, midnight, now);
    }

    final estimate = await _store.update(now: now, gasM3: s.gasM3, elecKwh: s.importKwh);
    return combineToday(_midnight, s, estimate);
  }
}

/// Pure combinatie (los te testen).
TodayUsage combineToday(MidnightReadings? m, EnergySnapshot s, TodayEstimate estimate) {
  final day = DateTime(s.time.year, s.time.month, s.time.day);
  final mt = m != null && m.midnight == day ? m : null; // alleen standen van vandaag

  final gas = mt == null ? null : plausibleDiff(s.gasM3, mt.gasM3, max: 50);

  double? elec;
  if (mt != null) {
    final n = plausibleDiff(s.importKwhFor(low: false), mt.elecNormalKwh, max: 150);
    final l = plausibleDiff(s.importKwhFor(low: true), mt.elecLowKwh, max: 150);
    if (n != null && l != null) elec = n + l;
  }

  return TodayUsage(
    gas: gas != null
        ? TodayValue(gas, day, fromMidnight: true)
        : TodayValue(estimate.gasM3, estimate.since, fromMidnight: false),
    elec: elec != null
        ? TodayValue(elec, day, fromMidnight: true)
        : TodayValue(estimate.elecKwh, estimate.since, fromMidnight: false),
  );
}
