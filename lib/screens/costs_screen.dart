import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../cost_history.dart';
import '../energy_service.dart';
import '../tariffs.dart';
import '../widgets/common.dart';
import 'tariffs_screen.dart';

const _months = ['jan', 'feb', 'mrt', 'apr', 'mei', 'jun', 'jul', 'aug', 'sep', 'okt', 'nov', 'dec'];
const _weekdays = ['ma', 'di', 'wo', 'do', 'vr', 'za', 'zo'];

/// ISO-weeknummer.
int isoWeek(DateTime d) {
  final thursday = DateTime(d.year, d.month, d.day - d.weekday + 4);
  final firstJan = DateTime(thursday.year, 1, 1);
  return thursday.difference(firstJan).inDays ~/ 7 + 1;
}

/// Volledige naam van een periode, voor lijst en tooltip.
String bucketTitle(CostPeriod p, DateTime s) => switch (p) {
      CostPeriod.hour => '${_weekdays[s.weekday - 1]} ${hhmm(s)}–${hhmm(nextBucket(p, s))}',
      CostPeriod.day => '${_weekdays[s.weekday - 1]} ${s.day} ${_months[s.month - 1]}',
      CostPeriod.week => 'Week ${isoWeek(s)} (${s.day} ${_months[s.month - 1]})',
      CostPeriod.month => '${_months[s.month - 1]} ${s.year}',
      CostPeriod.year => '${s.year}',
    };

/// Kort label onder een staaf.
String bucketShort(CostPeriod p, DateTime s) => switch (p) {
      CostPeriod.hour => s.hour.toString().padLeft(2, '0'),
      CostPeriod.day => '${s.day}',
      CostPeriod.week => 'wk${isoWeek(s)}',
      CostPeriod.month => _months[s.month - 1],
      CostPeriod.year => '${s.year}',
    };

String euro(double? v) => v == null ? '—' : '€ ${fmt(v, digits: 2)}';

class CostsScreen extends StatefulWidget {
  const CostsScreen({super.key});

  @override
  State<CostsScreen> createState() => _CostsScreenState();
}

class _CostsScreenState extends State<CostsScreen> {
  static CostPeriod _period = CostPeriod.day; // onthouden tussen tabbladwissels
  List<CostBucket>? _buckets;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _buckets = CostHistory.instance.cached(_period);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool force = false}) async {
    if (!mounted) return;
    final period = _period;
    setState(() => _loading = true);
    try {
      final snap = EnergyScope.read(context).snapshot;
      final b = await CostHistory.instance.load(
        AppScope.read(context).client,
        period,
        snap == null ? null : LiveReadings.fromSnapshot(snap),
        force: force,
      );
      if (!mounted || period != _period) return;
      setState(() {
        _buckets = b;
        _error = null;
      });
    } catch (e) {
      if (mounted && period == _period) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setPeriod(CostPeriod p) {
    setState(() {
      _period = p;
      _buckets = CostHistory.instance.cached(p);
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Tariffs>(
      valueListenable: TariffStore.instance,
      builder: (context, tariffs, _) {
        final now = DateTime.now();
        final buckets = _buckets;
        return RefreshIndicator(
          onRefresh: () => _load(force: true),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              ScreenHeader(
                'Kosten',
                trailing: IconButton.filledTonal(
                  tooltip: 'Tarieven',
                  icon: const Icon(Icons.euro),
                  onPressed: () => Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => const TariffsScreen())),
                ),
              ),
              SegmentedButton<CostPeriod>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  for (final p in CostPeriod.values) ButtonSegment(value: p, label: Text(p.label)),
                ],
                selected: {_period},
                onSelectionChanged: (s) => _setPeriod(s.first),
              ),
              const SizedBox(height: 16),
              if (_error != null) ErrorCard(_error!, onRetry: () => _load(force: true)),
              if (buckets == null && _error == null) const LoadingView(),
              if (buckets != null) ...[
                if (_loading) const LinearProgressIndicator(),
                ..._content(context, buckets, tariffs, now),
              ],
            ],
          ),
        );
      },
    );
  }

  List<Widget> _content(BuildContext context, List<CostBucket> buckets, Tariffs t, DateTime now) {
    final withData = buckets.where((b) => b.hasData).toList();
    if (withData.isEmpty) {
      return [
        const Card(
          child: ListTile(
            leading: IconBadge(Icons.hourglass_empty),
            title: Text('Nog geen geschiedenis voor deze periode'),
            subtitle: Text('De Toon bouwt zijn historie op vanaf het moment dat hij logt. '
                'Kies een kortere periode, of kijk later nog eens.'),
          ),
        ),
      ];
    }
    final current = buckets.last;
    final ec = EnergyColors.of(context);
    final cs = Theme.of(context).colorScheme;
    double sum(double Function(CostBucket) f) => withData.fold(0.0, (a, b) => a + f(b));

    return [
      _TotalCard(
        title: _period.currentLabel,
        amount: current.hasData ? current.total(t, now) : null,
        parts: current.hasData
            ? [
                ('Stroom', current.elecCost(t) - current.feedIn(t), ec.power),
                ('Gas', current.gasCost(t), ec.gas),
                ('Vast', current.fixedCost(t, now), cs.outline),
              ]
            : const [],
        footer: '${_period.rangeLabel}: ${euro(sum((b) => b.total(t, now)))}'
            '${withData.length < buckets.length ? ' (${withData.length} met gegevens)' : ''}',
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 20, 16, 12),
          child: Column(children: [
            SizedBox(height: 220, child: _CostChart(period: _period, buckets: buckets, tariffs: t, now: now)),
            const SizedBox(height: 8),
            Wrap(spacing: 16, children: [
              _Legend('Stroom', ec.power),
              _Legend('Gas', ec.gas),
              _Legend('Vaste kosten', cs.outline),
            ]),
          ]),
        ),
      ),
      const SectionTitle('Per periode'),
      Card(
        child: Column(children: [
          for (final b in withData.reversed) ...[
            if (b != withData.last) const Divider(height: 1, indent: 16),
            ListTile(
              title: Text(bucketTitle(_period, b.start)),
              subtitle: Text(
                '${fmt(b.elecKwh, digits: 1, unit: ' kWh')} · ${fmt(b.gasM3, digits: 2, unit: ' m³')}'
                '${b.exportKwh > 0 ? ' · ${fmt(b.exportKwh, digits: 1, unit: ' kWh')} terug' : ''}',
              ),
              trailing: Text(euro(b.total(t, now)),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      )),
            ),
          ],
        ]),
      ),
      const SizedBox(height: 12),
      Text(
        'Indicatie op basis van de meterstanden van de Toon en je tarieven; '
        'de jaarnota van je leverancier kan afwijken.'
        '${t.feedInPerKwh == null ? ' Teruglevering is niet meegerekend.' : ''}',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
    ];
  }
}

class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.title, required this.amount, required this.parts, required this.footer});
  final String title;
  final double? amount;
  final List<(String, double, Color)> parts;
  final String footer;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: cs.primaryContainer.withValues(alpha: 0.6),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: t.titleSmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(euro(amount),
                style: t.displaySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                )),
            if (parts.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 14, runSpacing: 6, children: [
                for (final (label, v, c) in parts)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(width: 10, height: 10, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
                    const SizedBox(width: 6),
                    Text('$label ${euro(v)}', style: t.labelLarge),
                  ]),
              ]),
            ],
            const SizedBox(height: 12),
            Text(footer, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 12, height: 12, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.labelMedium),
      ]);
}

class _CostChart extends StatelessWidget {
  const _CostChart({required this.period, required this.buckets, required this.tariffs, required this.now});
  final CostPeriod period;
  final List<CostBucket> buckets;
  final Tariffs tariffs;
  final DateTime now;

  /// Elke hoeveelste staaf een label krijgt, zodat ze niet overlappen.
  int get _labelEvery => switch (period) {
        CostPeriod.hour => 3,
        CostPeriod.day => 5,
        CostPeriod.week => 2,
        CostPeriod.month => 2,
        CostPeriod.year => 1,
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ec = EnergyColors.of(context);
    final labelStyle = TextStyle(fontSize: 11, color: cs.onSurfaceVariant);

    double elec(CostBucket b) => math.max(0, b.elecCost(tariffs) - b.feedIn(tariffs));
    final maxTotal = buckets.fold<double>(
        0, (m, b) => b.hasData ? math.max(m, elec(b) + b.gasCost(tariffs) + b.fixedCost(tariffs, now)) : m);
    final step = _niceEuroStep(maxTotal);
    final maxY = math.max(step, (maxTotal / step).ceil() * step);

    return BarChart(
      BarChartData(
        maxY: maxY,
        alignment: BarChartAlignment.spaceBetween,
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: step,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: cs.outlineVariant.withValues(alpha: 0.6), strokeWidth: 1, dashArray: [4, 4]),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 44,
              interval: step,
              getTitlesWidget: (v, meta) => SideTitleWidget(
                meta: meta,
                child: Text('€${fmt(v, digits: _decimals(step))}', style: labelStyle),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              getTitlesWidget: (v, meta) {
                final i = v.toInt();
                if (i < 0 || i >= buckets.length) return const SizedBox.shrink();
                // Vanaf de nieuwste periode terugtellen, zodat de laatste altijd een label heeft.
                if ((buckets.length - 1 - i) % _labelEvery != 0) return const SizedBox.shrink();
                return SideTitleWidget(meta: meta, child: Text(bucketShort(period, buckets[i].start), style: labelStyle));
              },
            ),
          ),
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => cs.inverseSurface,
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipItem: (group, _, rod, __) {
              final b = buckets[group.x];
              if (!b.hasData) return null;
              return BarTooltipItem(
                '${bucketTitle(period, b.start)}\n${euro(b.total(tariffs, now))}\n',
                TextStyle(color: cs.onInverseSurface, fontWeight: FontWeight.w700),
                children: [
                  TextSpan(
                    text: 'Stroom ${euro(b.elecCost(tariffs))} (${fmt(b.elecKwh, digits: 1)} kWh)\n'
                        'Gas ${euro(b.gasCost(tariffs))} (${fmt(b.gasM3, digits: 2)} m³)\n'
                        'Vast ${euro(b.fixedCost(tariffs, now))}'
                        '${b.feedIn(tariffs) > 0 ? '\nTerug −${euro(b.feedIn(tariffs))}' : ''}',
                    style: TextStyle(color: cs.onInverseSurface, fontWeight: FontWeight.w400, fontSize: 12),
                  ),
                ],
              );
            },
          ),
        ),
        barGroups: [
          for (var i = 0; i < buckets.length; i++)
            () {
              final b = buckets[i];
              final e = b.hasData ? elec(b) : 0.0;
              final g = b.hasData ? b.gasCost(tariffs) : 0.0;
              final f = b.hasData ? b.fixedCost(tariffs, now) : 0.0;
              return BarChartGroupData(x: i, barRods: [
                BarChartRodData(
                  toY: e + g + f,
                  width: period == CostPeriod.year ? 28 : (period == CostPeriod.hour ? 7 : 9),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                  rodStackItems: [
                    BarChartRodStackItem(0, f, cs.outline),
                    BarChartRodStackItem(f, f + g, ec.gas),
                    BarChartRodStackItem(f + g, f + g + e, ec.power),
                  ],
                ),
              ]);
            }(),
        ],
      ),
    );
  }

  /// Zoveel decimalen als de stap nodig heeft (2,5 → 1; 0,25 → 2; 5 → 0).
  static int _decimals(double step) {
    for (var d = 0; d < 3; d++) {
      final f = step * math.pow(10, d);
      if ((f - f.roundToDouble()).abs() < 1e-9) return d;
    }
    return 2;
  }

  /// Stapgrootte voor de euro-as: ongeveer 4 lijnen.
  static double _niceEuroStep(double max) {
    if (max <= 0) return 1;
    final raw = max / 4;
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    for (final m in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
      if (m * mag >= raw) return m * mag;
    }
    return 10 * mag;
  }
}
