import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'toon_client.dart';

/// Houdt het adres van de Toon bij en levert een client.
class AppState extends ChangeNotifier {
  AppState._(this._prefs, this._host, this._port) {
    _rebuildClient();
  }

  final SharedPreferences _prefs;
  String _host;
  int _port;
  ToonClient? _client;

  String get host => _host;
  int get port => _port;
  bool get isConfigured => _host.trim().isNotEmpty;

  ToonClient get client {
    final c = _client;
    if (c == null) throw ToonException('Stel eerst het IP-adres van je Toon in.');
    return c;
  }

  static Future<AppState> load() async {
    final p = await SharedPreferences.getInstance();
    return AppState._(p, p.getString('host') ?? '', p.getInt('port') ?? 80);
  }

  Future<void> save({required String host, required int port}) async {
    _host = host.trim();
    _port = port;
    await _prefs.setString('host', _host);
    await _prefs.setInt('port', _port);
    _rebuildClient();
    notifyListeners();
  }

  void _rebuildClient() {
    _client?.close();
    _client = isConfigured ? ToonClient(host: _host, port: _port) : null;
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
      : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Zonder te abonneren op wijzigingen (voor gebruik in callbacks/timers).
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
