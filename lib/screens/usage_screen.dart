import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../energy_service.dart';
import '../tariffs.dart';
import 'costs_screen.dart' show euro;
import '../power_history.dart';
import '../today_usage.dart';
import '../toon_client.dart';
import '../widgets/common.dart';

class UsageScreen extends StatefulWidget {
  const UsageScreen({super.key});

  @override
  State<UsageScreen> createState() => _UsageScreenState();
}

class _UsageScreenState extends State<UsageScreen> {
  // Metingen lopen in EnergyService (app-breed, ook op andere tabbladen);
  // dit scherm toont alleen wat daar binnenkomt.
  static String _caption(TodayValue? v, {String prefix = ''}) {
    if (v == null) return '';
    if (v.fromMidnight) return '${prefix}vanaf 00:00';
    final since = v.since;
    // Eigen meting: geldt pas vanaf de eerste keer dat de app vandaag keek.
    return since == null ? '' : '${prefix}sinds ${hhmm(since)}';
  }

  @override
  Widget build(BuildContext context) {
    final energy = EnergyScope.of(context);
    final s = energy.snapshot;
    final error = energy.error;
    final ec = EnergyColors.of(context);

    return RefreshIndicator(
      onRefresh: energy.poll,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          ScreenHeader(
            'Verbruik',
            subtitle: s == null ? null : 'Bijgewerkt om ${hhmm(s.time, seconds: true)}',
            trailing: error == null && s != null
                ? StatusPill(label: 'Live', color: ec.ok)
                : null,
          ),
          if (error != null) ErrorCard(error, onRetry: energy.poll),
          if (s == null && error == null) const LoadingView(),
          if (s != null) ..._content(context, s, energy),
        ],
      ),
    );
  }

  List<Widget> _content(BuildContext context, EnergySnapshot s, EnergyService energy) {
    final ec = EnergyColors.of(context);
    final gasToday = energy.today?.gas;
    final elecToday = energy.today?.elec;
    final samples = chartSeries(
      energy.history.samples,
      [for (final p in energy.toonFlow) (p.time, p.value)],
      s.time,
      range: energy.chartRange,
    );
    final extra = [
      if (s.solarW != null) 'zon ${fmt(s.solarW, digits: 0, unit: ' W')}',
      if ((s.exportW ?? 0) > 0)
        '${fmt(s.exportW, digits: 0, unit: ' W')} terug',
    ].join(' · ');

    return [
      // In één oogopslag: stroom nu en gas vandaag.
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _HeroStat(
                icon: Icons.bolt,
                color: ec.power,
                label: 'Stroom nu',
                value: fmt(s.houseW, digits: 0),
                unit: 'W',
                caption: extra.isEmpty ? null : extra,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _HeroStat(
                icon: Icons.local_fire_department,
                color: ec.gas,
                label: 'Gas vandaag',
                value: fmt(gasToday?.value, digits: 2),
                unit: 'm³',
                caption: _caption(gasToday),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      TileGrid(children: [
        StatTile(
          label: 'Stroom vandaag',
          value: fmt(elecToday?.value, digits: 1, unit: ' kWh'),
          icon: Icons.today,
          color: ec.power,
          caption: _caption(elecToday, prefix: 'van net · '),
        ),
        StatTile(
          label: 'Gas laatste uur',
          value: fmt(s.gasLastHourM3, digits: 3, unit: ' m³'),
          icon: Icons.schedule,
          color: ec.gas,
        ),
      ]),
      if (energy.today != null) ...[
        const SizedBox(height: 12),
        ValueListenableBuilder<Tariffs>(
          valueListenable: TariffStore.instance,
          builder: (context, tariffs, _) => TileGrid(children: [
            StatTile(
              label: 'Kosten vandaag',
              value: euro(todayCost(energy.today!, tariffs, s.time)),
              icon: Icons.euro,
              color: Theme.of(context).colorScheme.primary,
              caption: '${_caption(energy.today!.gas)} · incl. vaste kosten',
            ),
          ]),
        ),
      ],
      const SizedBox(height: 12),
      _PowerChartCard(
        samples: samples,
        withToonData: energy.toonFlow.isNotEmpty,
        range: energy.chartRange,
        onRange: (r) => energy.chartRange = r,
      ),
      const SectionTitle('Meterstanden'),
      Card(
        child: Column(children: [
          _MeterRow(
              icon: Icons.south_west,
              color: ec.power,
              label: 'Stroom afgenomen',
              value: fmt(s.importKwh, digits: 2, unit: ' kWh')),
          const Divider(height: 1, indent: 72),
          _MeterRow(
              icon: Icons.north_east,
              color: ec.solar,
              label: 'Stroom teruggeleverd',
              value: fmt(s.exportKwh, digits: 2, unit: ' kWh')),
          const Divider(height: 1, indent: 72),
          _MeterRow(
              icon: Icons.local_fire_department_outlined,
              color: ec.gas,
              label: 'Gas',
              value: fmt(s.gasM3, digits: 3, unit: ' m³')),
        ]),
      ),
      const SizedBox(height: 12),
      _AllMeters(devices: s.devices),
    ];
  }
}

/// Groot getal bovenaan het scherm.
class _HeroStat extends StatelessWidget {
  const _HeroStat({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    required this.unit,
    this.caption,
  });
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final String unit;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: color.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: t.titleSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600)),
              ),
            ]),
            const SizedBox(height: 10),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(TextSpan(children: [
                TextSpan(
                    text: value,
                    style: t.displaySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: color,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    )),
                TextSpan(
                    text: ' $unit',
                    style: t.titleLarge
                        ?.copyWith(color: color, fontWeight: FontWeight.w500)),
              ])),
            ),
            if (caption != null && caption!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(caption!,
                  maxLines: 2,
                  style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }
}

class _MeterRow extends StatelessWidget {
  const _MeterRow(
      {required this.icon,
      required this.color,
      required this.label,
      required this.value});
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ListTile(
      leading: IconBadge(icon, color: color),
      title: Text(label),
      trailing: Text(value,
          style: t.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          )),
    );
  }
}

/// Kaart met de grafiek van het stroomverbruik, met keuze voor de periode.
class _PowerChartCard extends StatelessWidget {
  const _PowerChartCard({
    required this.samples,
    required this.withToonData,
    required this.range,
    required this.onRange,
  });
  final List<(DateTime, double)> samples;

  /// De reeks bestaat (deels) uit 5-minutenpunten van de Toon.
  final bool withToonData;
  final Duration range;
  final ValueChanged<Duration> onRange;

  static const _ranges = [Duration(hours: 1), Duration(hours: 6), Duration(hours: 24)];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    // Met Toon-punten (elke 5 min) mag er meer tussen twee punten zitten.
    final maxGap = withToonData ? const Duration(minutes: 8) : const Duration(seconds: 45);
    final hasGaps = splitAtGaps(samples, maxGap: maxGap).length > 1;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Text('Stroomverbruik',
                    style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              ),
              SegmentedButton<Duration>(
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: [
                  for (final r in _ranges)
                    ButtonSegment(value: r, label: Text('${r.inHours}u')),
                ],
                selected: {range},
                onSelectionChanged: (sel) => onRange(sel.first),
              ),
            ]),
            const SizedBox(height: 4),
            Text(
                [
                  withToonData ? 'Per 5 min van de Toon, plus live' : 'Eigen metingen, elke 10 s',
                  if (hasGaps) withToonData ? 'gearceerd: geen gegevens' : 'gearceerd: app was dicht',
                ].join(' · '),
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 16),
            SizedBox(
              height: 170,
              child: _LiveChart(
                samples: samples,
                maxGap: maxGap,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Kiest een "mooie" stapgrootte (1, 2, 2,5 of 5 × 10ⁿ) voor ongeveer [target] stappen.
double _niceStep(double range, {int target = 4}) {
  if (range <= 0) return 1;
  final raw = range / target;
  final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  for (final m in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
    if (m * mag >= raw) return m * mag;
  }
  return 10 * mag;
}

/// Tijdstappen in seconden die op klokwaarden vallen.
const _timeSteps = [10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 10800, 21600];

class _LiveChart extends StatelessWidget {
  const _LiveChart({required this.samples, required this.maxGap});
  final List<(DateTime, double)> samples;
  final Duration maxGap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ec = EnergyColors.of(context);
    final labelStyle = TextStyle(fontSize: 11, color: cs.onSurfaceVariant);

    if (samples.length < 2) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(height: 12),
          Text('Grafiek vult zich elke 10 seconden…', style: labelStyle),
        ]),
      );
    }

    // x = seconden sinds middernacht: fl_chart legt de labels op veelvouden
    // van het interval, zo vallen ze op ronde kloktijden (14:05:00, 14:05:30…).
    final first = samples.first.$1;
    final t0 = DateTime(first.year, first.month, first.day);
    // Onderbreking in de lijn waar geen metingen zijn.
    final parts = splitAtGaps(samples, maxGap: maxGap);
    final spots = <FlSpot>[
      for (final part in parts) ...[
        for (final (time, w) in part)
          FlSpot(time.difference(t0).inMilliseconds / 1000.0, w),
        FlSpot.nullSpot,
      ],
    ]..removeLast();
    final real = spots.where((s) => !s.isNull()).toList();
    final isolated = {
      for (final p in parts)
        if (p.length == 1) p.single.$1.difference(t0).inMilliseconds / 1000.0,
    };
    final span = real.last.x - real.first.x;
    final xStep = _timeSteps
        .firstWhere((s) => span / s <= 4, orElse: () => _timeSteps.last)
        .toDouble();
    final showSeconds = xStep < 60;

    // y-as op ronde getallen, inclusief 0 zodat het vlak eerlijk is.
    final ys = real.map((s) => s.y);
    final lo = math.min(0.0, ys.reduce(math.min));
    final hi = math.max(0.0, ys.reduce(math.max));
    final yStep = _niceStep(hi - lo == 0 ? 100 : hi - lo, target: 5);
    final minY = (lo / yStep).floor() * yStep;
    var maxY = (hi / yStep).ceil() * yStep;
    if (maxY == minY) maxY = minY + yStep;

    String yLabel(double v) {
      if (v.abs() >= 1000) {
        return '${fmt(v / 1000, digits: v % 1000 == 0 ? 0 : 1)}k';
      }
      return fmt(v, digits: 0);
    }

    final line = ec.power;
    return LineChart(
      duration: const Duration(milliseconds: 300),
      LineChartData(
        minX: real.first.x,
        maxX: real.last.x,
        minY: minY,
        maxY: maxY,
        clipData: const FlClipData.all(),
        // Gearceerde stukken waar geen metingen zijn (app was dicht).
        rangeAnnotations: RangeAnnotations(verticalRangeAnnotations: [
          for (var i = 1; i < parts.length; i++)
            VerticalRangeAnnotation(
              x1: parts[i - 1].last.$1.difference(t0).inMilliseconds / 1000.0,
              x2: parts[i].first.$1.difference(t0).inMilliseconds / 1000.0,
              color: cs.onSurface.withValues(alpha: 0.06),
            ),
        ]),
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: yStep,
          getDrawingHorizontalLine: (v) => FlLine(
            color:
                v == 0 ? cs.outline : cs.outlineVariant.withValues(alpha: 0.6),
            strokeWidth: v == 0 ? 1.2 : 1,
            dashArray: v == 0 ? null : [4, 4],
          ),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 26,
              interval: xStep,
              // Alleen labels op ronde tijden, niet op de randen van de data.
              minIncluded: false,
              maxIncluded: false,
              // Labels vlak bij de rand weglaten: verschuiven laat ze overlappen.
              getTitlesWidget: (v, meta) => (v - meta.min < xStep * 0.35 ||
                      meta.max - v < xStep * 0.35)
                  ? const SizedBox.shrink()
                  : SideTitleWidget(
                      meta: meta,
                      child: Text(
                        hhmm(t0.add(Duration(milliseconds: (v * 1000).round())),
                            seconds: showSeconds),
                        style: labelStyle,
                      ),
                    ),
            ),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 40,
              interval: yStep,
              getTitlesWidget: (v, meta) => SideTitleWidget(
                meta: meta,
                child: Text(yLabel(v), style: labelStyle),
              ),
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => cs.inverseSurface,
            getTooltipItems: (spots) => [
              for (final s in spots)
                LineTooltipItem(
                  '${hhmm(t0.add(Duration(milliseconds: (s.x * 1000).round())), seconds: true)}\n'
                  '${fmt(s.y, digits: 0, unit: ' W')}',
                  TextStyle(
                      color: cs.onInverseSurface, fontWeight: FontWeight.w600),
                ),
            ],
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            preventCurveOverShooting: true,
            barWidth: 2.5,
            color: line,
            // Losse punten (geen lijn mogelijk) als stip tonen.
            dotData: FlDotData(
              show: isolated.isNotEmpty,
              checkToShowDot: (spot, _) => isolated.contains(spot.x),
            ),
            // Afname (boven 0) in stroomkleur, teruglevering (onder 0) in groen.
            belowBarData: BarAreaData(
              show: true,
              cutOffY: 0,
              applyCutOffY: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  line.withValues(alpha: 0.30),
                  line.withValues(alpha: 0.02)
                ],
              ),
            ),
            aboveBarData: BarAreaData(
              show: true,
              cutOffY: 0,
              applyCutOffY: true,
              color: ec.solar.withValues(alpha: 0.22),
            ),
          ),
        ],
      ),
    );
  }
}

/// Alle ruwe meters — handig om te zien welke types jouw meteradapter levert.
class _AllMeters extends StatelessWidget {
  const _AllMeters({required this.devices});
  final List<MeterDevice> devices;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        leading: const IconBadge(Icons.developer_board),
        title: const Text('Alle meters (ruw)'),
        subtitle: Text('${devices.length} apparaten'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          for (final d in devices)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${d.key} · ${d.type}',
                      style: monoStyle.copyWith(
                          fontWeight: FontWeight.w500, fontSize: 13)),
                  for (final e in d.raw.entries
                      .where((e) => e.key.startsWith('Current')))
                    Text('${e.key}: ${e.value}',
                        style: monoStyle.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
