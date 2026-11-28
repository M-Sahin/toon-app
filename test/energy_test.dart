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

  group('valueAtMidnight', () {
    final midnight = DateTime(2026, 11, 28);
    RrdPoint at(int hour, double v) => RrdPoint(midnight.add(Duration(hours: hour)), v);

    test('neemt het punt op middernacht', () {
      expect(valueAtMidnight([at(-2, 10), at(-1, 20), at(0, 30), at(1, 40)], midnight), 30);
    });
    test('anders het laatste punt ervóór', () {
      expect(valueAtMidnight([at(-2, 10), at(-1, 20), at(1, 40)], midnight), 20);
    });
    test('anders het eerste punt binnen 90 minuten erna', () {
      expect(valueAtMidnight([at(1, 40), at(2, 50)], midnight), 40);
      expect(valueAtMidnight([at(2, 50)], midnight), isNull);
    });
  });

  group('combineToday', () {
    final now = DateTime(2026, 11, 28, 17, 1);
    final midnight = DateTime(2026, 11, 28);
    final estimate = TodayEstimate(since: DateTime(2026, 11, 28, 17, 0), gasM3: 0.01, elecKwh: 0.02);

    test('met historie: vanaf 00:00, stroom = afname normaal + dal', () {
      final m = MidnightReadings(
          midnight: midnight, gasM3: 4819.483, elecNormalKwh: 8211.043, elecLowKwh: 7716.734);
      final t = combineToday(m, snapshot(time: now), estimate);
      expect(t.gas.fromMidnight, isTrue);
      expect(t.gas.value, closeTo(1.873, 1e-6));
      expect(t.elec.fromMidnight, isTrue);
      expect(t.elec.value, closeTo(6.444, 1e-6));
    });

    test('zonder historie: eigen meting "sinds"', () {
      final t = combineToday(null, snapshot(time: now), estimate);
      expect(t.gas.fromMidnight, isFalse);
      expect(t.gas.value, 0.01);
      expect(t.gas.since, estimate.since);
    });

    test('onaannemelijk verschil (andere eenheid) valt terug', () {
      final m = MidnightReadings(midnight: midnight, gasM3: 4.819, elecNormalKwh: 8.2, elecLowKwh: 7.7);
      final t = combineToday(m, snapshot(time: now), estimate);
      expect(t.gas.fromMidnight, isFalse);
      expect(t.elec.fromMidnight, isFalse);
    });

    test('historie van gisteren telt niet', () {
      final m = MidnightReadings(
          midnight: DateTime(2026, 11, 27), gasM3: 4819.0, elecNormalKwh: 8211.0, elecLowKwh: 7716.0);
      final t = combineToday(m, snapshot(time: now), estimate);
      expect(t.gas.fromMidnight, isFalse);
    });
  });

  group('estimateToday', () {
    final morning = DateTime(2026, 11, 28, 8, 12);

    test('eerste meting van de dag wordt de basis', () {
      final (base, est) = estimateToday(null, now: morning, gasM3: 4821.0, elecKwh: 15934.0);
      expect(base.day, '2026-11-28');
      expect(est.since, morning);
      expect(est.gasM3, 0);
      expect(est.elecKwh, 0);
    });

    test('later op de dag: verschil met de basis', () {
      final (base, _) = estimateToday(null, now: morning, gasM3: 4821.0, elecKwh: 15934.0);
      final (base2, est) = estimateToday(base,
          now: DateTime(2026, 11, 28, 18, 0), gasM3: 4822.25, elecKwh: 15938.5);
      expect(identical(base, base2), isTrue);
      expect(est.since, morning);
      expect(est.gasM3, closeTo(1.25, 1e-9));
      expect(est.elecKwh, closeTo(4.5, 1e-9));
    });

    test('nieuwe dag begint opnieuw', () {
      final (base, _) = estimateToday(null, now: morning, gasM3: 4821.0);
      final next = DateTime(2026, 11, 29, 7, 30);
      final (base2, est) = estimateToday(base, now: next, gasM3: 4824.0);
      expect(base2.day, '2026-11-29');
      expect(est.since, next);
      expect(est.gasM3, 0);
    });

    test('lagere meterstand (meter vervangen) begint opnieuw', () {
      final (base, _) = estimateToday(null, now: morning, gasM3: 4821.0);
      final later = DateTime(2026, 11, 28, 12, 0);
      final (_, est) = estimateToday(base, now: later, gasM3: 3.5);
      expect(est.since, later);
      expect(est.gasM3, 0);
    });

    test('meter die later verschijnt telt vanaf dan mee', () {
      final (base, _) = estimateToday(null, now: morning, gasM3: 4821.0);
      final (base2, est) = estimateToday(base,
          now: DateTime(2026, 11, 28, 9, 0), gasM3: 4821.5, elecKwh: 100.0);
      expect(base2.elecKwh, 100.0);
      expect(est.elecKwh, 0);
      expect(est.gasM3, closeTo(0.5, 1e-9));
    });

    test('basis overleeft opslaan en teruglezen', () {
      final (base, _) = estimateToday(null, now: morning, gasM3: 1.5, elecKwh: 2.5);
      final back = DayBaseline.fromJson(base.toJson())!;
      expect(back.day, base.day);
      expect(back.since, base.since);
      expect(back.gasM3, 1.5);
      expect(back.elecKwh, 2.5);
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

  group('mergeWithToon', () {
    final now = DateTime(2026, 11, 28, 18, 24);
    (DateTime, double) at(int min, double w) => (now.add(Duration(minutes: min)), w);

    test('vult het gat toen de app dicht was, niet waar de app zelf mat', () {
      final own = [at(-43, 1500), at(-42, 1400), at(-1, 1100), at(0, 1086)];
      final toon = [for (var m = -55; m <= 0; m += 5) at(m, 900)];
      final merged = mergeWithToon(own, toon, now);
      final toonTimes = merged.where((e) => e.$2 == 900).map((e) => now.difference(e.$1).inMinutes);
      // -55 en -50: vóór de eerste eigen meting. -45 en -40 liggen binnen 2 min
      // van de eigen metingen op -43/-42, 0 binnen 2 min van -1/0.
      // -35 … -5 vullen het gat.
      expect(toonTimes, [55, 50, 35, 30, 25, 20, 15, 10, 5]);
      expect(merged.where((e) => e.$2 != 900).length, 4);
    });

    test('zonder Toon-punten: alleen eigen metingen binnen het uur', () {
      final merged = mergeWithToon([at(-70, 1), at(-30, 2), at(0, 3)], [], now);
      expect(merged.map((e) => e.$2), [2, 3]);
    });
  });
}
