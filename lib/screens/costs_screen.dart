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
  // Onthouden tussen tabbladwissels.
  static CostPeriod _period = CostPeriod.day;
  static CostFilter _filter = CostFilter.all;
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
              const SizedBox(height: 8),
              SegmentedButton<CostFilter>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(value: CostFilter.all, label: Text('Alles'), icon: Icon(Icons.euro, size: 18)),
                  ButtonSegment(value: CostFilter.elec, label: Text('Stroom'), icon: Icon(Icons.bolt, size: 18)),
                  ButtonSegment(
                      value: CostFilter.gas,
                      label: Text('Gas'),
                      icon: Icon(Icons.local_fire_department_outlined, size: 18)),
                ],
                selected: {_filter},
                onSelectionChanged: (s) => setState(() => _filter = s.first),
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
    final f = _filter;
    final ec = EnergyColors.of(context);
    final cs = Theme.of(context).colorScheme;
    double sum(double Function(CostBucket) fn) => withData.fold(0.0, (a, b) => a + fn(b));

    return [
      _TotalCard(
        title: f == CostFilter.all ? _period.currentLabel : '${_period.currentLabel} · ${f.label.toLowerCase()}',
        amount: current.hasData ? current.totalFor(f, t) : null,
        usage: current.hasData && f != CostFilter.all ? usageText(f, current) : null,
        // Bij "Alles" de verdeling stroom/gas; bij een filter is het bedrag al één soort.
        parts: current.hasData && f == CostFilter.all
            ? [
                ('Stroom', current.totalFor(CostFilter.elec, t), ec.power),
                ('Gas', current.gasCost(t), ec.gas),
              ]
            : const [],
        footer: '${_period.rangeLabel}: ${euro(sum((b) => b.totalFor(f, t)))}'
            '${f != CostFilter.all ? ' · ${f == CostFilter.elec ? fmt(sum((b) => b.elecKwh), digits: 1, unit: ' kWh') : fmt(sum((b) => b.gasM3), digits: 2, unit: ' m³')}' : ''}'
            '${withData.length < buckets.length ? ' (${withData.length} met gegevens)' : ''}',
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 20, 16, 12),
          child: Column(children: [
            SizedBox(
                height: 220,
                child: _CostChart(period: _period, filter: f, buckets: buckets, tariffs: t)),
            if (f == CostFilter.all) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 16, children: [
                _Legend('Stroom', ec.power),
                _Legend('Gas', ec.gas),
              ]),
            ],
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
              subtitle: Text(usageText(f, b)),
              trailing: Text(euro(b.totalFor(f, t)),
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
        'Alleen de kosten van je verbruik (meterstanden van de Toon × je tarieven), '
        'zonder vaste kosten. Indicatie; de jaarnota van je leverancier kan afwijken.'
        '${t.feedInPerKwh == null ? ' Teruglevering is niet meegerekend.' : ''}',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
    ];
  }
}

/// Verbruik van een periode als tekst, passend bij het filter.
String usageText(CostFilter f, CostBucket b) {
  final terug = b.exportKwh > 0 ? ' · ${fmt(b.exportKwh, digits: 1, unit: ' kWh')} terug' : '';
  return switch (f) {
    CostFilter.all => '${fmt(b.elecKwh, digits: 1, unit: ' kWh')} · ${fmt(b.gasM3, digits: 2, unit: ' m³')}$terug',
    CostFilter.elec => '${fmt(b.elecKwh, digits: 1, unit: ' kWh')} '
        '(normaal ${fmt(b.elecNormalKwh, digits: 1)} · dal ${fmt(b.elecLowKwh, digits: 1)})$terug',
    CostFilter.gas => fmt(b.gasM3, digits: 2, unit: ' m³'),
  };
}

class _TotalCard extends StatelessWidget {
  const _TotalCard({
    required this.title,
    required this.amount,
    required this.parts,
    required this.footer,
    this.usage,
  });
  final String title;
  final double? amount;
  final String? usage;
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
            if (usage != null) Text(usage!, style: t.titleSmall?.copyWith(color: cs.onSurfaceVariant)),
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
  const _CostChart({
    required this.period,
    required this.filter,
    required this.buckets,
    required this.tariffs,
  });
  final CostPeriod period;
  final CostFilter filter;
  final List<CostBucket> buckets;
  final Tariffs tariffs;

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

    // Per staaf: gas en stroom binnen het filter (stroom na teruglevering, niet negatief).
    double elec(CostBucket b) =>
        filter == CostFilter.gas ? 0 : math.max(0, b.totalFor(CostFilter.elec, tariffs));
    double gas(CostBucket b) => filter == CostFilter.elec ? 0 : b.gasCost(tariffs);
    final maxTotal =
        buckets.fold<double>(0, (m, b) => b.hasData ? math.max(m, elec(b) + gas(b)) : m);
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
              final lines = [
                if (filter != CostFilter.gas)
                  'Stroom ${euro(b.elecCost(tariffs))} (${fmt(b.elecKwh, digits: 1)} kWh)',
                if (filter != CostFilter.gas && b.feedIn(tariffs) > 0) 'Terug −${euro(b.feedIn(tariffs))}',
                if (filter != CostFilter.elec) 'Gas ${euro(b.gasCost(tariffs))} (${fmt(b.gasM3, digits: 2)} m³)',
              ];
              return BarTooltipItem(
                '${bucketTitle(period, b.start)}\n${euro(b.totalFor(filter, tariffs))}\n',
                TextStyle(color: cs.onInverseSurface, fontWeight: FontWeight.w700),
                children: [
                  TextSpan(
                    text: lines.join('\n'),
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
              final g = b.hasData ? gas(b) : 0.0;
              return BarChartGroupData(x: i, barRods: [
                BarChartRodData(
                  toY: e + g,
                  width: period == CostPeriod.year ? 28 : (period == CostPeriod.hour ? 7 : 9),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                  rodStackItems: [
                    BarChartRodStackItem(0, g, ec.gas),
                    BarChartRodStackItem(g, g + e, ec.power),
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
