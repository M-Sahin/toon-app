import 'package:flutter_test/flutter_test.dart';
import 'package:toon_app/day_baseline.dart';
import 'package:toon_app/toon_client.dart';

void main() {
  group('DayUsage.fromJson', () {
    test('rekent Wh om naar kWh (normaal + dal) en dm³ naar m³', () {
      final d = DayUsage.fromJson({
        'result': 'ok',
        'powerUsage': {'value': '412', 'dayUsage': '5234', 'dayLowUsage': '1210'},
        'gasUsage': {'value': '0', 'dayUsage': '1873'},
      })!;
      expect(d.elecKwh, closeTo(6.444, 1e-9));
      expect(d.gasM3, closeTo(1.873, 1e-9));
    });

    test('alleen gas aanwezig', () {
      final d = DayUsage.fromJson({'gasUsage': {'dayUsage': 950}})!;
      expect(d.gasM3, closeTo(0.95, 1e-9));
      expect(d.elecKwh, isNull);
    });

    test('geen bruikbare velden geeft null', () {
      expect(DayUsage.fromJson({'result': 'error'}), isNull);
      expect(DayUsage.fromJson({'gasUsage': {'dayUsage': 'NaN'}}), isNull);
      expect(DayUsage.fromJson([1, 2, 3]), isNull);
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
}
