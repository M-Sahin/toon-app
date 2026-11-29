import 'tariffs.dart';
import 'toon_client.dart';

/// Kosten van het verbruik per uur, dag, week, maand of jaar, berekend uit de
/// meterstand-historie van de Toon (hcb_rrd) en de tarieven. Zonder vaste kosten.
///
/// Uur/dag/week gebruiken de uurstanden (rra=5yrhours), maand/jaar de
/// dagstanden (rra=10yrdays). Verbruik in een periode = verschil tussen
/// opeenvolgende standen; het lopende stuk wordt aangevuld met de live meterstand.

enum CostPeriod {
  hour('Uur', 24, 'Laatste 24 uur', 'Dit uur'),
  day('Dag', 30, 'Laatste 30 dagen', 'Vandaag'),
  week('Week', 12, 'Laatste 12 weken', 'Deze week'),
  month('Maand', 12, 'Laatste 12 maanden', 'Deze maand'),
  year('Jaar', 5, 'Laatste 5 jaar', 'Dit jaar');

  const CostPeriod(this.label, this.count, this.rangeLabel, this.currentLabel);
  final String label;

  /// Aantal perioden in de grafiek (inclusief de lopende).
  final int count;
  final String rangeLabel;
  final String currentLabel;

  bool get usesDays => this == month || this == year;
  String get rra => usesDays ? '10yrdays' : '5yrhours';
}

DateTime bucketStart(CostPeriod p, DateTime t) => switch (p) {
      CostPeriod.hour => DateTime(t.year, t.month, t.day, t.hour),
      CostPeriod.day => DateTime(t.year, t.month, t.day),
      CostPeriod.week => DateTime(t.year, t.month, t.day - (t.weekday - 1)),
      CostPeriod.month => DateTime(t.year, t.month),
      CostPeriod.year => DateTime(t.year),
    };

DateTime nextBucket(CostPeriod p, DateTime s) => switch (p) {
      CostPeriod.hour => DateTime(s.year, s.month, s.day, s.hour + 1),
      CostPeriod.day => DateTime(s.year, s.month, s.day + 1),
      CostPeriod.week => DateTime(s.year, s.month, s.day + 7),
      CostPeriod.month => DateTime(s.year, s.month + 1),
      CostPeriod.year => DateTime(s.year + 1),
    };

DateTime previousBucket(CostPeriod p, DateTime s) => switch (p) {
      CostPeriod.hour => DateTime(s.year, s.month, s.day, s.hour - 1),
      CostPeriod.day => DateTime(s.year, s.month, s.day - 1),
      CostPeriod.week => DateTime(s.year, s.month, s.day - 7),
      CostPeriod.month => DateTime(s.year, s.month - 1),
      CostPeriod.year => DateTime(s.year - 1),
    };

/// Begintijden van de laatste [CostPeriod.count] perioden, oudste eerst.
List<DateTime> bucketStarts(CostPeriod p, DateTime now) {
  final out = <DateTime>[bucketStart(p, now)];
  while (out.length < p.count) {
    out.insert(0, previousBucket(p, out.first));
  }
  return out;
}

/// Verdeelt het verbruik tussen opeenvolgende meterstanden over de perioden.
/// Ligt er meer dan één periode tussen twee standen (ontbrekende punten), dan
/// wordt het verbruik naar rato van de tijd verdeeld. Een dalende stand
/// (meter vervangen) telt niet mee.
Map<DateTime, double> usageByBucket(CostPeriod p, List<(DateTime, double)> readings) {
  final r = [...readings]..sort((a, b) => a.$1.compareTo(b.$1));
  final out = <DateTime, double>{};
  for (var i = 0; i + 1 < r.length; i++) {
    final (t0, v0) = r[i];
    final (t1, v1) = r[i + 1];
    final delta = v1 - v0;
    final span = t1.difference(t0).inMilliseconds;
    if (delta < 0 || span <= 0) continue;
    var s = bucketStart(p, t0);
    while (s.isBefore(t1)) {
      final e = nextBucket(p, s);
      final from = s.isAfter(t0) ? s : t0;
      final to = e.isBefore(t1) ? e : t1;
      final part = to.difference(from).inMilliseconds;
      if (part > 0) out[s] = (out[s] ?? 0) + delta * part / span;
      s = e;
    }
  }
  return out;
}

/// Verbruik in één periode.
class CostBucket {
  const CostBucket({
    required this.start,
    required this.end,
    required this.hasData,
    this.elecNormalKwh = 0,
    this.elecLowKwh = 0,
    this.gasM3 = 0,
    this.exportKwh = 0,
  });

  final DateTime start;
  final DateTime end;

  /// Er zijn meterstanden voor (een deel van) deze periode.
  final bool hasData;
  final double elecNormalKwh;
  final double elecLowKwh;
  final double gasM3;
  final double exportKwh;

  double get elecKwh => elecNormalKwh + elecLowKwh;

  double elecCost(Tariffs t) => elecNormalKwh * t.elecNormal + elecLowKwh * t.elecLow;
  double gasCost(Tariffs t) => gasM3 * t.gas;
  double feedIn(Tariffs t) => exportKwh * (t.feedInPerKwh ?? 0);

  /// Kosten van het verbruik (geen vaste kosten), minus eventuele terugleververgoeding.
  double total(Tariffs t) => elecCost(t) + gasCost(t) - feedIn(t);

  /// Kosten binnen het filter.
  double totalFor(CostFilter f, Tariffs t) => switch (f) {
        CostFilter.all => total(t),
        CostFilter.elec => elecCost(t) - feedIn(t),
        CostFilter.gas => gasCost(t),
      };
}

/// Welke kosten het kostenscherm toont.
enum CostFilter {
  all('Alles'),
  elec('Stroom'),
  gas('Gas');

  const CostFilter(this.label);
  final String label;
}

/// Live meterstanden om het lopende stuk aan te vullen (kWh / m³).
class LiveReadings {
  const LiveReadings({
    required this.time,
    this.gasM3,
    this.elecNormalKwh,
    this.elecLowKwh,
    this.exportNormalKwh,
    this.exportLowKwh,
  });

  factory LiveReadings.fromSnapshot(EnergySnapshot s) => LiveReadings(
        time: s.time,
        gasM3: s.gasM3,
        elecNormalKwh: s.importKwhFor(low: false),
        elecLowKwh: s.importKwhFor(low: true),
        exportNormalKwh: s.exportKwhFor(low: false),
        exportLowKwh: s.exportKwhFor(low: true),
      );

  final DateTime time;
  final double? gasM3;
  final double? elecNormalKwh;
  final double? elecLowKwh;
  final double? exportNormalKwh;
  final double? exportLowKwh;
}

/// Voegt de live stand toe als die aannemelijk aansluit op de historie
/// (niet lager, en niet meer dan [maxJump] hoger dan het laatste punt).
List<(DateTime, double)> withLive(
    List<(DateTime, double)> history, DateTime time, double? live, {required double maxJump}) {
  if (live == null || history.isEmpty) return history;
  final last = history.reduce((a, b) => a.$1.isAfter(b.$1) ? a : b);
  if (!time.isAfter(last.$1)) return history;
  final d = live - last.$2;
  return d >= 0 && d <= maxJump ? [...history, (time, live)] : history;
}

/// Zet de reeksen per meter om in perioden (pure functie, los te testen).
List<CostBucket> buildBuckets(
  CostPeriod p,
  DateTime now, {
  required List<(DateTime, double)> gas,
  required List<(DateTime, double)> elecNormal,
  required List<(DateTime, double)> elecLow,
  List<(DateTime, double)> exportNormal = const [],
  List<(DateTime, double)> exportLow = const [],
}) {
  final g = usageByBucket(p, gas);
  final n = usageByBucket(p, elecNormal);
  final l = usageByBucket(p, elecLow);
  final en = usageByBucket(p, exportNormal);
  final el = usageByBucket(p, exportLow);
  return [
    for (final s in bucketStarts(p, now))
      CostBucket(
        start: s,
        end: nextBucket(p, s),
        hasData: g.containsKey(s) || n.containsKey(s) || l.containsKey(s),
        gasM3: g[s] ?? 0,
        elecNormalKwh: n[s] ?? 0,
        elecLowKwh: l[s] ?? 0,
        exportKwh: (en[s] ?? 0) + (el[s] ?? 0),
      ),
  ];
}

/// Haalt de historie op en houdt die per periode 5 minuten vast.
class CostHistory {
  CostHistory._();
  static final instance = CostHistory._();

  final _cache = <CostPeriod, (DateTime, List<CostBucket>)>{};

  /// Laatst opgehaalde perioden (of null), zonder te laden.
  List<CostBucket>? cached(CostPeriod p) => _cache[p]?.$2;

  void clear() => _cache.clear();

  Future<List<CostBucket>> load(ToonClient client, CostPeriod p, LiveReadings? live,
      {bool force = false}) async {
    final now = live?.time ?? DateTime.now();
    final hit = _cache[p];
    if (!force && hit != null && now.difference(hit.$1) < const Duration(minutes: 5)) {
      return hit.$2;
    }

    // Eén periode extra terug, zodat de eerste periode een beginstand heeft.
    final from = previousBucket(p, bucketStarts(p, now).first);
    Future<List<(DateTime, double)>> read(String logger, {bool optional = false}) async {
      try {
        final pts = await client.getRrd(logger, p.rra, from: from, to: now);
        return [
          for (final pt in pts)
            if (!pt.time.isAfter(now)) (pt.time, pt.value / 1000.0), // Wh → kWh, dm³ → m³
        ];
      } catch (_) {
        if (optional) return const [];
        rethrow;
      }
    }

    final gasF = read('gas_quantity');
    final ntF = read('elec_quantity_nt');
    final ltF = read('elec_quantity_lt');
    // Teruglevering: lognamen niet bevestigd; ontbreken mag.
    final entF = read('elec_quantity_nt_produ', optional: true);
    final eltF = read('elec_quantity_lt_produ', optional: true);

    final t = live?.time ?? now;
    final buckets = buildBuckets(
      p,
      now,
      gas: withLive(await gasF, t, live?.gasM3, maxJump: 50),
      elecNormal: withLive(await ntF, t, live?.elecNormalKwh, maxJump: 150),
      elecLow: withLive(await ltF, t, live?.elecLowKwh, maxJump: 150),
      exportNormal: withLive(await entF, t, live?.exportNormalKwh, maxJump: 150),
      exportLow: withLive(await eltF, t, live?.exportLowKwh, maxJump: 150),
    );
    _cache[p] = (now, buckets);
    return buckets;
  }
}
