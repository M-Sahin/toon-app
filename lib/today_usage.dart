import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'tariffs.dart';
import 'toon_client.dart';

// "Verbruik vandaag" (gas en stroomafname van het net).
//
// 1. Voorkeur: de uur-historie van de Toon (hcb_rrd, rra=5yrhours), één keer
//    per dag opgehaald. Vandaag = huidige meterstand − de vroegste stand van
//    vandaag: die van 00:00, of (bij een Toon die pas vandaag begon te loggen)
//    het eerste uurpunt van vandaag — dan "sinds HH:mm".
// 2. Terugval als de Toon niets geeft: de app onthoudt de eerste meterstand
//    die ze op een dag ziet ("sinds HH:mm").

// ---------------------------------------------------------------------------
// 1. Vroegste meterstand van vandaag uit de Toon-historie
// ---------------------------------------------------------------------------

/// Een meterstand met het moment waarop die gold.
class StartReading {
  const StartReading(this.value, this.time);
  final double value;
  final DateTime time;
}

/// Vroegste stand van de dag die op [midnight] begint: het laatste punt op of
/// vóór middernacht (geldt als 00:00), anders het eerste punt van vandaag.
/// Lege punten (null/NaN) zitten al niet in [points].
StartReading? dayStart(List<RrdPoint> points, DateTime midnight) {
  final dayEnd = midnight.add(const Duration(days: 1));
  RrdPoint? before;
  RrdPoint? first;
  for (final p in points) {
    if (!p.time.isAfter(midnight)) {
      if (before == null || p.time.isAfter(before.time)) before = p;
    } else if (p.time.isBefore(dayEnd)) {
      if (first == null || p.time.isBefore(first.time)) first = p;
    }
  }
  if (before != null) return StartReading(before.value, midnight);
  if (first != null) return StartReading(first.value, first.time);
  return null;
}

/// Verschil tussen nu en de beginstand, alleen als het aannemelijk is
/// (niet negatief, niet boven [max] per dag). Vangt een andere eenheid of
/// een vervangen meter af.
double? plausibleDiff(double? now, double? start, {required double max}) {
  if (now == null || start == null) return null;
  final d = now - start;
  return d >= 0 && d <= max ? d : null;
}

/// Beginstanden van één dag (al omgerekend naar m³ / kWh).
class DayStarts {
  const DayStarts({required this.midnight, this.gas, this.elecNormal, this.elecLow});
  final DateTime midnight;
  final StartReading? gas;
  final StartReading? elecNormal;
  final StartReading? elecLow;

  bool get complete => gas != null && elecNormal != null && elecLow != null;

  static Future<DayStarts> fetch(ToonClient client, DateTime midnight, DateTime now) async {
    // Iets vóór middernacht beginnen, zodat het punt van 00:00 (of het laatste
    // ervóór) er zeker bij zit.
    final from = midnight.subtract(const Duration(hours: 2));
    Future<StartReading?> read(String logger) async {
      try {
        final r = dayStart(await client.getRrd(logger, '5yrhours', from: from, to: now), midnight);
        // dm³ → m³, Wh → kWh
        return r == null ? null : StartReading(r.value / 1000.0, r.time);
      } catch (_) {
        return null;
      }
    }

    final gas = read('gas_quantity');
    final nt = read('elec_quantity_nt');
    final lt = read('elec_quantity_lt');
    return DayStarts(midnight: midnight, gas: await gas, elecNormal: await nt, elecLow: await lt);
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

/// Verbruik vandaag, geteld vanaf [since]: middernacht ([fromMidnight]), het
/// eerste uurpunt van de Toon vandaag, of het moment waarop de app begon te meten.
class TodayValue {
  const TodayValue(this.value, this.since, {required this.fromMidnight});
  final double? value;
  final DateTime? since;
  final bool fromMidnight;
}

class TodayUsage {
  const TodayUsage({required this.gas, required this.elec, this.elecNormalKwh, this.elecLowKwh});
  final TodayValue gas;
  final TodayValue elec;

  /// Stroom vandaag per tarief; alleen bekend als het uit de Toon-historie komt.
  final double? elecNormalKwh;
  final double? elecLowKwh;
}

/// Combineert beide bronnen. Eén voor de hele app; haalt de historie hooguit
/// één keer per dag op (bij een onvolledig antwoord opnieuw na 5 minuten).
class TodayUsageService {
  TodayUsageService({DayBaselineStore? store}) : _store = store ?? DayBaselineStore();

  final DayBaselineStore _store;
  DayStarts? _starts;
  DateTime? _lastAttempt;

  Future<TodayUsage> update(ToonClient client, EnergySnapshot s) async {
    final now = s.time;
    final midnight = DateTime(now.year, now.month, now.day);

    final complete = _starts?.midnight == midnight && _starts!.complete;
    final mayRetry = _lastAttempt == null ||
        _lastAttempt!.isBefore(midnight) ||
        now.difference(_lastAttempt!) > const Duration(minutes: 5);
    if (!complete && mayRetry) {
      _lastAttempt = now;
      _starts = await DayStarts.fetch(client, midnight, now);
    }

    final estimate = await _store.update(now: now, gasM3: s.gasM3, elecKwh: s.importKwh);
    return combineToday(_starts, s, estimate);
  }
}

/// Pure combinatie (los te testen).
TodayUsage combineToday(DayStarts? starts, EnergySnapshot s, TodayEstimate estimate) {
  final day = DateTime(s.time.year, s.time.month, s.time.day);
  final st = starts != null && starts.midnight == day ? starts : null; // alleen van vandaag

  TodayValue? gas;
  final g = st?.gas;
  if (g != null) {
    final d = plausibleDiff(s.gasM3, g.value, max: 50);
    if (d != null) gas = TodayValue(d, g.time, fromMidnight: g.time == day);
  }

  TodayValue? elec;
  double? normalKwh, lowKwh;
  final n = st?.elecNormal, l = st?.elecLow;
  if (n != null && l != null) {
    final dn = plausibleDiff(s.importKwhFor(low: false), n.value, max: 150);
    final dl = plausibleDiff(s.importKwhFor(low: true), l.value, max: 150);
    if (dn != null && dl != null) {
      // Het latere van de twee beginmomenten bepaalt vanaf wanneer het telt.
      final since = n.time.isAfter(l.time) ? n.time : l.time;
      elec = TodayValue(dn + dl, since, fromMidnight: since == day);
      normalKwh = dn;
      lowKwh = dl;
    }
  }

  return TodayUsage(
    gas: gas ?? TodayValue(estimate.gasM3, estimate.since, fromMidnight: false),
    elec: elec ?? TodayValue(estimate.elecKwh, estimate.since, fromMidnight: false),
    elecNormalKwh: normalKwh,
    elecLowKwh: lowKwh,
  );
}

/// Kosten van vandaag (€): verbruik × tarief plus vaste kosten over dezelfde
/// periode (vanaf het beginmoment tot [now]). Null als er geen verbruik bekend is.
double? todayCost(TodayUsage u, Tariffs t, DateTime now) {
  final gas = u.gas.value;
  final elec = u.elec.value;
  if (gas == null && elec == null) return null;
  final elecCost = u.elecNormalKwh != null && u.elecLowKwh != null
      ? u.elecNormalKwh! * t.elecNormal + u.elecLowKwh! * t.elecLow
      : (elec ?? 0) * t.elecNormal;
  final since = [u.gas.since, u.elec.since].whereType<DateTime>().fold<DateTime?>(
      null, (a, b) => a == null || b.isBefore(a) ? b : a);
  final days = since == null ? 0.0 : now.difference(since).inMilliseconds / Duration.millisecondsPerDay;
  return elecCost + (gas ?? 0) * t.gas + t.fixedPerDay * (days < 0 ? 0 : days);
}
