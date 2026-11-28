import 'package:flutter_test/flutter_test.dart';
import 'package:toon_app/power_history.dart';
import 'package:toon_app/today_usage.dart';
import 'package:toon_app/toon_client.dart';

MeterDevice dev(String key, String type, Map<String, dynamic> raw) =>
    MeterDevice(key: key, type: type, name: type, raw: {'type': type, ...raw});

/// Zoals een P1-meter op een Toon met nieuwere firmware.
EnergySnapshot snapshot({
  DateTime? time,
  double importNormalW = 0,
  double importLowW = 0,
  double exportNormalW = 0,
  double exportLowW = 0,
  double? solarW,
  double gasDm3 = 4821356,
  double importNormalWh = 8211043,
  double importLowWh = 7723178,
}) {
  return EnergySnapshot([
    dev('dev_2.1', 'HAE_METER_v4_1', {'CurrentGasFlow': '184.00', 'CurrentGasQuantity': '$gasDm3'}),
    dev('dev_2.2', 'HAE_METER_v4_2', {'CurrentElectricityFlow': 'NaN', 'CurrentElectricityQuantity': 'NaN'}),
    if (solarW != null)
      dev('dev_2.3', 'HAE_METER_v4_3', {'CurrentElectricityFlow': '$solarW', 'CurrentElectricityQuantity': '100000'}),
    dev('dev_2.4', 'HAE_METER_v4_4', {'CurrentElectricityFlow': '$importNormalW', 'CurrentElectricityQuantity': '$importNormalWh'}),
    dev('dev_2.5', 'HAE_METER_v4_5', {'CurrentElectricityFlow': '$exportNormalW', 'CurrentElectricityQuantity': '1302455'}),
    dev('dev_2.6', 'HAE_METER_v4_6', {'CurrentElectricityFlow': '$importLowW', 'CurrentElectricityQuantity': '$importLowWh'}),
    dev('dev_2.7', 'HAE_METER_v4_7', {'CurrentElectricityFlow': '$exportLowW', 'CurrentElectricityQuantity': '2871190'}),
  ], time ?? DateTime(2026, 11, 28, 17, 1));
}

void main() {
  group('meterkanalen', () {
    test('weekend/daltarief: verbruik op kanaal 6 is afname, geen teruglevering', () {
      // Echte situatie: waterkoker aan → kanaal 6 stijgt.
      final s = snapshot(importLowW: 2753);
      expect(s.importW, 2753);
      expect(s.exportW, 0);
      expect(s.houseW, 2753);
    });

    test('normaal tarief: afname op kanaal 4, teruglevering op kanaal 5', () {
      final s = snapshot(importNormalW: 0, exportNormalW: 1200);
      expect(s.importW, 0);
      expect(s.exportW, 1200);
    });

    test('met zonnepanelen op de Toon: verbruik in huis = afname + zon − teruglevering', () {
      final s = snapshot(exportNormalW: 900, solarW: 1500);
      expect(s.houseW, 600);
      final s2 = snapshot(importNormalW: 300, solarW: 200);
      expect(s2.houseW, 500);
    });

    test('meterstanden per tarief en totaal', () {
      final s = snapshot();
      expect(s.importKwhFor(low: false), closeTo(8211.043, 1e-9));
      expect(s.importKwhFor(low: true), closeTo(7723.178, 1e-9));
      expect(s.importKwh, closeTo(15934.221, 1e-9));
      expect(s.exportKwh, closeTo(4173.645, 1e-9));
      expect(s.gasM3, closeTo(4821.356, 1e-9));
    });

    test('oudere firmware met namen', () {
      final s = EnergySnapshot([
        dev('a', 'elec_delivered_nt', {'CurrentElectricityFlow': '400'}),
        dev('b', 'elec_delivered_lt', {'CurrentElectricityFlow': '0'}),
        dev('c', 'elec_received_nt', {'CurrentElectricityFlow': '0'}),
        dev('d', 'elec_solar', {'CurrentElectricityFlow': '0'}),
      ], DateTime(2026));
      expect(s.importW, 400);
      expect(s.exportW, 0);
      expect(s.solarW, 0);
    });

    test('zonder P1: analoge sensor (kanaal 2) als afname', () {
      final s = EnergySnapshot([
        dev('dev_2.2', 'HAE_METER_v2_2', {'CurrentElectricityFlow': '350'}),
      ], DateTime(2026));
      expect(s.importW, 350);
    });
  });

  group('dayStart', () {
    final midnight = DateTime(2026, 11, 28);
    RrdPoint at(int hour, double v) => RrdPoint(midnight.add(Duration(hours: hour)), v);

    test('punt op of vóór middernacht geldt als 00:00', () {
      final r = dayStart([at(-2, 10), at(-1, 20), at(0, 30), at(1, 40)], midnight)!;
      expect((r.value, r.time), (30, midnight));
      final r2 = dayStart([at(-2, 10), at(-1, 20), at(3, 40)], midnight)!;
      expect((r2.value, r2.time), (20, midnight));
    });

    test('nieuwe Toon: eerste uurpunt van vandaag, met dat tijdstip', () {
      // Zoals bij de gebruiker: tot 13:00 null (niet in de lijst), daarna standen.
      final r = dayStart([at(14, 7743150), at(15, 7743171), at(19, 7743415)], midnight)!;
      expect(r.value, 7743150);
      expect(r.time, midnight.add(const Duration(hours: 14)));
    });

    test('niets van vandaag geeft null', () {
      expect(dayStart([], midnight), isNull);
      expect(dayStart([at(25, 1)], midnight), isNull);
    });
  });

  group('combineToday', () {
    final now = DateTime(2026, 11, 28, 19, 16);
    final midnight = DateTime(2026, 11, 28);
    final estimate = TodayEstimate(since: DateTime(2026, 11, 28, 17, 41), gasM3: 0.01, elecKwh: 0.02);
    StartReading at(double v, [int hour = 0]) => StartReading(v, midnight.add(Duration(hours: hour)));

    test('vanaf 00:00: stroom = afname normaal + dal', () {
      final st = DayStarts(
          midnight: midnight, gas: at(4819.483), elecNormal: at(8211.043), elecLow: at(7716.734));
      final t = combineToday(st, snapshot(time: now), estimate);
      expect(t.gas.fromMidnight, isTrue);
      expect(t.gas.value, closeTo(1.873, 1e-6));
      expect(t.elec.fromMidnight, isTrue);
      expect(t.elec.value, closeTo(6.444, 1e-6));
    });

    test('nieuwe Toon: sinds het eerste uurpunt van vandaag', () {
      final st = DayStarts(
          midnight: midnight,
          gas: at(4821.091, 14),
          elecNormal: at(8211.043, 14),
          elecLow: at(7720.0, 15));
      final t = combineToday(st, snapshot(time: now), estimate);
      expect(t.gas.fromMidnight, isFalse);
      expect(t.gas.since, midnight.add(const Duration(hours: 14)));
      expect(t.gas.value, closeTo(0.265, 1e-6));
      // Stroom telt vanaf het latere beginmoment van de twee tarieven.
      expect(t.elec.since, midnight.add(const Duration(hours: 15)));
      expect(t.elec.value, closeTo(3.178, 1e-6));
    });

    test('zonder historie: eigen meting "sinds"', () {
      final t = combineToday(null, snapshot(time: now), estimate);
      expect(t.gas.fromMidnight, isFalse);
      expect(t.gas.value, 0.01);
      expect(t.gas.since, estimate.since);
    });

    test('onaannemelijk verschil (andere eenheid) valt terug', () {
      final st = DayStarts(midnight: midnight, gas: at(4.819), elecNormal: at(8.2), elecLow: at(7.7));
      final t = combineToday(st, snapshot(time: now), estimate);
      expect(t.gas.since, estimate.since);
      expect(t.elec.since, estimate.since);
    });

    test('historie van gisteren telt niet', () {
      final st = DayStarts(
          midnight: DateTime(2026, 11, 27),
          gas: StartReading(4819.0, DateTime(2026, 11, 27)),
          elecNormal: StartReading(8211.0, DateTime(2026, 11, 27)),
          elecLow: StartReading(7716.0, DateTime(2026, 11, 27)));
      final t = combineToday(st, snapshot(time: now), estimate);
      expect(t.gas.since, estimate.since);
    });
  });

  group('grafiekgeschiedenis', () {
    final t = DateTime(2026, 11, 28, 17, 0);
    (DateTime, double) at(int sec, double w) => (t.add(Duration(seconds: sec)), w);

    test('houdt alleen het laatste uur', () {
      final s = [at(-4000, 1), at(-3500, 2), at(-10, 3), at(0, 4)];
      trimSamples(s, t);
      expect(s.map((e) => e.$2), [2, 3, 4]);
    });

    test('splitst waar de app dicht was', () {
      final parts = splitAtGaps([at(0, 1), at(10, 2), at(20, 3), at(600, 4), at(610, 5)]);
      expect(parts.map((p) => p.length), [3, 2]);
      expect(splitAtGaps([]), isEmpty);
    });
  });

  group('chartSeries', () {
    final now = DateTime(2026, 11, 28, 18, 16);
    (DateTime, double) at(int min, double w, [int sec = 0]) =>
        (now.add(Duration(minutes: min, seconds: sec)), w);

    test('Toon-punten als basis, eigen metingen alleen na het laatste Toon-punt', () {
      final toon = [for (var m = -56; m <= 4; m += 5) at(m, 900)]; // laatste (+4) ligt in de toekomst
      final own = [at(-43, 1500), at(-42, 1400), at(-2, 1100, 30), at(-1, 1086), at(0, 1090)];
      final series = chartSeries(own, toon, now);
      // Toon -56 … -1 (12 punten), het lopende blok (+4) niet.
      expect(series.where((e) => e.$2 == 900).length, 12);
      // Laatste Toon-punt op -1: alleen de eigen meting daarna (0) telt.
      expect(series.where((e) => e.$2 != 900).map((e) => e.$2), [1090]);
      expect(series.last.$1, now);
    });

    test('periode bepaalt hoe ver terug', () {
      final toon = [for (var m = -300; m <= 0; m += 5) at(m, 900)];
      expect(chartSeries([], toon, now).length, 13); // -60 … 0
      expect(chartSeries([], toon, now, range: const Duration(hours: 6)).length, 61);
    });

    test('zonder Toon-punten: eigen metingen binnen de periode', () {
      final series = chartSeries([at(-70, 1), at(-30, 2), at(0, 3)], [], now);
      expect(series.map((e) => e.$2), [2, 3]);
    });
  });
}
