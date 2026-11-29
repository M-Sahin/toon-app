import 'package:flutter/material.dart';

import '../tariffs.dart';
import '../widgets/common.dart';

/// Tarieven invoeren, zoals op het contractoverzicht van je leverancier.
class TariffsScreen extends StatefulWidget {
  const TariffsScreen({super.key});

  @override
  State<TariffsScreen> createState() => _TariffsScreenState();
}

class _TariffsScreenState extends State<TariffsScreen> {
  final _form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _c;

  @override
  void initState() {
    super.initState();
    _c = _controllersFor(TariffStore.instance.value);
  }

  static String _txt(double? v, int digits) =>
      v == null ? '' : v.toStringAsFixed(digits).replaceAll('.', ',');

  Map<String, TextEditingController> _controllersFor(Tariffs t) => {
        'elecNormal': TextEditingController(text: _txt(t.elecNormal, 5)),
        'elecLow': TextEditingController(text: _txt(t.elecLow, 5)),
        'gas': TextEditingController(text: _txt(t.gas, 5)),
        'elecSupplyYear': TextEditingController(text: _txt(t.elecSupplyYear, 2)),
        'elecGridYear': TextEditingController(text: _txt(t.elecGridYear, 2)),
        'gasSupplyYear': TextEditingController(text: _txt(t.gasSupplyYear, 2)),
        'gasGridYear': TextEditingController(text: _txt(t.gasGridYear, 2)),
        'taxReductionYear': TextEditingController(text: _txt(t.taxReductionYear, 2)),
        'feedInPerKwh': TextEditingController(text: _txt(t.feedInPerKwh, 5)),
      };

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  static double? _parse(String s) => double.tryParse(s.trim().replaceAll('€', '').replaceAll(' ', '').replaceAll(',', '.'));

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    double v(String k) => _parse(_c[k]!.text) ?? 0;
    final feedIn = _c['feedInPerKwh']!.text.trim();
    await TariffStore.instance.save(Tariffs(
      elecNormal: v('elecNormal'),
      elecLow: v('elecLow'),
      gas: v('gas'),
      elecSupplyYear: v('elecSupplyYear'),
      elecGridYear: v('elecGridYear'),
      gasSupplyYear: v('gasSupplyYear'),
      gasGridYear: v('gasGridYear'),
      taxReductionYear: v('taxReductionYear'),
      feedInPerKwh: feedIn.isEmpty ? null : _parse(feedIn),
    ));
    if (mounted) {
      showSnack(context, 'Tarieven opgeslagen');
      Navigator.of(context).pop();
    }
  }

  void _reset() {
    final d = _controllersFor(const Tariffs());
    setState(() {
      for (final k in _c.keys) {
        _c[k]!.text = d[k]!.text;
      }
    });
    for (final c in d.values) {
      c.dispose();
    }
  }

  Widget _field(String key, String label, String suffix, {bool optional = false, String? helper}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: _c[key],
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: label,
          prefixText: '€ ',
          suffixText: suffix,
          helperText: helper,
          helperMaxLines: 3,
        ),
        validator: (s) {
          if ((s ?? '').trim().isEmpty) return optional ? null : 'Vul een bedrag in';
          return _parse(s!) == null ? 'Geen geldig getal' : null;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tarieven'),
        actions: [
          TextButton(onPressed: _reset, child: const Text('Standaard')),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Text(
              'Bedragen inclusief belastingen en btw, zoals op je contractoverzicht. '
              'Standaard staan de tarieven van je Eneco-contract (3 jaar vast) ingevuld.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SectionTitle('Stroom'),
            _field('elecNormal', 'Normaaltarief', 'per kWh'),
            _field('elecLow', 'Daltarief', 'per kWh'),
            _field('elecSupplyYear', 'Vaste leveringskosten', 'per jaar'),
            _field('elecGridYear', 'Systeembeheerkosten', 'per jaar'),
            const SectionTitle('Gas'),
            _field('gas', 'Gastarief', 'per m³'),
            _field('gasSupplyYear', 'Vaste leveringskosten', 'per jaar'),
            _field('gasGridYear', 'Systeembeheerkosten', 'per jaar'),
            const SectionTitle('Overig'),
            _field('taxReductionYear', 'Vermindering energiebelasting', 'per jaar',
                helper: 'Staat meestal als aparte regel op je contract of jaarnota. '
                    'Vul het bedrag positief in; het wordt van de vaste kosten afgetrokken.'),
            _field('feedInPerKwh', 'Vergoeding teruglevering', 'per kWh',
                optional: true,
                helper: 'Leeg laten om teruglevering niet mee te rekenen. Met salderen '
                    '(t/m 2026) ongeveer gelijk aan je stroomtarief; vanaf 2027 de '
                    'terugleververgoeding van je leverancier.'),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.check),
              label: const Text('Opslaan'),
            ),
          ],
        ),
      ),
    );
  }
}
