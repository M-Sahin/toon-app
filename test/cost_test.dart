import 'package:flutter_test/flutter_test.dart';
import 'package:toon_app/cost_history.dart';
import 'package:toon_app/screens/costs_screen.dart' show isoWeek;
import 'package:toon_app/tariffs.dart';
import 'package:toon_app/today_usage.dart';

void main() {
  const t = Tariffs(); // Eneco-contract van de gebruiker

  group('tarieven', () {
    test('vaste kosten per dag', () {
      expect(t.fixedPerYear, closeTo(131.88 + 500.17 + 95.88 + 230.81, 1e-9));
      expect(t.fixedPerDay, closeTo(958.74 / 365, 1e-9));
      expect(const Tariffs(taxReductionYear: 600).fixedPerYear, closeTo(358.74, 1e-9));
    });

    test('opslaan en teruglezen', () {
      const x = Tariffs(elecNormal: 0.3, feedInPerKwh: 0.05);
      final back = Tariffs.fromJson(x.toJson());
      expect(back.elecNormal, 0.3);
      expect(back.feedInPerKwh, 0.05);
      expect(Tariffs.fromJson(const Tariffs().toJson()).feedInPerKwh, isNull);
    });
  });

  group('perioden', () {
    final now = DateTime(2026, 11, 29, 19, 53); // zondag

    test('week begint op maandag', () {
      expect(bucketStart(CostPeriod.week, now), DateTime(2026, 11, 23));
    });

    test('laatste N perioden, oudste eerst, eindigend bij de lopende', () {
      final days = bucketStarts(CostPeriod.day, now);
      expect(days.length, 30);
      expect(days.last, DateTime(2026, 11, 29));
      expect(days.first, DateTime(2026, 10, 31));
      final months = bucketStarts(CostPeriod.month, now);
      expect(months.first, DateTime(2025, 12));
      expect(months.last, DateTime(2026, 11));
    });

    test('ISO-weeknummer', () {
      expect(isoWeek(DateTime(2026, 11, 29)), 48);
      expect(isoWeek(DateTime(2027, 1, 1)), 53); // vrijdag in week 53 van 2026
    });
  });

  group('usageByBucket', () {
    test('verschil tussen opeenvolgende uurstanden', () {
      final r = [
        (DateTime(2026, 11, 29, 14), 7743.150),
        (DateTime(2026, 11, 29, 15), 7743.171),
        (DateTime(2026, 11, 29, 16), 7743.171),
      ];
      final u = usageByBucket(CostPeriod.hour, r);
      expect(u[DateTime(2026, 11, 29, 14)], closeTo(0.021, 1e-9));
      expect(u[DateTime(2026, 11, 29, 15)], 0);
    });

    test('ontbrekende punten: verbruik naar rato verdeeld', () {
      final r = [(DateTime(2026, 11, 29, 10), 0.0), (DateTime(2026, 11, 29, 14), 4.0)];
      final u = usageByBucket(CostPeriod.hour, r);
      for (final h in [10, 11, 12, 13]) {
        expect(u[DateTime(2026, 11, 29, h)], closeTo(1, 1e-9));
      }
    });

    test('over middernacht verdeeld per dag', () {
      final r = [(DateTime(2026, 11, 28, 18), 0.0), (DateTime(2026, 11, 29, 6), 12.0)];
      final u = usageByBucket(CostPeriod.day, r);
      expect(u[DateTime(2026, 11, 28)], closeTo(6, 1e-9));
      expect(u[DateTime(2026, 11, 29)], closeTo(6, 1e-9));
    });

    test('dalende stand (meter vervangen) telt niet', () {
      final r = [(DateTime(2026, 11, 29, 10), 100.0), (DateTime(2026, 11, 29, 11), 2.0)];
      expect(usageByBucket(CostPeriod.hour, r), isEmpty);
    });
  });

  group('kosten', () {
    final now = DateTime(2026, 11, 29, 12);

    test('dagkosten: stroom per tarief, gas en vaste kosten', () {
      final b = CostBucket(
        start: DateTime(2026, 11, 28),
        end: DateTime(2026, 11, 29),
        hasData: true,
        elecNormalKwh: 4,
        elecLowKwh: 6,
        gasM3: 3,
      );
      expect(b.elecCost(t), closeTo(4 * 0.29531 + 6 * 0.29217, 1e-9));
      expect(b.gasCost(t), closeTo(3 * 1.72103, 1e-9));
      expect(b.fixedCost(t, now), closeTo(958.74 / 365, 1e-9));
      expect(b.total(t, now), closeTo(4 * 0.29531 + 6 * 0.29217 + 3 * 1.72103 + 958.74 / 365, 1e-9));
    });

    test('lopende dag: vaste kosten tot nu', () {
      final b = CostBucket(start: DateTime(2026, 11, 29), end: DateTime(2026, 11, 30), hasData: true);
      expect(b.fixedCost(t, now), closeTo(958.74 / 365 / 2, 1e-9));
    });

    test('teruglevering alleen met vergoeding', () {
      final b = CostBucket(
          start: DateTime(2026, 11, 28), end: DateTime(2026, 11, 29), hasData: true, exportKwh: 10);
      expect(b.feedIn(t), 0);
      expect(b.feedIn(const Tariffs(feedInPerKwh: 0.1)), closeTo(1, 1e-9));
    });
  });

  group('buildBuckets en live stand', () {
    final now = DateTime(2026, 11, 29, 19, 16);

    test('nieuwe Toon: alleen perioden met gegevens hebben data', () {
      final gas = [
        (DateTime(2026, 11, 29, 14), 7743.150),
        (DateTime(2026, 11, 29, 19), 7743.415),
      ];
      final b = buildBuckets(CostPeriod.day, now,
          gas: withLive(gas, now, 7743.430, maxJump: 50), elecNormal: const [], elecLow: const []);
      expect(b.length, 30);
      expect(b.where((x) => x.hasData).length, 1);
      expect(b.last.gasM3, closeTo(0.280, 1e-9));
    });

    test('live stand alleen als die aannemelijk aansluit', () {
      final h = [(DateTime(2026, 11, 29, 19), 100.0)];
      expect(withLive(h, now, 100.5, maxJump: 50).length, 2);
      expect(withLive(h, now, 99.0, maxJump: 50).length, 1); // lager
      expect(withLive(h, now, 100500.0, maxJump: 50).length, 1); // andere eenheid
      expect(withLive(h, now, null, maxJump: 50).length, 1);
    });
  });

  test('kosten vandaag', () {
    final now = DateTime(2026, 11, 29, 20);
    final u = TodayUsage(
      gas: TodayValue(0.3, DateTime(2026, 11, 29, 14), fromMidnight: false),
      elec: TodayValue(2.0, DateTime(2026, 11, 29, 14), fromMidnight: false),
      elecNormalKwh: 0.5,
      elecLowKwh: 1.5,
    );
    const expected = 0.5 * 0.29531 + 1.5 * 0.29217 + 0.3 * 1.72103 + 958.74 / 365 * 6 / 24;
    expect(todayCost(u, t, now), closeTo(expected, 1e-9));
  });
}
