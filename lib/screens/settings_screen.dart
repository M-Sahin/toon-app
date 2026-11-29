import 'package:flutter/material.dart';

import '../app_state.dart';
import '../toon_client.dart';
import '../widgets/common.dart';
import 'explorer_screen.dart';
import 'tariffs_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  String? _testResult;
  bool _testOk = false;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    final s = AppScope.read(context);
    _host = TextEditingController(text: s.host);
    _port = TextEditingController(text: s.port.toString());
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  int get _portValue => int.tryParse(_port.text.trim()) ?? 80;

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final client = ToonClient(host: _host.text.trim(), port: _portValue);
    try {
      final info = await client.getThermostatInfo();
      _testOk = true;
      _testResult = 'Verbonden — binnen is het ${fmt(info.currentTemp, unit: ' °C')}';
    } catch (e) {
      _testOk = false;
      _testResult = '$e';
    } finally {
      client.close();
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _save() async {
    await AppScope.read(context).save(host: _host.text, port: _portValue);
    if (mounted) showSnack(context, 'Opgeslagen');
  }

  @override
  Widget build(BuildContext context) {
    final configured = AppScope.of(context).isConfigured;
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final ec = EnergyColors.of(context);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        const ScreenHeader('Instellingen'),
        if (!configured) ...[
          Card(
            color: cs.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.waving_hand_outlined, color: cs.onPrimaryContainer),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Welkom',
                            style: t.titleMedium?.copyWith(
                                color: cs.onPrimaryContainer, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Text(
                          'Vul het IP-adres van je Toon in. Tip: geef de Toon een vast IP in je router.',
                          style: t.bodyMedium?.copyWith(color: cs.onPrimaryContainer),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SectionTitle('Verbinding'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              TextField(
                controller: _host,
                decoration: const InputDecoration(
                  labelText: 'IP-adres',
                  hintText: '192.168.1.50',
                  prefixIcon: Icon(Icons.router_outlined),
                ),
                keyboardType: TextInputType.url,
                autocorrect: false,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _port,
                decoration: const InputDecoration(
                  labelText: 'Poort',
                  helperText: 'Meestal 80; bij sommige installaties 10080 of 7080',
                  prefixIcon: Icon(Icons.numbers),
                ),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _testing ? null : _test,
                    icon: _testing
                        ? const SizedBox(
                            width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.network_check),
                    label: const Text('Test'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _save,
                    icon: const Icon(Icons.check),
                    label: const Text('Opslaan'),
                  ),
                ),
              ]),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                child: _testResult == null
                    ? const SizedBox(width: double.infinity)
                    : Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(top: 16),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: (_testOk ? ec.ok : cs.error).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(children: [
                          Icon(_testOk ? Icons.check_circle : Icons.error_outline,
                              color: _testOk ? ec.ok : cs.error),
                          const SizedBox(width: 12),
                          Expanded(child: Text(_testResult!)),
                        ]),
                      ),
              ),
            ]),
          ),
        ),
        const SectionTitle('Kosten'),
        Card(
          child: ListTile(
            leading: const IconBadge(Icons.euro),
            title: const Text('Tarieven'),
            subtitle: const Text('Stroom, gas en vaste kosten'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const TariffsScreen())),
          ),
        ),
        const SectionTitle('Hulpmiddelen'),
        Card(
          child: ListTile(
            leading: const IconBadge(Icons.travel_explore),
            title: const Text('API-verkenner'),
            subtitle: const Text('Probeer endpoints en bekijk de ruwe JSON'),
            trailing: const Icon(Icons.chevron_right),
            enabled: configured,
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const ExplorerScreen())),
          ),
        ),
        const SizedBox(height: 24),
        Center(
          child: Text('Toon-app 0.7.0 · werkt alleen op je thuisnetwerk of via VPN',
              textAlign: TextAlign.center,
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ),
      ],
    );
  }
}
